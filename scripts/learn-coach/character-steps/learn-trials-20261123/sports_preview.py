"""Build a local sports kit and clean the body-capture wrist/finger pose.

Only the installed trial meshes are used. Locked vendor sports assets are not
loaded. The trial human remains a watermarked Blender preview.
"""
from pathlib import Path
import bpy, bmesh, sys, json, math, addon_utils
import numpy as np
from mathutils import Vector, Quaternion, Matrix

ROOT=Path(__file__).resolve().parent
OUT=ROOT/'sports-preview'; OUT.mkdir(exist_ok=True)
sys.path.insert(0,str(ROOT/'tools'))
addon_utils.enable('HumGen3D',default_set=True)
from HumGen3D import Human,get_prefs
get_prefs().filepath=str(ROOT/'humgen-content')+'/'
import HumGen3D
HumGen3D.HG_start(None)
bpy.ops.wm.open_mainfile(filepath=str(ROOT/'rokoko-preview/juggling-trial.blend'))
scene=bpy.context.scene
human=next(h for obj in scene.objects if obj.type=='ARMATURE' if (h:=Human.from_existing(obj,strict_check=False)))
rig=human.objects.rig
scene.frame_set(1)

def material(name,color,roughness=.7,fabric=False):
    m=bpy.data.materials.new(name);m.use_nodes=True
    nodes=m.node_tree.nodes; links=m.node_tree.links
    p=nodes.get('Principled BSDF')
    p.inputs['Base Color'].default_value=(*color,1)
    p.inputs['Roughness'].default_value=roughness
    if fabric:
        noise=nodes.new('ShaderNodeTexNoise');noise.inputs['Scale'].default_value=210
        bump=nodes.new('ShaderNodeBump');bump.inputs['Strength'].default_value=.12;bump.inputs['Distance'].default_value=.00065
        links.new(noise.outputs['Fac'],bump.inputs['Height']);links.new(bump.outputs['Normal'],p.inputs['Normal'])
    return m

green=material('Juggle Dude training green',(.015,.20,.065),fabric=True)
navy=material('Training shorts charcoal',(.018,.028,.035),fabric=True)
white=material('White kit trim',(.82,.88,.85),fabric=True)
shoe_white=material('Trainer breathable upper',(.73,.80,.76),fabric=True)
sole_white=material('Cushioned white sole',(.85,.89,.86),.75)
rubber=material('Trainer outsole',(.07,.10,.095),.9)
accent=material('Trainer green panels',(.025,.30,.11),.65)

# Work in the rig's rest coordinate system; existing vertex weights are kept.
rig.data.pose_position='REST'
bpy.context.view_layer.update()
def bake_garment(source,name):
    depsgraph=bpy.context.evaluated_depsgraph_get()
    evaluated=source.evaluated_get(depsgraph)
    mesh=bpy.data.meshes.new_from_object(evaluated,preserve_all_data_layers=True,depsgraph=depsgraph)
    mesh.transform(rig.matrix_world.inverted() @ evaluated.matrix_world)
    obj=bpy.data.objects.new(name,mesh);scene.collection.objects.link(obj)
    obj.parent=rig;obj.matrix_parent_inverse=Matrix.Identity(4)
    for group in source.vertex_groups: obj.vertex_groups.new(name=group.name)
    assert any(v.groups for v in mesh.vertices), 'Clothing weights were lost'
    arm=obj.modifiers.new('Sports kit skinning','ARMATURE');arm.object=rig
    return obj

outfit=list(human.clothing.outfit.objects)
shirt=bake_garment(next(o for o in outfit if 'Sweater' in o.name),'Custom short sleeve training jersey')
shorts=bake_garment(next(o for o in outfit if 'Jeans' in o.name),'Custom football shorts')
for source in outfit+list(human.clothing.footwear.objects):
    source.hide_render=True;source.hide_viewport=True

bm=bmesh.new();bm.from_mesh(shirt.data)
weights=bm.verts.layers.deform.active
for suffix,side in [('.L',1),('.R',-1)]:
    b=rig.data.bones['upper_arm'+suffix]
    axis=(b.tail_local-b.head_local).normalized()
    cut=b.head_local+(b.tail_local-b.head_local)*.57
    group_ids=[g.index for g in shirt.vertex_groups if g.name in ['upper_arm'+suffix,'forearm'+suffix,'hand'+suffix]]
    chosen={v for v in bm.verts if sum(v[weights].get(i,0) for i in group_ids)>.35}
    geom=list(chosen)+[e for e in bm.edges if all(v in chosen for v in e.verts)]+[f for f in bm.faces if all(v in chosen for v in f.verts)]
    bmesh.ops.bisect_plane(bm,geom=geom,dist=.0001,plane_co=cut,plane_no=axis,clear_outer=True)
# Cuffs in the source garment are separate islands with different weights.
bmesh.ops.delete(bm,geom=[v for v in bm.verts if abs(v.co.x)>.38],context='VERTS')
bm.to_mesh(shirt.data);bm.free()
shirt.data.materials.clear();shirt.data.materials.append(green);shirt.data.materials.append(white)
for p in shirt.data.polygons:
    p.material_index=0;p.use_smooth=True
    center=p.center
    for suffix in ('.L','.R'):
        b=rig.data.bones['upper_arm'+suffix];axis=(b.tail_local-b.head_local).normalized();cut=b.head_local+(b.tail_local-b.head_local)*.57
        if abs((center-cut).dot(axis))<.012 and abs(center.x)>.23:p.material_index=1
# Every face along the cut should carry the cuff, including longer faces whose
# centres fall outside the painted band. Neck and waist edges lie nearer the centre.
hem = bmesh.new()
hem.from_mesh(shirt.data)
for edge in hem.edges:
    if edge.is_boundary and all(abs(v.co.x) > .20 for v in edge.verts):
        edge.link_faces[0].material_index = 1
hem.to_mesh(shirt.data)
hem.free()
solid=shirt.modifiers.new('Jersey fabric edge','SOLIDIFY');solid.thickness=.002;solid.offset=0

bm=bmesh.new();bm.from_mesh(shorts.data)
bmesh.ops.bisect_plane(bm,geom=list(bm.verts)+list(bm.edges)+list(bm.faces),dist=.0001,plane_co=(0,0,.61),plane_no=(0,0,1),clear_inner=True)
bm.to_mesh(shorts.data);bm.free()
shorts.data.materials.clear();shorts.data.materials.append(navy);shorts.data.materials.append(white)
for p in shorts.data.polygons:
    p.use_smooth=True;p.material_index=0
    if abs(p.normal.x)>.75 and abs(p.center.y-.015)<.012:p.material_index=1
solid=shorts.modifiers.new('Shorts hem','SOLIDIFY');solid.thickness=.0025;solid.offset=0

# Restore skin that the long sleeves and jeans previously hid.
for obj in human.objects:
    if obj.type=='MESH' and obj not in outfit:
        for modifier in obj.modifiers:
            if modifier.type=='MASK':modifier.show_render=False;modifier.show_viewport=False

# Hide skin only underneath the new garments, as the original clothing masks did.
# Exposed forearms, knees, head and their vendor trial markings stay visible.
body=human.objects.body
visible=body.vertex_groups.new(name='Skin exposed by sports kit')
for vertex in body.data.vertices:
    p=vertex.co
    covered=p.z<.105 or (.635<p.z<1.405 and abs(p.x)<.20)
    for suffix in ('.L','.R'):
        arm=rig.data.bones['upper_arm'+suffix]
        direction=(arm.tail_local-arm.head_local).normalized()
        cut=arm.head_local+(arm.tail_local-arm.head_local)*.57
        side=1 if suffix=='.L' else -1
        if p.z>1.18 and side*p.x>.075 and (p-cut).dot(direction)<-.04:
            covered=True
    if not covered:visible.add([vertex.index],1,'REPLACE')
mask=body.modifiers.new('Covered skin under sportswear','MASK');mask.vertex_group=visible.name

def skinned_mesh(name,verts,faces,mats,face_materials,weight_fn):
    mesh=bpy.data.meshes.new(name);mesh.from_pydata(verts,[],faces);mesh.update()
    obj=bpy.data.objects.new(name,mesh);scene.collection.objects.link(obj);obj.parent=rig
    for m in mats:mesh.materials.append(m)
    for p,mi in zip(mesh.polygons,face_materials):p.material_index=mi;p.use_smooth=True
    groups={}
    for i,v in enumerate(verts):
        for bone,weight in weight_fn(Vector(v)).items():
            if bone not in groups:groups[bone]=obj.vertex_groups.new(name=bone)
            if weight>0:groups[bone].add([i],weight,'REPLACE')
    arm=obj.modifiers.new('Follow captured motion','ARMATURE');arm.object=rig
    return obj

shoes=[]
for suffix in ('.L','.R'):
    ankle=rig.data.bones['foot'+suffix].head_local.copy()
    toe=rig.data.bones['toe'+suffix].tail_local.copy()
    forward=Vector((toe.x-ankle.x,toe.y-ankle.y,0)).normalized()
    lateral=Vector((-forward.y,forward.x,0))
    def point(distance,side,z):return Vector((ankle.x,ankle.y,0))+forward*distance+lateral*side+Vector((0,0,z))
    def weights_for(v):
        distance=(v-Vector((ankle.x,ankle.y,0))).dot(forward)
        toe_weight=max(0,min(.65,(distance-.095)*6))
        return {'foot'+suffix:1-toe_weight,'toe'+suffix:toe_weight}
    rings=[(-.075,.025,.07),(-.055,.049,.108),(-.01,.055,.12),(.045,.061,.104),(.105,.065,.082),(.17,.060,.072),(.215,.044,.064),(.233,.012,.05)]
    # Rounded, flat-bottomed athletic upper with a cushioned sole.
    for part in ('upper','sole','outsole'):
        verts=[];faces=[];mi=[];segments=24 if part=='upper' else 4
        for distance,width,top in rings:
            for j in range(segments):
                if part=='upper':
                    bottom=.018;high=top
                    theta=math.pi*j/(segments-1)
                    side=width*math.cos(theta)
                    z=bottom+(high-bottom)*max(0,math.sin(theta))**.75
                elif part=='sole':bottom=-.011;high=.024
                else:bottom=-.018;high=-.009
                if part!='upper':
                    side,z=[(width,bottom),(width,high),(-width,high),(-width,bottom)][j]
                verts.append(point(distance,side,z))
        for i in range(len(rings)-1):
            for j in range(segments):
                faces.append((i*segments+j,i*segments+(j+1)%segments,(i+1)*segments+(j+1)%segments,(i+1)*segments+j))
                mi.append(1 if part=='upper' and i in [0,1] else 0)
        faces.extend([tuple(reversed(range(segments))),tuple((len(rings)-1)*segments+j for j in range(segments))]);mi.extend([0,0])
        mats=[shoe_white,accent] if part=='upper' else ([sole_white] if part=='sole' else [rubber])
        shoe=skinned_mesh('Custom trainer '+part+suffix,verts,faces,mats,mi,weights_for)
        if part!='upper':
            bevel=shoe.modifiers.new('Rounded outsole edges','BEVEL');bevel.width=.003;bevel.segments=3
        shoes.append(shoe)
    # Five visible lace bars, modeled locally instead of using paid shoe assets.
    for j,distance in enumerate([.005,.027,.049,.071,.093]):
        top=float(np.interp(distance,[r[0] for r in rings],[r[2] for r in rings]))+.004
        curve=bpy.data.curves.new('Trainer laces','CURVE');curve.dimensions='3D';curve.bevel_depth=.0017;curve.bevel_resolution=2
        spline=curve.splines.new('BEZIER');spline.bezier_points.add(2)
        for bp,side in zip(spline.bezier_points,[-.031,0,.031]):
            bp.co=point(distance,side,top-.008*abs(side)/.031);bp.handle_left_type='AUTO';bp.handle_right_type='AUTO'
        obj=bpy.data.objects.new('Trainer lace '+suffix,curve);scene.collection.objects.link(obj)
        bpy.ops.object.select_all(action='DESELECT')
        bpy.context.view_layer.objects.active=obj;obj.select_set(True)
        bpy.ops.object.convert(target='MESH');obj=bpy.context.object
        obj.data.materials.append(white);obj.parent=rig
        group=obj.vertex_groups.new(name='foot'+suffix);group.add(list(range(len(obj.data.vertices))),1,'REPLACE')
        arm=obj.modifiers.new('Lace skinning','ARMATURE');arm.object=rig;shoes.append(obj)
        obj.select_set(False)
    # A ribbed athletic sock follows the shin and ankle.
    shin=rig.data.bones['shin'+suffix]
    verts=[];faces=[];mi=[];levels=[.075,.10,.14,.20,.27,.34,.36]
    for z in levels:
        u=(z-shin.tail_local.z)/(shin.head_local.z-shin.tail_local.z)
        center=shin.tail_local.lerp(shin.head_local,u)
        radius=float(np.interp(z,[.075,.14,.27,.36],[.045,.048,.060,.062]))
        for j in range(32):
            theta=2*math.pi*j/32; rib=1+.018*math.cos(theta*16)
            verts.append(Vector((center.x+radius*math.cos(theta)*rib,center.y+radius*.88*math.sin(theta)*rib,z)))
    for i in range(len(levels)-1):
        for j in range(32):faces.append((i*32+j,i*32+(j+1)%32,(i+1)*32+(j+1)%32,(i+1)*32+j));mi.append(1 if i==len(levels)-2 else 0)
    skinned_mesh('Training sock'+suffix,verts,faces,[white,green],mi,lambda v:{'shin'+suffix:1.0})

rig.data.pose_position='POSE'
# Smooth captured arm rotations; remove the large wrist offset introduced by
# retargeting, and retain only a quarter of the estimated wrist deviation.
names=[stem+suffix for suffix in ('.L','.R') for stem in ('shoulder','upper_arm','forearm','hand')]
raw={name:[] for name in names}
original_root=[];original_ball=[]
ball=bpy.data.objects['Tracked football — estimated depth']
for frame in range(1,181):
    scene.frame_set(frame)
    original_root.append(rig.location.z);original_ball.append(ball.location.copy())
    for name in names:raw[name].append(rig.pose.bones[name].matrix_basis.to_quaternion())
identity=Quaternion()
wrist_before=[];wrist_after=[]
for frame in range(1,181):
    scene.frame_set(frame)
    for name in names:
        q=raw[name][max(0,frame-3)].copy();total=1
        for offset,weight in [(-1,2),(0,3),(1,2),(2,1)]:
            index=max(0,min(179,frame-1+offset));q=q.slerp(raw[name][index],weight/(total+weight));total+=weight
        if name.startswith('hand'):
            wrist_before.append(math.degrees(q.angle));q=identity.slerp(q,.25);wrist_after.append(math.degrees(q.angle))
        bone=rig.pose.bones[name];bone.rotation_mode='QUATERNION';bone.rotation_quaternion=q
        bone.keyframe_insert(data_path='rotation_quaternion',frame=frame,group=name)
    # Different resting curl for each finger, with a small passive settling motion.
    for suffix in ('.L','.R'):
        hand=rig.data.bones['hand'+suffix]
        index=rig.data.bones['f_index.01'+suffix].head_local-hand.head_local
        little=rig.data.bones['f_pinky.01'+suffix].head_local-hand.head_local
        palm=index.cross(little).normalized()
        if palm.dot(Vector((-hand.head_local.x,-hand.head_local.y,0)))<0:palm=-palm
        for finger,amount in [('f_index',7),('f_middle',11),('f_ring',14),('f_pinky',18)]:
            for joint,multiplier in [(1,1),(2,1.1),(3,.55)]:
                name=f'{finger}.0{joint}{suffix}';bone=rig.pose.bones[name]
                local_palm=bone.bone.matrix_local.to_quaternion().inverted()@palm
                axis=Vector((0,1,0)).cross(local_palm).normalized()
                curl=amount*multiplier+math.sin(frame/30*2.6+(0 if suffix=='.L' else 1.2))*1.2
                bone.rotation_mode='QUATERNION';bone.rotation_quaternion=Quaternion(axis,math.radians(curl))
                bone.keyframe_insert(data_path='rotation_quaternion',frame=frame,group=name)

# Re-ground the different soles. Carry the reconstructed ball by the same vertical
# correction so its existing contact timing stays synchronized.
minimums=[]
for frame in range(1,181):
    scene.frame_set(frame);depsgraph=bpy.context.evaluated_depsgraph_get();minimum=10
    for obj in shoes:
        ev=obj.evaluated_get(depsgraph);mesh=ev.to_mesh()
        coords=np.empty(len(mesh.vertices)*3,dtype=np.float32);mesh.vertices.foreach_get('co',coords);coords=coords.reshape(-1,3)
        matrix=np.array(ev.matrix_world);minimum=min(minimum,float((coords@matrix[:3,:3].T+matrix[:3,3])[:,2].min()));ev.to_mesh_clear()
    minimums.append(minimum)
for frame,minimum in enumerate(minimums,1):
    delta=.003-minimum
    rig.location.z=original_root[frame-1]+delta;rig.keyframe_insert(data_path='location',index=2,frame=frame)
    ball.location=original_ball[frame-1]+Vector((0,0,delta));ball.keyframe_insert(data_path='location',frame=frame)
scene.frame_set(1)
scene.cycles.samples=16;scene.render.use_persistent_data=True
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'sports-trial.blend'))
report={'clothes':'Custom short sleeve green jersey, charcoal shorts, white training socks and locally modeled trainers',
        'vendor_paid_sports_assets_used':False,'wrist_max_angle_before_degrees':max(wrist_before),'wrist_max_angle_after_degrees':max(wrist_after),
        'hands':'Smoothed captured shoulders/elbows, damped wrist offset, authored varied finger curl; finger animation is not recovered from the video',
        'trial_markings_preserved':True,'app_changed':False}
(OUT/'review.json').write_text(json.dumps(report,indent=2));print('SPORTS_REPORT',report,flush=True)
for frame in [1,90,180]:
    scene.frame_set(frame);scene.render.filepath=str(OUT/f'sample-{frame:04d}.png');bpy.ops.render.render(write_still=True)
# A closer view makes wrist pose and sleeve edges reviewable.
scene.frame_set(90);cam=scene.camera
target=rig.matrix_world@rig.pose.bones['hand.L'].head
cam.location=target+Vector((.15,-2,.1));cam.rotation_euler=(target-cam.location).to_track_quat('-Z','Y').to_euler();cam.data.ortho_scale=.48
scene.render.resolution_x=700;scene.render.resolution_y=700
scene.render.filepath=str(OUT/'hand-close.png');bpy.ops.render.render(write_still=True)
