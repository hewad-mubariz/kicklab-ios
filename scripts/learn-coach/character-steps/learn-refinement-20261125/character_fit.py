"""Small proportion edits and locally modelled athletic shoes. Keep trial UVs."""
import bpy,math,numpy as np
from mathutils import Vector,Matrix

def smooth(a,b,x):
    t=np.clip((x-a)/(b-a),0,1);return t*t*(3-2*t)

def warp(points):
    p=np.asarray(points,dtype=float).copy();x=p[:,0].copy();z=p[:,2].copy()
    upper=smooth(.75,.98,z)*(1-smooth(1.43,1.53,z))
    core=1-smooth(.18,.36,np.abs(x))
    waist=1-.35*smooth(1.20,1.42,z)
    p[:,0]=x*(1-.065*upper*core*waist)-np.sign(x)*.008*upper*(1-core)
    p[:,1]=.025+(p[:,1]-.025)*(1-.075*upper*core)
    p[:,2]+=np.interp(z,[0,.10,.94,1.5,2.0],[0,0,.015,0,0])
    return p

def point_warp(p):return Vector(warp(np.array([p]))[0])

def fit_character(rig):
    rig.animation_data_clear();rig.location=(0,0,0)
    for bone in rig.pose.bones:bone.matrix_basis=Matrix.Identity(4)
    rig.data.pose_position='REST';bpy.context.view_layer.update()
    for obj in list(bpy.context.scene.objects):
        if obj.type!='MESH' or obj.hide_render or obj.name in ['Studio floor','Tracked football — estimated depth']:continue
        if obj.name.startswith(('Custom trainer','Trainer lace')):continue
        matrix=rig.matrix_world.inverted()@obj.matrix_world;inv=matrix.inverted()
        m=np.array(matrix);mi=np.array(inv)
        blocks=[k.data for k in obj.data.shape_keys.key_blocks] if obj.data.shape_keys else [obj.data.vertices]
        for data in blocks:
            xyz=np.empty(len(data)*3,dtype=np.float64);data.foreach_get('co',xyz);xyz=xyz.reshape(-1,3)
            xyz=xyz@m[:3,:3].T+m[:3,3];original_z=xyz[:,2].copy();xyz=warp(xyz)
            if obj.name=='Custom football shorts':
                xyz[:,2]+=.015*(1-smooth(.63,.79,original_z))
            xyz=xyz@mi[:3,:3].T+mi[:3,3]
            data.foreach_set('co',xyz.ravel())
        obj.data.update()
    bpy.ops.object.select_all(action='DESELECT');rig.hide_set(False);rig.select_set(True)
    bpy.context.view_layer.objects.active=rig;bpy.ops.object.mode_set(mode='EDIT')
    endpoints={b.name:(b.head.copy(),b.tail.copy()) for b in rig.data.edit_bones}
    for bone in rig.data.edit_bones:
        head,tail=endpoints[bone.name];bone.head=point_warp(head);bone.tail=point_warp(tail)
    bpy.ops.object.mode_set(mode='OBJECT');rig.data.pose_position='POSE'
    for obj in bpy.context.scene.objects:
        if obj.name.startswith('Training sock'):
            suffix=obj.name[-2:]
            for v in obj.data.vertices:
                t=float(smooth(.085,.16,v.co.z))
                for group in list(v.groups):obj.vertex_groups[group.group].remove([v.index])
                for n,w in [('shin'+suffix,t),('foot'+suffix,1-t)]:
                    g=obj.vertex_groups.get(n) or obj.vertex_groups.new(name=n)
                    if w:g.add([v.index],w,'REPLACE')

def make_shoes(rig):
    old=[o for o in bpy.context.scene.objects if o.name.startswith(('Custom trainer','Trainer lace'))]
    mats={p:list(next(o for o in old if o.name=='Custom trainer '+p+'.L').data.materials) for p in ['upper','sole','outsole']}
    lace_mat=next(o for o in old if o.name.startswith('Trainer lace')).data.materials[0]
    for obj in old:bpy.data.objects.remove(obj,do_unlink=True)
    shoes=[];surfaces={}
    raw=[(-.068,.003,.050),(-.061,.028,.084),(-.045,.043,.102),(-.005,.046,.102),(.035,.051,.094),(.080,.054,.076),(.130,.051,.059),(.170,.042,.052),(.195,.024,.042),(.208,.003,.026)]
    distances=np.linspace(raw[0][0],raw[-1][0],30)
    rings=[(d,np.interp(d,[r[0] for r in raw],[r[1] for r in raw]),np.interp(d,[r[0] for r in raw],[r[2] for r in raw])) for d in distances]
    for suffix in ['.L','.R']:
        ankle=rig.data.bones['foot'+suffix].head_local.copy();toe=rig.data.bones['toe'+suffix].tail_local.copy()
        forward=Vector((toe.x-ankle.x,toe.y-ankle.y,0)).normalized();lateral=Vector((-forward.y,forward.x,0))
        def point(d,s,z):return Vector((ankle.x,ankle.y,0))+forward*d+lateral*s+Vector((0,0,z))
        def make(name,verts,faces,materials,indices):
            mesh=bpy.data.meshes.new(name);mesh.from_pydata(verts,[],faces);mesh.update()
            obj=bpy.data.objects.new(name,mesh);bpy.context.scene.collection.objects.link(obj);obj.parent=rig
            for m in materials:mesh.materials.append(m)
            for polygon,idx in zip(mesh.polygons,indices):polygon.material_index=idx;polygon.use_smooth=True
            foot=obj.vertex_groups.new(name='foot'+suffix);toe_group=obj.vertex_groups.new(name='toe'+suffix)
            for i,p in enumerate(verts):
                d=(Vector(p)-Vector((ankle.x,ankle.y,0))).dot(forward);t=max(0,min(.6,(d-.09)*5))
                foot.add([i],1-t,'REPLACE')
                if t:toe_group.add([i],t,'REPLACE')
            arm=obj.modifiers.new('Follow the foot and toes','ARMATURE');arm.object=rig
            shoes.append(obj);return obj
        for part in ['upper','sole','outsole']:
            verts=[];faces=[];indices=[];segments=32 if part=='upper' else 8
            for d,w,top in rings:
                for j in range(segments):
                    if part=='upper':
                        theta=math.pi*j/(segments-1);side=w*math.cos(theta);z=.012+(top-.012)*max(0,math.sin(theta))**.82
                    else:
                        low,high=(-.009,.015) if part=='sole' else (-.014,-.008)
                        theta=2*math.pi*j/segments;side=w*math.cos(theta);z=(low+high)/2+(high-low)/2*math.sin(theta)
                    verts.append(point(d,side,z))
            for i in range(len(rings)-1):
                for j in range(segments):
                    faces.append((i*segments+j,i*segments+(j+1)%segments,(i+1)*segments+(j+1)%segments,(i+1)*segments+j))
                    indices.append(1 if part=='upper' and rings[i][0]<-.025 else 0)
            faces.extend([tuple(reversed(range(segments))),tuple((len(rings)-1)*segments+j for j in range(segments))]);indices.extend([0,0])
            obj=make('Custom trainer '+part+suffix,verts,faces,mats[part],indices)
            sub=obj.modifiers.new('Soft athletic silhouette','SUBSURF');sub.levels=1;sub.render_levels=1
        for j,d in enumerate([.002,.021,.040,.059,.078]):
            top=float(np.interp(d,[r[0] for r in raw],[r[2] for r in raw]))+.002
            verts=[];faces=[]
            # Thin diagonal lace tubes, fully bound to the shoe.
            a=point(d-.002,-.023,top-.009);b=point(d+.002,.023,top-.009)
            direction=(b-a).normalized();u=direction.cross(Vector((0,0,1))).normalized();v=direction.cross(u)
            for c in [a,b]:
                for k in range(8):verts.append(c+.0014*(u*math.cos(k*math.pi/4)+v*math.sin(k*math.pi/4)))
            for k in range(8):faces.append((k,(k+1)%8,(k+1)%8+8,k+8))
            make('Trainer lace '+suffix+str(j),verts,faces,[lace_mat],[0]*len(faces))
        surface=point(.065,0,float(np.interp(.065,[r[0] for r in raw],[r[2] for r in raw])))
        surfaces[suffix]=rig.data.bones['foot'+suffix].matrix_local.inverted()@surface
    return shoes,surfaces
