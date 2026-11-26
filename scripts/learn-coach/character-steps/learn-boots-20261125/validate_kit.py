from pathlib import Path
import bpy,json,numpy as np,hashlib,sys
ROOT=Path(__file__).resolve().parent
def sock_signature():
    h=hashlib.sha256()
    for suffix in ['.L','.R']:
        obj=bpy.data.objects['Football sock'+suffix]
        xyz=np.empty(len(obj.data.vertices)*3);obj.data.vertices.foreach_get('co',xyz);h.update(xyz.tobytes())
        h.update(json.dumps([[g.group,g.weight] for v in obj.data.vertices for g in v.groups]).encode())
        h.update(json.dumps([list(p.vertices) for p in obj.data.polygons]).encode())
        h.update(json.dumps([m.name for m in obj.data.materials]).encode())
    return h.hexdigest()
def signature():
    scene=bpy.context.scene;rig=next(o for o in scene.objects if o.type=='ARMATURE');ball=bpy.data.objects['Tracked football — estimated depth']
    curves=[]
    for obj in [rig,ball]:
        action=obj.animation_data.action
        for fc in action.fcurves:
            curves.append((obj.name,fc.data_path,fc.array_index,[(list(k.co),list(k.handle_left),list(k.handle_right),k.interpolation) for k in fc.keyframe_points]))
    return hashlib.sha256(json.dumps(curves).encode()).hexdigest()
bpy.ops.wm.open_mainfile(filepath=str(ROOT.parent/'learn-kit-20261125/football-kit.blend'));before=signature();socks_before=sock_signature()
bpy.ops.wm.open_mainfile(filepath=str(ROOT/'football-kit.blend'));after=signature();socks_after=sock_signature();assert before==after;assert socks_before==socks_after
scene=bpy.context.scene;ball=bpy.data.objects['Tracked football — estimated depth'];records=[]
objects=[o for o in scene.objects if o.name.startswith(('Football boot sole','Football boot stud'))]
support=bpy.data.objects['Football boot sole.L'];initial=None;contact={}
for frame in ([33,89] if '--contacts-only' in sys.argv else range(1,157)):
    scene.frame_set(frame);dg=bpy.context.evaluated_depsgraph_get();minimum=10;drift=0
    for obj in objects:
        ev=obj.evaluated_get(dg);mesh=ev.to_mesh();xyz=np.empty(len(mesh.vertices)*3);mesh.vertices.foreach_get('co',xyz);xyz=xyz.reshape(-1,3);m=np.array(ev.matrix_world);world=xyz@m[:3,:3].T+m[:3,3]
        minimum=min(minimum,float(world[:,2].min()))
        if obj==support:
            center=world.mean(axis=0)
            if initial is None:initial=center.copy()
            drift=float(np.linalg.norm(center-initial))
        ev.to_mesh_clear()
    if frame in [33,89]:
        clearance=10
        for obj in [o for o in scene.objects if o.name.startswith('Football boot') and '.R' in o.name]:
            ev=obj.evaluated_get(dg);mesh=ev.to_mesh();xyz=np.empty(len(mesh.vertices)*3);mesh.vertices.foreach_get('co',xyz);xyz=xyz.reshape(-1,3);m=np.array(ev.matrix_world);xyz=xyz@m[:3,:3].T+m[:3,3]
            clearance=min(clearance,float((np.linalg.norm(xyz-np.array(ball.matrix_world.translation),axis=1)-.11).min()));ev.to_mesh_clear()
        contact[frame]=clearance
    records.append({'frame':frame,'minimum_ground_clearance':minimum,'support_drift':drift})
report={'motion_keyframes_unchanged':before==after,'socks_geometry_unchanged':socks_before==socks_after,'socks_sha256':socks_after,'motion_sha256':after,'min_ground_clearance':min(r['minimum_ground_clearance'] for r in records),'max_support_drift':max(r['support_drift'] for r in records),'ball_boot_vertex_clearance':contact,'samples':records}
(ROOT/'geometry-verification.json').write_text(json.dumps(report,indent=2));print(json.dumps({k:v for k,v in report.items() if k!='samples'}),flush=True)
assert report['min_ground_clearance']>=0
assert report['max_support_drift']<.001
assert min(contact.values())>=-.001 and max(contact.values())<.01
