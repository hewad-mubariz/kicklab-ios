"""Load the original studio Maya meshes and their keyed transforms into Blender."""
import math
import re
from pathlib import Path

import bpy


def load_scene(file):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc=bpy.context.scene
    objects={}; render_objects={}; shapes={}; materials={}; keys={}; parents={}; curves={}
    links=[]
    for line in Path(file).read_text().splitlines():
        if line.startswith('createNode'):
            typ=line.split()[1]
            name=re.search(r'-n "([^"]+)',line)[1]
            parent=re.search(r'-p "([^"]+)',line)
            parents[name]=parent[1] if parent else None
            if typ=='transform':
                obj=bpy.data.objects.new(name,None);sc.collection.objects.link(obj)
                if parent:obj.parent=objects[parent[1]]
                objects[name]=obj
            elif typ=='mesh': shapes[name]={}
            elif typ=='lambert': materials[name]=bpy.data.materials.new(name)
            elif typ=='camera':
                obj=objects[parent[1]]
                data=bpy.data.cameras.new(name);data.clip_end=30000
                camera=bpy.data.objects.new(name,data);sc.collection.objects.link(camera);camera.parent=obj
                render_objects[parent[1]]=camera
            continue
        if line.startswith('select -ne'):
            name=line.split('"')[1];typ='transform';obj=objects[name];continue
        if line.startswith('connectAttr'):
            links.append(re.findall(r'"([^"]+)"',line));continue
        if not line.startswith('setAttr'):continue
        attr=line.split('"')[1]
        val=line.rstrip(';').split('"')[-1].strip()
        if typ=='transform' and attr in ['.r','.t']:
            v=list(map(float,val.split()))
            if attr=='.t':obj.location=v
            else:obj.rotation_euler=[math.radians(x) for x in v]
        if typ=='lambert' and attr=='.c': materials[name].diffuse_color=(*map(float,val.split()),1)
        if typ=='mesh' and attr.startswith('.vt'):
            v=list(map(float,val.split()));shapes[name]['vs']=list(zip(v[::3],v[1::3],v[2::3]))
        if typ=='mesh' and attr.startswith('.ed'):
            e=list(map(int,val.split()));shapes[name]['ed']=list(zip(e[::3],e[1::3]))
        if typ=='mesh' and attr.startswith('.fc'):
            s=shapes[name]; ed=s['ed'];fs=[]
            for face in val.split('f ')[1:]:
                n,*ring=map(int,face.split());assert n==len(ring)
                sides=[ed[i] if i>=0 else ed[-i-1][::-1] for i in ring]
                assert all(b==c for (_,b),(c,_) in zip(sides,sides[1:]+sides[:1]))
                fs.append([a for a,_ in sides])
            me=bpy.data.meshes.new(name);me.from_pydata(s['vs'],[],fs);me.update()
            assert not me.validate(verbose=False)
            for p in me.polygons:p.use_smooth=True
            shape=bpy.data.objects.new(name,me);sc.collection.objects.link(shape);shape.parent=objects[parents[name]]
            render_objects[parents[name]]=shape
        if typ.startswith('animCurve') and attr.startswith('.ktv'):
            v=list(map(float,val.split()));keys[name]=list(zip(v[::2],v[1::2]))
        if typ=='camera' and attr=='.o':data.type='ORTHO' if int(val) else 'PERSP'
        if typ=='camera' and attr=='.ow':data.ortho_scale=float(val)

    for src,dst in links:
        a,aa=src.split('.',1);b,bb=dst.split('.',1)
        if aa=='iog': render_objects[parents[a]].data.materials.append(materials[b[:-2]])
        if a in keys:
            curves[b,bb]=keys[a]
            obj=objects[b];axis='xyz'.index(bb[-1]);isrot=bb[0]=='r'
            for f,v in keys[a]:
                prop='rotation_euler' if isrot else 'location'
                getattr(obj,prop)[axis]=math.radians(v) if isrot else v
                obj.keyframe_insert(data_path=prop,index=axis,frame=f)
    for o in objects.values():
        if o.animation_data:
            a=o.animation_data.action;slot=o.animation_data.action_slot
            for layer in a.layers:
                for strip in layer.strips:
                    for fc in strip.channelbag(slot).fcurves:
                        for k in fc.keyframe_points:k.interpolation='LINEAR'
    return sc, objects, render_objects, curves
