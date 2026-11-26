"""Refine only the boots; retain the accepted socks and reviewed animation."""
from pathlib import Path
import bpy,math,json,numpy as np
from mathutils import Vector,Matrix
from mathutils.bvhtree import BVHTree
ROOT=Path(__file__).resolve().parent
bpy.ops.wm.open_mainfile(filepath=str(ROOT.parent/'learn-kit-20261125/football-kit.blend'))
scene=bpy.context.scene;rig=next(o for o in scene.objects if o.type=='ARMATURE');scene.frame_set(1)
rig.data.pose_position='REST';bpy.context.view_layer.update()

def material(name,color,rough=.65,grain=False):
    m=bpy.data.materials.new('Boot II '+name);m.use_nodes=True;n=m.node_tree.nodes;l=m.node_tree.links;p=n.get('Principled BSDF')
    p.inputs['Base Color'].default_value=(*color,1);p.inputs['Roughness'].default_value=rough
    p.inputs['Specular IOR Level'].default_value=.28
    if grain:
        noise=n.new('ShaderNodeTexNoise');noise.inputs['Scale'].default_value=480;noise.inputs['Detail'].default_value=2
        bump=n.new('ShaderNodeBump');bump.inputs['Strength'].default_value=.20;bump.inputs['Distance'].default_value=.00022
        l.new(noise.outputs['Fac'],bump.inputs['Height']);l.new(bump.outputs['Normal'],p.inputs['Normal'])
    return m
upper=material('graphite upper',(.033,.044,.047),.64,True)
reinforcement=material('heel and toe reinforcement',(.019,.025,.027),.72,True)
tongue=material('woven tongue',(.010,.016,.017),.91,True)
eyestay=material('lace support panels',(.065,.078,.079),.7,True)
rubber=material('thin black soleplate',(.012,.019,.017),.61)
accent=material('green molded details',(.018,.13,.052),.66)
stitch=material('subtle stitching',(.14,.17,.16),.85)
lace=material('soft off-white laces',(.63,.69,.65),.9,True)

def mesh_obj(name,verts,faces,mats,indices,weight_fn,subdiv=0):
    mesh=bpy.data.meshes.new(name);mesh.from_pydata(verts,[],faces);mesh.update();obj=bpy.data.objects.new(name,mesh);scene.collection.objects.link(obj);obj.parent=rig;obj.matrix_parent_inverse=Matrix.Identity(4)
    for m in mats:mesh.materials.append(m)
    for p,idx in zip(mesh.polygons,indices):p.material_index=idx;p.use_smooth=True
    groups={}
    for i,v in enumerate(verts):
        for n,w in (weight_fn(v) if callable(weight_fn) else weight_fn[i]).items():
            if w<=1e-6:continue
            if n not in groups:groups[n]=obj.vertex_groups.new(name=n)
            groups[n].add([i],w,'REPLACE')
    arm=obj.modifiers.new('Follow the reviewed foot motion','ARMATURE');arm.object=rig
    if subdiv:
        sub=obj.modifiers.new('Smooth fitted upper','SUBSURF');sub.levels=subdiv;sub.render_levels=subdiv
    return obj
def tube(name,path,radius,mat,weight_fn,sides=8):
    verts=[];faces=[]
    for i,c in enumerate(path):
        axis=(path[min(i+1,len(path)-1)]-path[max(0,i-1)]).normalized();a=axis.cross(Vector((0,0,1))).normalized()
        if a.length<.1:a=Vector((1,0,0))
        b=axis.cross(a).normalized()
        for j in range(sides):verts.append(c+radius*(a*math.cos(j*2*math.pi/sides)+b*math.sin(j*2*math.pi/sides)))
    for i in range(len(path)-1):
        for j in range(sides):faces.append((i*sides+j,i*sides+(j+1)%sides,(i+1)*sides+(j+1)%sides,(i+1)*sides+j))
    return mesh_obj(name,verts,faces,[mat],[0]*len(faces),weight_fn)
for obj in list(scene.objects):
    if obj.name.startswith('Football boot'):bpy.data.objects.remove(obj,do_unlink=True)

for suffix,sign in [('.L',1),('.R',-1)]:
    ankle=rig.data.bones['foot'+suffix].head_local.copy();toe=rig.data.bones['toe'+suffix].tail_local.copy();fwd=Vector((toe.x-ankle.x,toe.y-ankle.y,0)).normalized();lat=Vector((-fwd.y,fwd.x,0));medial=-sign
    def point(d,s,z):
        asym=medial*float(np.interp(d,[-.1,.04,.1,.18,.23],[0,0,.0025,.0045,.0045]))
        return Vector((ankle.x,ankle.y,0))+fwd*d+lat*(s+asym)+Vector((0,0,z))
    def weights(v):
        d=(v-Vector((ankle.x,ankle.y,0))).dot(fwd);t=max(0,min(.6,(d-.09)*5));return {'foot'+suffix:1-t,'toe'+suffix:t}
    profile=[(-.066,.002,.047),(-.059,.023,.070),(-.041,.033,.088),(-.015,.037,.091),(.008,.036,.089),(.034,.038,.082),(.065,.045,.081),(.095,.050,.058),(.120,.051,.043),(.150,.047,.034),(.177,.036,.030),(.196,.020,.027),(.207,.002,.021)]
    def dimensions(d):return tuple(float(np.interp(d,[r[0] for r in profile],[r[k] for r in profile])) for k in [1,2])
    def edge_height(d,s=0):
        toe_up=3*max(0,(d-.16))**2
        arch=.002*math.exp(-((d-.025)/.04)**2)
        inner=.002*max(0,medial*s/.045)*math.exp(-((d-.025)/.04)**2)
        return .004+toe_up+arch+inner
    def surface(d,s):
        w,h=dimensions(d);bottom=edge_height(d,s);return bottom+(h-bottom)*max(0,1-(s/w)**2)**.50
    ds=np.linspace(profile[0][0],profile[-1][0],74)
    for part in ['upper','sole']:
        verts=[];faces=[];indices=[];N=64 if part=='upper' else 16
        for d in ds:
            w,h=dimensions(d)
            for j in range(N):
                if part=='upper':
                    theta=math.pi*j/(N-1);s=w*math.cos(theta);z=surface(d,s)
                else:
                    theta=j*2*math.pi/N;s=(w+.0005)*math.cos(theta);z=edge_height(d,s)-.003+.003*math.sin(theta)
                verts.append(point(d,s,z))
        for i in range(len(ds)-1):
            for j in range(N if part=='sole' else N-1):
                ids=(i*N+j,i*N+(j+1)%N,(i+1)*N+(j+1)%N,(i+1)*N+j)
                d=(ds[i]+ds[i+1])*.5;theta=math.pi*(j+.5)/(N-1);s=dimensions(d)[0]*math.cos(theta)
                if part=='upper' and ((d+.009)/.040)**2+(s/.0305)**2<1 and surface(d,s)>.064:continue
                idx=0
                if part=='upper':
                    if d<-.031 or d>.158:idx=1
                    if -.002<d<.098 and abs(s)<.0175:idx=2
                    elif .015<d<.096 and .0175<=abs(s)<.028:idx=3
                faces.append(ids);indices.append(idx)
        faces.extend([tuple(reversed(range(N))),tuple((len(ds)-1)*N+j for j in range(N))]);indices.extend([0,0])
        mesh_obj('Football boot '+part+suffix,verts,faces,[upper,reinforcement,tongue,eyestay] if part=='upper' else [rubber],indices,weights,1)
    # Fit the soft collar to the accepted sock, instead of leaving a dark gap
    # above a cut-out upper. The sock mesh itself is not modified.
    sock=bpy.data.objects['Football sock'+suffix];ev=sock.evaluated_get(bpy.context.evaluated_depsgraph_get());sockmesh=ev.to_mesh()
    sm=rig.matrix_world.inverted()@ev.matrix_world
    sv=[sm@v.co for v in sockmesh.vertices];sockmesh.calc_loop_triangles();sf=[tuple(p.vertices) for p in sockmesh.loop_triangles]
    sw=[{sock.vertex_groups[g.group].name:g.weight for g in v.groups if sock.vertex_groups[g.group].name in rig.data.bones} for v in sockmesh.vertices]
    socktree=BVHTree.FromPolygons(sv,sf,all_triangles=True);ev.to_mesh_clear()
    def sampled_weights(hit,index):
        ids=sf[index];a,b,c=[sv[i] for i in ids];u=b-a;v=c-a;w=hit-a;den=u.dot(u)*v.dot(v)-u.dot(v)**2
        s=(w.dot(u)*v.dot(v)-w.dot(v)*u.dot(v))/den;t=(w.dot(v)*u.dot(u)-w.dot(u)*u.dot(v))/den
        bary=np.maximum([1-s-t,s,t],0);bary/=sum(bary);out={}
        for i,k in zip(ids,bary):
            for n,value in sw[i].items():out[n]=out.get(n,0)+float(k)*value
        total=sum(out.values());return {n:w/total for n,w in out.items()}
    bottom=[];top=[];top_weights=[];N=80
    for j in range(N):
        theta=j*2*math.pi/N;d=-.009+.040*math.cos(theta);s=.0305*math.sin(theta)
        bottom.append(point(d,s,surface(d,s)-.0003))
        height=.078+.010*(1-math.cos(theta))*.5;origin=Vector((ankle.x,ankle.y,height));direction=fwd*math.cos(theta)+lat*math.sin(theta)
        hit,normal,index,distance=socktree.ray_cast(origin,direction,.18)
        assert hit is not None,(suffix,j)
        top.append(hit+direction*.0028);top_weights.append(sampled_weights(hit,index))
    verts=[];faces=[];collar_weights=[]
    rows=[0,.15,.5,.72,.85,1]
    for t in rows:
        for a,b,upper_weights in zip(bottom,top,top_weights):
            p=a.lerp(b,t);lower_weights=weights(a);w={n:lower_weights.get(n,0)*(1-t)+upper_weights.get(n,0)*t for n in set(lower_weights)|set(upper_weights)}
            if p.z>=.0755:
                origin=Vector((ankle.x,ankle.y,p.z));direction=(p-origin).normalized();hit,normal,index,distance=socktree.ray_cast(origin,direction,.18)
                if hit is not None:
                    if (p-origin).length<distance+.003:p=hit+direction*.003
                    w=sampled_weights(hit,index)
            verts.append(p);collar_weights.append(w)
    for row in range(len(rows)-1):
        for j in range(N):faces.append((row*N+j,row*N+(j+1)%N,(row+1)*N+(j+1)%N,(row+1)*N+j))
    obj=mesh_obj('Football boot fitted collar'+suffix,verts,faces,[tongue],[0]*len(faces),collar_weights,1)
    solid=obj.modifiers.new('Soft ankle collar thickness','SOLIDIFY');solid.thickness=.001;solid.offset=0
    def collar_rim_weights(v):return top_weights[min(range(N),key=lambda i:(top[i]-v).length_squared)]
    tube('Football boot collar rim'+suffix,top+[top[0]],.0007,reinforcement,collar_rim_weights)
    for side in [-1,1]:
        path=[point(d,side*(dimensions(d)[0]+.0001),edge_height(d,side*dimensions(d)[0])+.0003) for d in np.linspace(-.055,.197,65)]
        tube('Football boot sole seam'+suffix+str(side),path,.00045,stitch,weights)
        # Curved overlays give the quarter a functional athletic panel shape.
        for strip in [0,1]:
            path=[]
            for t in np.linspace(0,1,30):
                d=-.040+t*.123;w,h=dimensions(d);s=side*w*(.89-.16*math.sin(t*math.pi)+strip*.035)
                path.append(point(d,s,surface(d,s)+.0005))
            tube('Football boot quarter stitch'+suffix+f'{side}-{strip}',path,.00065,accent if strip==0 else stitch,weights)
        # Lace support seams, running alongside a contrasting central tongue.
        path=[point(d,side*.0185,surface(d,side*.0185)+.0003) for d in np.linspace(.018,.092,24)]
        tube('Football boot tongue seam'+suffix+str(side),path,.0005,stitch,weights)
    # Toe-flex seams follow the rounded forefoot, rather than straight bars.
    for row in [0,1,2]:
        path=[]
        for t in np.linspace(-1,1,40):
            d=.112+row*.012+.015*(1-t*t);w,h=dimensions(d);s=t*w*.88
            path.append(point(d,s,surface(d,s)+.0003))
        tube('Football boot forefoot seam'+suffix+str(row),path,.00055,stitch,weights)
    # More complete lacing: eyelets, curved crossed segments and a small bow.
    rows=[.020,.032,.044,.056,.068,.080,.090]
    for i,d in enumerate(rows):
        width=.0165-.003*(d/.1)
        for side in [-1,1]:
            center=point(d,side*width,surface(d,side*width)+.0008);path=[]
            for a in np.linspace(0,2*math.pi,17):path.append(center+fwd*(.0015*math.cos(a))+lat*(.0012*math.sin(a)))
            tube('Football boot eyelet'+suffix+f'{i}-{side}',path,.00045,reinforcement,weights,6)
        if i==len(rows)-1:continue
        for direction in [-1,1]:
            path=[]
            for t in np.linspace(0,1,18):
                along=d+t*(rows[i+1]-d);s=direction*width*(2*t-1);z=surface(along,s)+.00055+.0003*math.sin(math.pi*t)
                path.append(point(along,s,z))
            tube('Football boot lace'+suffix+f'{i}-{direction}',path,.00085,lace,weights)
    for side in [-1,1]:
        path=[]
        for a in np.linspace(0,2*math.pi,33):
            d=.015+.004*math.sin(a);s=side*(.004+.006*(1-math.cos(a)));path.append(point(d,s,surface(d,s)+.001))
        tube('Football boot lace bow'+suffix+str(side),path,.00085,lace,weights)
    # Oval molded studs and an arched, narrow soleplate, without a trainer heel.
    for i,d in enumerate([-.041,-.005,.070,.124,.171]):
        w,h=dimensions(d)
        for side in [-1,1]:
            s=side*w*.64;verts=[];faces=[]
            for z,scale in [(-.014,.75),(edge_height(d,s)-.005,1)]:
                for j in range(12):
                    a=j*math.pi/6;verts.append(point(d+.0063*scale*math.cos(a),s+.0038*scale*math.sin(a),z))
            for j in range(12):faces.append((j,(j+1)%12,(j+1)%12+12,j+12))
            faces.extend([tuple(reversed(range(12))),tuple(range(12,24))]);obj=mesh_obj('Football boot stud'+suffix+f'{i}-{side}',verts,faces,[accent],[0]*len(faces),weights)
            bevel=obj.modifiers.new('Rounded molded stud edges','BEVEL');bevel.width=.0008;bevel.segments=2

rig.data.pose_position='POSE';scene.frame_set(1);bpy.context.view_layer.update()
scene.render.engine='CYCLES';scene.cycles.device='CPU';scene.cycles.samples=16;scene.cycles.use_denoising=True;scene.render.use_persistent_data=True;scene.render.threads_mode='FIXED';scene.render.threads=8
scene.render.resolution_x=600;scene.render.resolution_y=800;scene.render.resolution_percentage=100
scene.render.image_settings.file_format='PNG';scene.render.image_settings.color_mode='RGB'
bpy.ops.wm.save_as_mainfile(filepath=str(ROOT/'football-kit.blend'))
for name,location,target,scale,f in [
    ('boot-detail',(1.7,-3,.65),(0,0,.25),.72,1),
    ('boot-side',(3,-.5,.25),(0,0,.13),.58,1),
    ('front-0001',(0,-6,1.45),(0,-.06,.9),2.02,1),
    ('side-0033',(5.6,-2.1,1.45),(0,-.06,.9),2.02,33)]:
    scene.frame_set(f);scene.camera.location=location;scene.camera.rotation_euler=(Vector(target)-scene.camera.location).to_track_quat('-Z','Y').to_euler();scene.camera.data.ortho_scale=scale
    scene.render.filepath=str(ROOT/f'{name}.png');bpy.ops.render.render(write_still=True)
report={'boots':'Anatomical asymmetry, narrower waist and heel, low rounded toe, curved thin soleplate, defined tongue and eyelets, crossed laces with bow, stitched forefoot and oval molded studs','socks':'Accepted knee-high socks retained without edits','source_assets':'Original locally modelled geometry; no downloaded third-party model used','local_trial_only':True}
(ROOT/'boot-review.json').write_text(json.dumps(report,indent=2));print('BOOTS_READY',flush=True)
