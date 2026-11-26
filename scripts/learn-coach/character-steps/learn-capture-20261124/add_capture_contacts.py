"""Local review: captured body with source-timed football and hand contacts.

Ball depth, finger poses and contact corrections are authored, not captured.
"""
from pathlib import Path
import bpy, json, math, numpy as np
from mathutils import Vector, Quaternion, Matrix

ROOT=Path(__file__).resolve().parent;OUT=ROOT/'front-catch-preview'
bpy.ops.wm.open_mainfile(filepath=str(OUT/'grounded-body.blend'))
scene=bpy.context.scene;rig=next(o for o in scene.objects if o.type=='ARMATURE')
ball=bpy.data.objects['Tracked football — estimated depth']
ball.hide_render=False;ball.hide_viewport=False;ball.animation_data_clear()
R=.11;N=scene.frame_end
rest={b.name:b.matrix_local.copy() for b in rig.data.bones}
parents={b.name:b.parent.name if b.parent else None for b in rig.data.bones}
relative={n:rest[p].inverted()@m if (p:=parents[n]) else m.copy() for n,m in rest.items()}
children={n:[] for n in rest}
for n,p in parents.items():
    if p:children[p].append(n)
raw=[]
for f in range(1,N+1):
    scene.frame_set(f)
    raw.append({'basis':{n:b.matrix_basis.copy() for n,b in rig.pose.bones.items()},'root':rig.location.copy()})
axes={}
for suffix,sign in [('.L',1),('.R',-1)]:
    hand=rig.data.bones['hand'+suffix];wrist=hand.head_local
    index=rig.data.bones['f_index.01'+suffix].head_local
    pinky=rig.data.bones['f_pinky.01'+suffix].head_local
    middle=rig.data.bones['f_middle.01'+suffix].head_local
    normal=(index-wrist).cross(pinky-wrist).normalized()
    if normal.x*(-sign)<0:normal=-normal
    inv=hand.matrix_local.to_3x3().inverted()
    local_n=inv@normal;finger=(inv@(middle-wrist)).normalized()
    finger=(finger-local_n*finger.dot(local_n)).normalized()
    axes[suffix]=(Matrix((finger.cross(local_n),finger,local_n)).transposed(),inv@((index+pinky+middle)/3-wrist),normal)

def ease(t):
    t=min(1,max(0,t));return t*t*(3-2*t)
def refresh(n):
    p=parents[n];poses[n]=(poses[p]@relative[n] if p else relative[n])@bases[n]
    for c in children[n]:refresh(c)
def reset(sample):
    global bases,poses
    bases={n:m.copy() for n,m in sample['basis'].items()};poses={}
    for n,p in parents.items():
        if p is None:refresh(n)
def point(n):return poses[n].translation.copy()
def assign(n,m):
    p=parents[n];inherited=poses[p]@relative[n] if p else relative[n]
    bases[n]=inherited.inverted()@m;refresh(n)
def rotate(n,q):
    m=q.to_matrix().to_4x4();m.translation=point(n);assign(n,m)
def aim(n,target):
    direction=poses[n].to_3x3()@Vector((0,1,0))
    rotate(n,direction.rotation_difference(target-point(n))@poses[n].to_quaternion())
def solve(suffix,target):
    upper='upper_arm'+suffix;lower='forearm'+suffix;end='hand'+suffix
    start=point(upper);pole=point(lower)-start
    a=rig.data.bones[upper].length;b=rig.data.bones[lower].length
    d=target-start;length=min(a+b-.001,max(abs(a-b)+.001,d.length));direction=d.normalized()
    along=(a*a-b*b+length*length)/(2*length)
    bend=(pole-direction*pole.dot(direction)).normalized()
    joint=start+direction*along+bend*math.sqrt(max(0,a*a-along*along))
    aim(upper,joint);aim(lower,start+direction*length)
    return (point(end)-target).length
def hand_rotation(suffix,normal,finger):
    normal.normalize();finger=(finger-normal*finger.dot(normal)).normalized()
    return (Matrix((finger.cross(normal),finger,normal)).transposed()@axes[suffix][0].transposed()).to_quaternion()

# The overlaid text obscures the shin in both kicks. Reduce only the two
# excessive lifts found when comparing the exported pose with the source.
leg_corrections=[];body=[];hold_centres=[]
for f,sample in enumerate(raw,1):
    reset(sample)
    weight=max(math.exp(-.5*((f-32.5)/5.0)**2),math.exp(-.5*((f-88.5)/4.5)**2))
    weight*=ease((point('foot.R').z+sample['root'].z-.16)/.15)
    original={n:poses[n].to_quaternion() for n in ['thigh.R','shin.R','foot.R','toe.R']}
    for n,angle in [('thigh.R',18),('shin.R',18),('foot.R',15),('toe.R',15)]:
        rotate(n,Quaternion((1,0,0),math.radians(angle*weight))@original[n])
    body.append({n:m.copy() for n,m in bases.items()})
    palms=[point('hand'+s)+poses['hand'+s].to_quaternion()@axes[s][1] for s in ['.L','.R']]
    hold_centres.append((palms[0]+palms[1])*.5+Vector((0,-.045,.015)))
    leg_corrections.append(weight*18)

centres=[]
for i in range(N):
    indices=[max(0,min(N-1,i+d)) for d in [-2,-1,0,1,2]]
    centres.append(sum((hold_centres[j]*w for j,w in zip(indices,[1,2,3,2,1])),Vector())/9)

# Hand-reviewed image centres at four-frame intervals, in a 360x480 source
# preview. Intermediate depth is estimated between character contact anchors.
observed=[(183,200),(179,204),(179,207),(181,202),(173,173),(172,156),(165,175),(164,227),(164,265),(165,184),(173,140),(174,132),(182,162),(181,169),(180,170),(179,175),(175,184),(175,190),(172,168),(165,156),(163,182),(159,239),(154,272),(151,201),(145,157),(140,153),(138,179),(140,195),(145,201),(152,200),(157,201),(165,203),(172,204)]
def observed_at(f):
    t=(f-1)/4;i=min(len(observed)-2,max(0,int(t)));u=t-i
    p0=Vector(observed[max(0,i-1)]);p1=Vector(observed[i]);p2=Vector(observed[i+1]);p3=Vector(observed[min(len(observed)-1,i+2)])
    return .5*((2*p1)+(-p0+p2)*u+(2*p0-5*p1+4*p2-p3)*u*u+(-p0+3*p1-3*p2+p3)*u*u*u)
events=[(18,33,49),(74,89,105)]
anchors={}
for release,touch,catch in events:
    reset({'basis':body[touch-1]})
    foot=point('foot.R');toe=point('toe.R')
    anchors[touch]=foot*.3+toe*.7+Vector((0,-.015,R+.035))
    anchors[release]=centres[release-1];anchors[catch]=centres[catch-1]

def ball_at(f):
    for release,touch,catch in events:
        if release<=f<=catch:
            a,b=(release,touch) if f<=touch else (touch,catch)
            u=(f-a)/(b-a);base=anchors[a].lerp(anchors[b],u)
            delta=observed_at(f)-observed_at(a).lerp(observed_at(b),u)
            return base+Vector((delta.x*.0057,0,-delta.y*.0057))
    return centres[f-1]
def contact_weight(f):
    for release,touch,catch in events:
        if release-3<=f<=catch+1:
            if f<release+3:return 1-ease((f-(release-3))/6)
            if f>catch-7:return ease((f-(catch-7))/7)
            return 0
    return 1

samples=[];modified=set()
for f,sample in enumerate(raw,1):
    scene.frame_set(f);reset({'basis':body[f-1]})
    centre=ball_at(f);grip=contact_weight(f);errors=[];shifts=[];finger_dist=[]
    for suffix,sign in [('.L',1),('.R',-1)]:
        original_wrist=point('hand'+suffix);original_q=poses['hand'+suffix].to_quaternion()
        normal=Vector((-sign*.9,.15,.40)).normalized()
        q=hand_rotation(suffix,normal.copy(),Vector((-sign*.15,-.95,.30)))
        desired=centre-normal*(R+.014)-q@axes[suffix][1]
        target=original_wrist.lerp(desired,grip)
        if grip>0:
            errors.append(solve(suffix,target));shifts.append((target-original_wrist).length)
            rotate('hand'+suffix,original_q.slerp(q,grip))
        # A relaxed, separated finger pose during flight; a shallow cup while
        # holding. These are explicitly authored because the export has no fingers.
        for finger in ['f_index','f_middle','f_ring','f_pinky']:
            for joint in [1,2,3]:
                name=f'{finger}.0{joint}{suffix}';rq=rest[name].to_quaternion()
                local_normal=rq.inverted()@axes[suffix][2]
                axis=Vector((0,1,0)).cross(local_normal).normalized()
                curl=[-7,1,0][joint-1]*(1-grip)+[-3,5,3][joint-1]*grip
                across=(rest['f_index.01'+suffix].translation-rest['f_pinky.01'+suffix].translation).normalized()
                spread_axis=rq.inverted()@((rq@Vector((0,1,0))).cross(across).normalized())
                spread={'f_index':6,'f_middle':2,'f_ring':-3,'f_pinky':-7}[finger]*(1-.35*grip) if joint==1 else 0
                bases[name]=(Quaternion(spread_axis,math.radians(spread))@Quaternion(axis,math.radians(curl))).to_matrix().to_4x4()
                modified.add(name)
        for joint in [1,2,3]:
            name=f'thumb.0{joint}{suffix}';normal=rest[name].to_quaternion().inverted()@axes[suffix][2]
            axis=Vector((0,1,0)).cross(normal).normalized()
            curl=[-26,-8,0][joint-1]*(1-grip)+[-18,-4,0][joint-1]*grip
            bases[name]=Quaternion(axis,math.radians(curl)).to_matrix().to_4x4();modified.add(name)
        refresh('hand'+suffix)
        for stem in ['upper_arm','forearm','hand']:modified.add(stem+suffix)
        if grip>.99:
            for stem in ['f_index','f_middle','f_ring','f_pinky','thumb']:
                for j in [1,2,3]:
                    n=f'{stem}.0{j}{suffix}'
                    for p in [point(n),poses[n]@Vector((0,rig.data.bones[n].length,0))]:finger_dist.append((p-centre).length)
    modified.update(['thigh.R','shin.R','foot.R','toe.R'])
    for n in modified:
        b=rig.pose.bones[n];b.rotation_mode='QUATERNION';b.rotation_quaternion=bases[n].to_quaternion()
        b.keyframe_insert(data_path='rotation_quaternion',frame=f,group=n)
    ball.location=centre+sample['root'];ball.keyframe_insert(data_path='location',frame=f)
    ball.rotation_euler=(0,0,0);ball.keyframe_insert(data_path='rotation_euler',frame=f)
    samples.append({'frame':f,'ball':list(ball.location),'hand_contact':grip,'wrist_shift_max':max(shifts,default=0),'ik_error':max(errors,default=0),'finger_min_distance':min(finger_dist,default=1)})

# Recheck the evaluated sole after changing the raised leg. Carry the ball with
# any final vertical correction, so contact anchors remain attached.
sole_objects=[o for o in scene.objects if o.name.startswith('Custom trainer outsole')]
floor_offsets=[]
for f in range(1,N+1):
    scene.frame_set(f);dg=bpy.context.evaluated_depsgraph_get();minimum=10
    for obj in sole_objects:
        ev=obj.evaluated_get(dg);mesh=ev.to_mesh();xyz=np.empty(len(mesh.vertices)*3,dtype=np.float32)
        mesh.vertices.foreach_get('co',xyz);xyz=xyz.reshape(-1,3);m=np.array(ev.matrix_world)
        minimum=min(minimum,float((xyz@m[:3,:3].T+m[:3,3])[:,2].min()));ev.to_mesh_clear()
    floor_offsets.append(.003-minimum)
for f,dz in enumerate(floor_offsets,1):
    scene.frame_set(f);rig.location.z=raw[f-1]['root'].z+dz;rig.keyframe_insert(data_path='location',index=2,frame=f)
    ball.location=Vector(samples[f-1]['ball'])+Vector((0,0,dz));ball.keyframe_insert(data_path='location',frame=f)
    samples[f-1]['ball']=list(ball.location)

report={'source_video':'03-front-touch-catch.mp4','source_fbx':'03-front-touch-catch.fbx','frames':N,'fps':30,
    'captured':'Body performance and original timing; no loop blending',
    'authored':['Floor offset','Four leg joint rotations reduced up to 18 degrees around obscured contacts','Hand contact adjustment','Finger poses','Football path from hand-reviewed 2D centres; estimated depth'],
    'touch_frames':[33,89],'release_frames':[18,74],'catch_frames':[49,105],
    'max_wrist_contact_correction':max(s['wrist_shift_max'] for s in samples),
    'max_ik_error':max(s['ik_error'] for s in samples),
    'post_contact_floor_correction':[min(floor_offsets),max(floor_offsets)],
    'min_held_finger_bone_distance':min(s['finger_min_distance'] for s in samples),
    'local_trial_only':True,'app_installed':False,'samples':samples}
(OUT/'contacts-review.json').write_text(json.dumps(report,indent=2))
scene.frame_set(1);bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'contact-preview.blend'))
for f in [1,18,33,43,49,74,89,101,105,129]:
    scene.frame_set(f);scene.render.filepath=str(OUT/f'contact-{f:04d}.png');bpy.ops.render.render(write_still=True)
print('CONTACT_PREVIEW_READY',json.dumps({k:v for k,v in report.items() if k!='samples'}),flush=True)
