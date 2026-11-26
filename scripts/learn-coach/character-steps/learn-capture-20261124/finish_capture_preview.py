"""Ground and inspect the new capture; retain its recorded body performance."""
from pathlib import Path
import bpy, json, math, numpy as np
from mathutils import Vector

ROOT=Path(__file__).resolve().parent
OUT=ROOT/'front-catch-preview'
bpy.ops.wm.open_mainfile(filepath=str(OUT/'captured-body.blend'))
scene=bpy.context.scene
rig=next(o for o in scene.objects if o.type=='ARMATURE')
soles=[o for o in scene.objects if o.name.startswith('Custom trainer outsole')]
assert len(soles)==2

# Jeans weights below the new shorts hem still included the lower leg. The
# cropped shorts should move with the thigh, without folding around the knee.
shorts=bpy.data.objects['Custom football shorts']
for v in shorts.data.vertices:
    if v.co.z >= .76: continue
    suffix='.L' if v.co.x>0 else '.R'
    blend=min(1,max(0,(.76-v.co.z)/.08))
    weights={g.group:g.weight*(1-blend) for g in v.groups}
    group=shorts.vertex_groups.get('thigh'+suffix)
    weights[group.index]=weights.get(group.index,0)+blend
    for g in list(v.groups):shorts.vertex_groups[g.group].remove([v.index])
    for index,weight in weights.items():
        if weight>1e-6:shorts.vertex_groups[index].add([v.index],weight,'REPLACE')
for mod in shorts.modifiers:
    if mod.type=='ARMATURE':mod.use_deform_preserve_volume=True

# Keep the supporting sole on the floor. Joint rotations and horizontal root
# travel are unchanged; this clip contains no jump.
offsets=[];original_roots=[]
for f in range(1,scene.frame_end+1):
    scene.frame_set(f);dg=bpy.context.evaluated_depsgraph_get();minimum=10
    original_roots.append(rig.location.copy())
    for obj in soles:
        ev=obj.evaluated_get(dg);mesh=ev.to_mesh()
        coords=np.empty(len(mesh.vertices)*3,dtype=np.float32)
        mesh.vertices.foreach_get('co',coords);coords=coords.reshape(-1,3)
        matrix=np.array(ev.matrix_world)
        minimum=min(minimum,float((coords@matrix[:3,:3].T+matrix[:3,3])[:,2].min()))
        ev.to_mesh_clear()
    offsets.append(.003-minimum)
for f,dz in enumerate(offsets,1):
    scene.frame_set(f);rig.location.z=original_roots[f-1].z+dz
    rig.keyframe_insert(data_path='location',index=2,frame=f,group='Support sole correction')

samples=[]
for f in range(1,scene.frame_end+1):
    scene.frame_set(f)
    samples.append({'frame':f,'joints':{n:{'head':list(rig.matrix_world@b.head),'tail':list(rig.matrix_world@b.tail)} for n,b in rig.pose.bones.items() if n in ['head','spine','hand.L','hand.R','forearm.L','forearm.R','foot.L','foot.R','toe.L','toe.R','thigh.R','shin.R','f_middle.01.R','f_middle.01.L']}})
report={'floor_correction_range': [min(offsets),max(offsets)],'samples':samples,
        'visible_meshes':[{'name':o.name,'modifiers':[(m.name,m.type,m.show_render) for m in o.modifiers]} for o in scene.objects if o.type=='MESH' and not o.hide_render]}
(OUT/'grounded-review.json').write_text(json.dumps(report,indent=2))
target=Vector((.0,-.08,.90));scene.camera.location=(0,-6,1.45)
scene.camera.rotation_euler=(target-scene.camera.location).to_track_quat('-Z','Y').to_euler()
scene.camera.data.ortho_scale=2.02
scene.cycles.samples=8;scene.cycles.device='CPU';scene.render.use_persistent_data=True
scene.render.threads_mode='FIXED';scene.render.threads=8
scene.frame_set(1)
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'grounded-body.blend'))
for f in [1,33,89]:
    scene.frame_set(f);scene.render.filepath=str(OUT/f'grounded-{f:04d}.png');bpy.ops.render.render(write_still=True)
print('GROUNDED_CAPTURE_READY',flush=True)
