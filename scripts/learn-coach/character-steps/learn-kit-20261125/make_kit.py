"""Locally modelled knee-high socks and unbranded football boots.

Preserves the reviewed animation and original trial textures. Evaluation only.
"""
from pathlib import Path
import bpy,math,json,numpy as np
from mathutils import Vector,Matrix
from mathutils.bvhtree import BVHTree
ROOT=Path(__file__).resolve().parent
bpy.ops.wm.open_mainfile(filepath=str(ROOT.parent/'learn-refinement-20261125/refined-capture.blend'))
scene=bpy.context.scene;rig=next(o for o in scene.objects if o.type=='ARMATURE');scene.frame_set(1)
rig.data.pose_position='REST';bpy.context.view_layer.update()

def mat(name,color,rough=.6,knit=False):
    m=bpy.data.materials.new(name);m.use_nodes=True;n=m.node_tree.nodes;l=m.node_tree.links;p=n.get('Principled BSDF')
    p.inputs['Base Color'].default_value=(*color,1);p.inputs['Roughness'].default_value=rough
    if knit:
        tex=n.new('ShaderNodeTexNoise');tex.inputs['Scale'].default_value=360;tex.inputs['Detail'].default_value=2
        bump=n.new('ShaderNodeBump');bump.inputs['Strength'].default_value=.24;bump.inputs['Distance'].default_value=.0005
        l.new(tex.outputs['Fac'],bump.inputs['Height']);l.new(bump.outputs['Normal'],p.inputs['Normal'])
    return m
sock_white=mat('Football sock ivory knit',(.76,.80,.77),.91,True)
green=mat('Football kit green accents',(.018,.16,.055),.7,True)
upper=mat('Football boot charcoal microfibre',(.025,.036,.041),.55,True)
panel=mat('Football boot heel reinforcement',(.012,.022,.025),.5)
sole=mat('Football boot thin outsole',(.016,.022,.023),.72)
studmat=mat('Football boot molded studs',(.034,.049,.043),.58)
trim=mat('Football boot off-white detailing',(.67,.72,.68),.6)
laces=mat('Football boot woven laces',(.72,.77,.73),.83,True)

def mesh_obj(name,verts,faces,materials,indices,weights,subdiv=0):
    mesh=bpy.data.meshes.new(name);mesh.from_pydata(verts,[],faces);mesh.update()
    obj=bpy.data.objects.new(name,mesh);scene.collection.objects.link(obj);obj.parent=rig;obj.matrix_parent_inverse=Matrix.Identity(4)
    for m in materials:mesh.materials.append(m)
    for p,idx in zip(mesh.polygons,indices):p.material_index=idx;p.use_smooth=True
    groups={}
    for i,w in enumerate(weights):
        for name,value in w.items():
            if value>1e-6:
                group=groups.get(name)
                if group is None:group=obj.vertex_groups.new(name=name);groups[name]=group
                group.add([i],value,'REPLACE')
    arm=obj.modifiers.new('Follow the reviewed body motion','ARMATURE');arm.object=rig
    if subdiv:
        mod=obj.modifiers.new('Soft kit edges','SUBSURF');mod.levels=subdiv;mod.render_levels=subdiv
    return obj

def tube(name,path,radius,material,weight_fn,sides=8):
    verts=[];faces=[]
    for i,c in enumerate(path):
        d=(path[min(i+1,len(path)-1)]-path[max(0,i-1)]).normalized()
        a=d.cross(Vector((0,0,1))).normalized()
        if a.length<.1:a=Vector((1,0,0))
        b=d.cross(a).normalized()
        for j in range(sides):verts.append(c+radius*(a*math.cos(j*2*math.pi/sides)+b*math.sin(j*2*math.pi/sides)))
    for i in range(len(path)-1):
        for j in range(sides):faces.append((i*sides+j,i*sides+(j+1)%sides,(i+1)*sides+(j+1)%sides,(i+1)*sides+j))
    return mesh_obj(name,verts,faces,[material],[0]*len(faces),[weight_fn(v) for v in verts])

# Sample the unmasked skin so the socks follow the actual calf and ankle.
body=bpy.data.objects['HG_Body'];masks=[m for m in body.modifiers if m.type=='MASK'];states=[(m.show_viewport,m.show_render) for m in masks]
for m in masks:m.show_viewport=False;m.show_render=False
bpy.context.view_layer.update();dg=bpy.context.evaluated_depsgraph_get();ev=body.evaluated_get(dg);skin=ev.to_mesh(preserve_all_data_layers=True,depsgraph=dg)
matrix=rig.matrix_world.inverted()@ev.matrix_world
points=[matrix@v.co for v in skin.vertices];skin.calc_loop_triangles();triangles=[tuple(t.vertices) for t in skin.loop_triangles]
skinweights=[{body.vertex_groups[g.group].name:g.weight for g in v.groups if g.weight>1e-6} for v in skin.vertices]
bvh=BVHTree.FromPolygons(points,triangles,all_triangles=True)
ev.to_mesh_clear()
for m,state in zip(masks,states):m.show_viewport,m.show_render=state
# Standard garment coverage: the skin under the new socks must not break
# through when the body's pose-corrective shape keys change the calf surface.
assert len(points)==len(body.data.vertices)
exposed=body.vertex_groups['Skin exposed by sports kit']
exposed.remove([i for i,p in enumerate(points) if p.z<.395])

def skin_weights(p,index):
    ids=triangles[index];a,b,c=[points[i] for i in ids];u=b-a;v=c-a;w=p-a
    den=u.dot(u)*v.dot(v)-u.dot(v)**2
    s=(w.dot(u)*v.dot(v)-w.dot(v)*u.dot(v))/den;t=(w.dot(v)*u.dot(u)-w.dot(u)*u.dot(v))/den
    bary=np.maximum([1-s-t,s,t],0);bary/=sum(bary);out={}
    for i,k in zip(ids,bary):
        for name,value in skinweights[i].items():
            if name in rig.data.bones:out[name]=out.get(name,0)+float(k)*value
    total=sum(out.values());return {n:w/total for n,w in out.items()}

for o in list(scene.objects):
    if o.name.startswith(('Training sock','Custom trainer','Trainer lace')):bpy.data.objects.remove(o,do_unlink=True)

sock_stats=[];boots=[]
for suffix,sign in [('.L',1),('.R',-1)]:
    shin=rig.data.bones['shin'+suffix];ankle=rig.data.bones['foot'+suffix].head_local.copy();toe=rig.data.bones['toe'+suffix].tail_local.copy()
    fwd=Vector((toe.x-ankle.x,toe.y-ankle.y,0)).normalized();lat=Vector((-fwd.y,fwd.x,0))
    levels=sorted(set(np.linspace(.075,.443,43).tolist()+[.408,.412,.418,.421,.427,.430,.439,.441,.443]))
    verts=[];faces=[];indices=[];weights=[];segments=64;misses=0
    for z in levels:
        t=(z-shin.tail_local.z)/(shin.head_local.z-shin.tail_local.z);center=shin.tail_local.lerp(shin.head_local,t);center.z=z
        for j in range(segments):
            theta=j*2*math.pi/segments;direction=Vector((math.cos(theta),math.sin(theta),0))
            hit,normal,index,distance=bvh.ray_cast(center,direction,.25)
            if hit is None:misses+=1;hit=center+direction*.04;near,normal,index,distance=bvh.find_nearest(hit);hit=near
            cuff=1 if z>=.408 else 0
            offset=.0027+.0005*math.cos(theta*32)+cuff*.0012
            verts.append(hit+direction*offset);weights.append(skin_weights(hit,index))
    for i in range(len(levels)-1):
        for j in range(segments):
            faces.append((i*segments+j,i*segments+(j+1)%segments,(i+1)*segments+(j+1)%segments,(i+1)*segments+j))
            mid=(levels[i]+levels[i+1])*.5;indices.append(1 if .412<=mid<.418 or .424<=mid<.430 else 0)
    obj=mesh_obj('Football sock'+suffix,verts,faces,[sock_white,green],indices,weights,1)
    solid=obj.modifiers.new('Knitted cuff thickness','SOLIDIFY');solid.thickness=.0012;solid.offset=0
    sock_stats.append({'side':suffix,'height':.443,'sample_misses':misses,'vertices':len(verts)})

    def point(d,s,z):return Vector((ankle.x,ankle.y,0))+fwd*d+lat*s+Vector((0,0,z))
    def foot_weights(v):
        d=(v-Vector((ankle.x,ankle.y,0))).dot(fwd);t=max(0,min(.6,(d-.09)*5))
        return {'foot'+suffix:1-t,'toe'+suffix:t}
    profile=[(-.067,.002,.051),(-.058,.024,.087),(-.040,.039,.104),(-.005,.043,.103),(.035,.048,.083),(.065,.051,.081),(.100,.052,.066),(.145,.047,.050),(.177,.036,.042),(.198,.018,.034),(.205,.002,.022)]
    def dimensions(d):return tuple(float(np.interp(d,[r[0] for r in profile],[r[k] for r in profile])) for k in [1,2])
    def surface(d,s):
        w,h=dimensions(d);return .008+(h-.008)*max(0,1-(s/w)**2)**.43
    ds=np.linspace(profile[0][0],profile[-1][0],58)
    for part in ['upper','sole']:
        verts=[];faces=[];indices=[];N=48 if part=='upper' else 12
        for d in ds:
            w,h=dimensions(d)
            for j in range(N):
                if part=='upper':
                    theta=math.pi*j/(N-1);s=w*math.cos(theta);z=.008+(h-.008)*max(0,math.sin(theta))**.86
                else:
                    theta=2*math.pi*j/N;s=(w+.001)*math.cos(theta);z=.0015+.0075*math.sin(theta)
                verts.append(point(d,s,z))
        for i in range(len(ds)-1):
            for j in range(N if part=='sole' else N-1):
                ids=(i*N+j,i*N+(j+1)%N,(i+1)*N+(j+1)%N,(i+1)*N+j)
                if part=='upper':
                    p=sum((verts[k] for k in ids),Vector())*.25;relative=p-Vector((ankle.x,ankle.y,0));d=relative.dot(fwd);s=relative.dot(lat)
                    if ((d+.008)/.043)**2+(s/.031)**2<1 and p.z>.064:continue
                faces.append(ids);indices.append(1 if part=='upper' and ds[i]<-.027 else 0)
        faces.extend([tuple(reversed(range(N))),tuple((len(ds)-1)*N+j for j in range(N))]);indices.extend([0,0])
        obj=mesh_obj('Football boot '+part+suffix,verts,faces,[upper,panel] if part=='upper' else [sole],indices,[foot_weights(v) for v in verts],1)
        boots.append(obj)
    # Contrasting welt, defined heel seam, ankle collar and visible crossed laces.
    for side in [-1,1]:
        path=[point(float(d),side*(dimensions(d)[0]+.0008),.012) for d in np.linspace(-.053,.194,46)]
        tube('Football boot welt'+suffix+str(side),path,.0009,trim,foot_weights)
        path=[]
        for d in np.linspace(-.044,.055,25):
            w,h=dimensions(d);s=side*w*.87;path.append(point(d,s,surface(d,s)+.001))
        tube('Football boot heel stitch'+suffix+str(side),path,.0013,green,foot_weights)
    path=[]
    for theta in np.linspace(0,2*math.pi,65):
        d=-.008+.043*math.cos(theta);s=.031*math.sin(theta);path.append(point(d,s,surface(d,s)+.001))
    tube('Football boot ankle collar'+suffix,path,.0026,panel,foot_weights)
    # Slightly raised tongue; laces follow the curved upper instead of floating.
    for i,d in enumerate([.026,.038,.050,.062,.074,.086]):
        for direction in [-1,1]:
            path=[]
            for t in np.linspace(0,1,12):
                s=(t*2-1)*.020;along=d+direction*(t-.5)*.008
                path.append(point(along,s,surface(along,s)+.0006))
            tube('Football boot lace'+suffix+f'{i}-{direction}',path,.001,laces,foot_weights)
    # Short molded studs keep the original lowest sole height and foot contact.
    for i,d in enumerate([-.040,.005,.065,.125,.170]):
        w,h=dimensions(d)
        for side in [-1,1]:
            verts=[];faces=[];s=side*w*.66
            for z,radius in [(-.014,.0042),(-.006,.0058)]:
                for j in range(10):verts.append(point(d+radius*math.cos(j*math.pi/5),s+radius*math.sin(j*math.pi/5),z))
            for j in range(10):faces.append((j,(j+1)%10,(j+1)%10+10,j+10))
            faces.extend([tuple(reversed(range(10))),tuple(range(10,20))])
            obj=mesh_obj('Football boot stud'+suffix+f'{i}-{side}',verts,faces,[studmat],[0]*len(faces),[foot_weights(v) for v in verts])
            bevel=obj.modifiers.new('Rounded stud edges','BEVEL');bevel.width=.0007;bevel.segments=2;boots.append(obj)

rig.data.pose_position='POSE';scene.frame_set(1);bpy.context.view_layer.update()
scene.render.engine='CYCLES';scene.cycles.device='CPU';scene.cycles.samples=12;scene.cycles.use_denoising=True
scene.render.use_persistent_data=True;scene.render.threads_mode='FIXED';scene.render.threads=8
scene.render.resolution_x=600;scene.render.resolution_y=800;scene.render.resolution_percentage=100
scene.render.image_settings.file_format='PNG';scene.render.image_settings.color_mode='RGB'
bpy.ops.wm.save_as_mainfile(filepath=str(ROOT/'football-kit.blend'))
report={'outfit':'Knee-high fitted knitted socks, charcoal unbranded football boots with thin soles, crossed laces and short molded studs','socks':sock_stats,'animation':'Unmodified from reviewed 155-frame natural-motion lesson','local_trial_only':True}
(ROOT/'kit-review.json').write_text(json.dumps(report,indent=2))
for angle,location in [('front',(0,-6,1.45)),('side',(5.6,-2.1,1.45))]:
    target=Vector((0,-.06,.9));scene.camera.location=location;scene.camera.rotation_euler=(target-scene.camera.location).to_track_quat('-Z','Y').to_euler();scene.camera.data.ortho_scale=2.02
    for frame in [1,33,89]:
        scene.frame_set(frame);scene.render.filepath=str(ROOT/f'{angle}-{frame:04d}.png');bpy.ops.render.render(write_still=True)
scene.frame_set(1);target=Vector((0,0,.25));scene.camera.location=(1.7,-3,.65);scene.camera.rotation_euler=(target-scene.camera.location).to_track_quat('-Z','Y').to_euler();scene.camera.data.ortho_scale=.72
scene.render.filepath=str(ROOT/'kit-detail.png');bpy.ops.render.render(write_still=True)
print('FOOTBALL_KIT_READY',json.dumps(report),flush=True)
