"""Build a compact four-touch cycle from the stable part of the recorded motion."""
from pathlib import Path
import bpy,math,json
import numpy as np
from mathutils import Vector,Quaternion
ROOT=Path(__file__).resolve().parent;OUT=ROOT/'app-demo';OUT.mkdir(exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=str(ROOT/'sports-preview/sports-trial.blend'))
scene=bpy.context.scene
rig=next(o for o in scene.objects if o.type=='ARMATURE')
ball=bpy.data.objects['Tracked football — estimated depth']
names=[b.name for b in rig.pose.bones]
# These five contacts precede the wide recovery step in the original recording.
source_times=[2.4,2.867,3.434,3.834,4.267]
source_frames=[1+(t-1.5)*30 for t in source_times]
sampled=[]
for frame in range(49):
    segment=min(3,frame//12);u=(frame-segment*12)/12
    f=source_frames[segment]*(1-u)+source_frames[segment+1]*u
    scene.frame_set(math.floor(f),subframe=f-math.floor(f))
    sampled.append({'q':{n:rig.pose.bones[n].matrix_basis.to_quaternion().copy() for n in names},
                    'p':{n:rig.pose.bones[n].location.copy() for n in names},'root':rig.location.copy()})
rig.animation_data_clear();ball.animation_data_clear()
correction={n:sampled[-1]['q'][n].rotation_difference(sampled[0]['q'][n]) for n in names}
for frame,sample in enumerate(sampled,1):
    u=(frame-1)/48
    for n in names:
        b=rig.pose.bones[n];b.rotation_mode='QUATERNION'
        b.rotation_quaternion=sample['q'][n]@Quaternion().slerp(correction[n],u)
        b.location=sample['p'][n]-(sampled[-1]['p'][n]-sampled[0]['p'][n])*u
        b.keyframe_insert(data_path='rotation_quaternion',frame=frame,group=n)
        if n=='spine':b.keyframe_insert(data_path='location',frame=frame,group=n)
    rig.location=sample['root']-(sampled[-1]['root']-sampled[0]['root'])*u
    rig.keyframe_insert(data_path='location',frame=frame)

# Keep the demonstration in place while retaining a small balancing sway.
hips=[]
for f in range(1,50):
    scene.frame_set(f);hips.append((rig.matrix_world@rig.pose.bones['spine'].head).copy())
mean_x=sum(p.x for p in hips[:-1])/48
for f,p in enumerate(hips,1):
    scene.frame_set(f)
    rig.location.x+=max(-.035,min(.035,(p.x-mean_x)*.35))-p.x
    rig.location.y-=p.y
    rig.keyframe_insert(data_path='location',frame=f)

soles=[o for o in scene.objects if o.name.startswith('Custom trainer outsole')]
offsets=[]
for f in range(1,50):
    scene.frame_set(f);dg=bpy.context.evaluated_depsgraph_get();minimum=10
    for o in soles:
        ev=o.evaluated_get(dg);mesh=ev.to_mesh()
        coords=np.empty(len(mesh.vertices)*3,dtype=np.float32);mesh.vertices.foreach_get('co',coords);coords=coords.reshape(-1,3)
        m=np.array(ev.matrix_world);minimum=min(minimum,float((coords@m[:3,:3].T+m[:3,3])[:,2].min()));ev.to_mesh_clear()
    offsets.append(.003-minimum)
for f,dz in enumerate(offsets,1):
    scene.frame_set(f);rig.location.z+=dz;rig.keyframe_insert(data_path='location',frame=f)

contacts=[]
for i,f in enumerate([1,13,25,37,49]):
    scene.frame_set(f);side='.R' if i%2==0 else '.L'
    a=rig.matrix_world@rig.pose.bones['foot'+side].head
    b=rig.matrix_world@rig.pose.bones['toe'+side].head
    p=a*.35+b*.65+Vector((0,-.08,.12))
    contacts.append(p)
trajectory=[]
for f in range(1,50):
    i=min(3,(f-1)//12);u=(f-1-i*12)/12
    p=contacts[i].lerp(contacts[i+1],u)+Vector((0,0,.5*9.81*.4*.4*u*(1-u)))
    ball.location=p;ball.keyframe_insert(data_path='location',frame=f)
    ball.rotation_euler=(2*math.pi*(f-1)/48,0,0);ball.keyframe_insert(data_path='rotation_euler',frame=f)
    trajectory.append(list(p))

cam=scene.camera;target=Vector((0,-.08,.88))
cam.location=(0,-6,1.55);cam.rotation_euler=(target-cam.location).to_track_quat('-Z','Y').to_euler();cam.data.ortho_scale=1.95
scene.render.resolution_x=600;scene.render.resolution_y=800
scene.render.resolution_percentage=100;scene.render.fps=30
scene.frame_start=1;scene.frame_end=48;scene.frame_set(1)
scene.cycles.device='CPU';scene.cycles.samples=12;scene.cycles.use_denoising=True;scene.render.use_persistent_data=True
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'low-touch-loop.blend'))
report={'source_contact_times':source_times,'duration_seconds':1.6,'frames':48,'fps':30,'touches':4,
        'ball_min_height':min(p[2] for p in trajectory),'ball_max_height':max(p[2] for p in trajectory),
        'ball_horizontal_width':max(p[0] for p in trajectory)-min(p[0] for p in trajectory),
        'ball_loop_position_error':(Vector(trajectory[0])-Vector(trajectory[-1])).length,
        'body_max_closure_correction_degrees':max(math.degrees(q.angle) for q in correction.values()),
        'local_trial_preview_only':True}
assert report['ball_loop_position_error']<.0001
assert report['ball_max_height']<.55
(OUT/'motion-review.json').write_text(json.dumps(report,indent=2));print('LOOP_REPORT',report,flush=True)
for f in [1,7,13,19,25,37]:
    scene.frame_set(f);scene.render.filepath=str(OUT/f'sample-{f:04d}.png');bpy.ops.render.render(write_still=True)
