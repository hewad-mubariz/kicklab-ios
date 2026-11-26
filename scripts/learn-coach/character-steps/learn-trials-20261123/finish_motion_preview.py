"""Ground the trial shoes and reconstruct the tracked football for review."""
from pathlib import Path
import json, math, sys
import bpy, addon_utils
import numpy as np
from mathutils import Vector, Quaternion

ROOT=Path(__file__).resolve().parent
OUT=ROOT/'rokoko-preview'
sys.path.insert(0,str(ROOT/'tools'))
addon_utils.enable('HumGen3D',default_set=True)
from HumGen3D import Human, get_prefs
get_prefs().filepath=str(ROOT/'humgen-content')+'/'
import HumGen3D
HumGen3D.HG_start(None)
bpy.ops.wm.open_mainfile(filepath=str(OUT/'motion-trial.blend'))
human=next(h for obj in bpy.context.scene.objects if obj.type=='ARMATURE' if (h:=Human.from_existing(obj,strict_check=False)))
rig=human.objects.rig
scene=bpy.context.scene
scene.render.fps=30
frame_count=180

# Vision estimates roughly 75–83 degrees of head pitch in the steady section,
# while the face remains visible in the source. Reduce this over-estimate while
# keeping the captured turns and roll; the recording itself stays untouched.
clip=json.loads((OUT/'motion-clip.json').read_text())
head_pitch=[]
for name in ('neck','head'):
    for i,q in enumerate(clip['rotations'][name]):
        rotation=Quaternion(q).to_euler('XYZ')
        before=rotation.x
        rotation.x*=.60
        head_pitch.append([math.degrees(before),math.degrees(rotation.x)])
        clip['rotations'][name][i]=list(rotation.to_quaternion())
clean_clip=OUT/'motion-clip-cleaned.json'
clean_clip.write_text(json.dumps(clip))
human.animation.set(str(clean_clip),loop=False,finger_curl=.35)

# The recording contains standing juggling. Keep the lowest shoe sole on the
# floor, retaining the captured difference between the kicking and supporting leg.
shoe_objects=list(human.clothing.footwear.objects)
assert shoe_objects, 'Grounding needs the actual trial footwear mesh'
sole_heights=[]
for f in range(1,frame_count+1):
    scene.frame_set(f)
    depsgraph=bpy.context.evaluated_depsgraph_get()
    minimum=float('inf')
    for obj in shoe_objects:
        evaluated=obj.evaluated_get(depsgraph)
        mesh=evaluated.to_mesh()
        coords=np.empty(len(mesh.vertices)*3,dtype=np.float32)
        mesh.vertices.foreach_get('co',coords)
        coords=coords.reshape(-1,3)
        matrix=np.array(evaluated.matrix_world)
        minimum=min(minimum,float((coords @ matrix[:3,:3].T+matrix[:3,3])[:,2].min()))
        evaluated.to_mesh_clear()
    sole_heights.append(minimum)
for f,z in enumerate(sole_heights,1):
    rig.location.z=0.003-z
    rig.keyframe_insert(data_path='location',index=2,frame=f,group='Preview floor correction')

body_frames=[]
for f in range(1,frame_count+1):
    scene.frame_set(f)
    body_frames.append({n: list(rig.matrix_world @ rig.pose.bones[n].head)
                        for n in ('foot.L','toe.L','foot.R','toe.R','head','spine')})

track_root=ROOT.parent/'tiktok-looks-20261116/runs/count'
track=np.array(json.loads((track_root/'counted-track.json').read_text()))
touches=json.loads((track_root/'counted-touches.json').read_text())
pose=json.loads((ROOT.parent/'animated-coach-film-20261118/work/pose-raw.json').read_text())
source_start=1.5
def observed(t):
    return np.array([np.interp(t,track[:,0],track[:,1]),np.interp(t,track[:,0],track[:,2])])

events=[]
for touch in touches:
    t=touch['time']
    if not 1.0<=t<=8.0:
        continue
    p=np.array(pose[min(len(pose)-1,round(t*30))]['image'])
    distance=[np.linalg.norm(p[i,:2]-[touch['x'],touch['y']]) for i in (31,32)]
    side='L' if distance[0]<distance[1] else 'R'
    # At this crossed-leg contact, the earlier pose tracker swapped the feet.
    # The source frame and Rokoko's raised right foot both identify the right leg.
    if abs(t-1.466)<0.01:
        side='R'
    sample=body_frames[max(0,min(frame_count-1,round((t-source_start)*30)))]
    point=np.array(sample['foot.'+side])*.35+np.array(sample['toe.'+side])*.65
    point+=np.array([0,-0.18,0.12])
    events.append({'t':t,'side':side,'point':point,'observed':observed(t)})

pose_heights=[]
for p in pose[45:225]:
    xy=np.array(p['image'])
    pose_heights.append(max(xy[29,1],xy[30,1])-xy[0,1])
scale_y=1.60/float(np.median(pose_heights))
scale_x=scale_y*2160/3840

def make_material(name,color):
    m=bpy.data.materials.new(name); m.use_nodes=True
    shader=m.node_tree.nodes['Principled BSDF']
    shader.inputs['Base Color'].default_value=(*color,1)
    shader.inputs['Roughness'].default_value=.58
    return m

# Truncate an icosahedron into the familiar 12 pentagons and 20 hexagons.
bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1,radius=1)
ico=bpy.context.object
vertices=[v.co.copy() for v in ico.data.vertices]
triangles=[list(p.vertices) for p in ico.data.polygons]
neighbors={i:set() for i in range(len(vertices))}
for tri in triangles:
    for a,b in zip(tri,tri[1:]+tri[:1]):
        neighbors[a].add(b); neighbors[b].add(a)
new_vertices=[]; directed={}
for a,ns in neighbors.items():
    for b in sorted(ns):
        directed[a,b]=len(new_vertices)
        new_vertices.append((vertices[a]*2+vertices[b]).normalized()*.11)
faces=[]; materials=[]
for a,ns in neighbors.items():
    normal=vertices[a].normalized()
    u=normal.cross(Vector((0,0,1)))
    if u.length<.01: u=normal.cross(Vector((0,1,0)))
    u.normalize(); v=normal.cross(u)
    ordered=sorted(ns,key=lambda b:math.atan2(new_vertices[directed[a,b]].dot(v),new_vertices[directed[a,b]].dot(u)))
    faces.append([directed[a,b] for b in ordered]); materials.append(1)
for a,b,c in triangles:
    faces.append([directed[a,b],directed[b,a],directed[b,c],directed[c,b],directed[c,a],directed[a,c]])
    materials.append(0)
bpy.data.objects.remove(ico,do_unlink=True)
mesh=bpy.data.meshes.new('Football panels')
mesh.from_pydata(new_vertices,[],faces); mesh.update()
ball=bpy.data.objects.new('Tracked football — estimated depth',mesh)
scene.collection.objects.link(ball)
mesh.materials.append(make_material('Football white',(.88,.90,.89)))
mesh.materials.append(make_material('Football dark panels',(.014,.021,.026)))
for polygon,index in zip(mesh.polygons,materials):
    polygon.material_index=index; polygon.use_smooth=True
sub=ball.modifiers.new('Panel tessellation','SUBSURF'); sub.subdivision_type='SIMPLE'; sub.levels=3; sub.render_levels=3
cast=ball.modifiers.new('Round ball','CAST'); cast.cast_type='SPHERE'; cast.factor=1; cast.radius=.11; cast.size=.11
trajectory=[]
for i in range(frame_count):
    t=source_start+i/30
    index=max(0,min(len(events)-2,int(np.searchsorted([e['t'] for e in events],t))-1))
    a,b=events[index:index+2]
    u=float(np.clip((t-a['t'])/(b['t']-a['t']),0,1))
    linear=a['point']*(1-u)+b['point']*u
    deviation=observed(t)-(a['observed']*(1-u)+b['observed']*u)
    point=linear+np.array([deviation[0]*scale_x,0,-deviation[1]*scale_y])
    point[2]=max(.113,point[2])
    ball.location=point; ball.keyframe_insert(data_path='location',frame=i+1)
    ball.rotation_euler=(i*.023,i*.018,i*.007)
    ball.keyframe_insert(data_path='rotation_euler',frame=i+1)
    trajectory.append(point.tolist())

# A lower eye line reveals the face while retaining a clear view of the feet.
camera=scene.camera
old_target=camera.location+camera.rotation_euler.to_quaternion()@Vector((0,0,-math.sqrt(7*7+1.3*1.3)))
camera.location=old_target+Vector((0,-7,.7))
camera.rotation_euler=(old_target-camera.location).to_track_quat('-Z','Y').to_euler()
scene.cycles.samples=16
scene.render.use_persistent_data=True
scene.frame_start=1; scene.frame_end=180
scene.frame_set(1)
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'juggling-trial.blend'))
report=json.loads((OUT/'motion-review.json').read_text())
report['ball_included']=True
report['head_cleanup']={'method':'Scale estimated neck and head pitch to 60%; preserve yaw and roll','maximum_pitch_before_degrees':max(a for a,b in head_pitch),'maximum_pitch_after_degrees':max(b for a,b in head_pitch)}
report['ball_method']='Observed 2D ball trajectory between detected touches, anchored to retargeted feet. Depth and spin estimated.'
report['ball_world_units_per_image_height']=scale_y
report['floor_correction_metres']={'min':min(.003-z for z in sole_heights),'max':max(.003-z for z in sole_heights)}
report['contacts']=[{'source_time':e['t'],'side':e['side'],'point':e['point'].tolist()} for e in events]
report['limitations']=['Visible vendor trial markings and casual outfit','Estimated 3D body motion from a single video','Finger articulation not captured; relaxed hand pose','Ball depth and spin reconstructed','Foot horizontal sliding remains possible','Not integrated into the iPhone app']
(OUT/'motion-review.json').write_text(json.dumps(report,indent=2))
(OUT/'ball-trajectory.json').write_text(json.dumps(trajectory))
print('FINISHED_SCENE',json.dumps({k:report[k] for k in ['floor_correction_metres','ball_world_units_per_image_height']}),flush=True)
for f in [1,90,180]:
    scene.frame_set(f)
    scene.render.filepath=str(OUT/f'finished-{f:04d}.png')
    bpy.ops.render.render(write_still=True)
