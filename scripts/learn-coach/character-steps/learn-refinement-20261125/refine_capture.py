"""Contact-aware refinement of the reviewed capture, including a grounded reset.

The captured body timing is retained. Foot targets, ball depth, finger poses and
the final reset are authored corrections, not recovered ground truth.
"""
from pathlib import Path
import bpy,json,math,sys,numpy as np
from mathutils import Vector,Quaternion,Matrix,Euler
ROOT=Path(__file__).resolve().parent;sys.path.insert(0,str(ROOT))
from character_fit import fit_character,make_shoes,point_warp
SOURCE=ROOT.parent/'learn-capture-20261124/front-catch-preview'
bpy.ops.wm.open_mainfile(filepath=str(SOURCE/'contact-preview.blend'))
scene=bpy.context.scene;rig=next(o for o in scene.objects if o.type=='ARMATURE');ball=bpy.data.objects['Tracked football — estimated depth']
old_rest={b.name:b.matrix_local.copy() for b in rig.data.bones};raw=[]
for f in range(1,130):
    scene.frame_set(f)
    raw.append({'q':{n:(rig.matrix_world@b.matrix).to_quaternion() for n,b in rig.pose.bones.items()},
                'p':{n:(rig.matrix_world@b.matrix).translation for n,b in rig.pose.bones.items()},'ball':ball.location.copy()})
fit_character(rig);shoes,surfaces=make_shoes(rig)
ball.animation_data_clear();rig.location=(0,0,0)
rest={b.name:b.matrix_local.copy() for b in rig.data.bones};rq={n:m.to_quaternion() for n,m in rest.items()}
parents={b.name:b.parent.name if b.parent else None for b in rig.data.bones}
children={n:[] for n in rest}
for n,p in parents.items():
    if p:children[p].append(n)
relative={n:rest[p].inverted()@m if (p:=parents[n]) else m.copy() for n,m in rest.items()}
ordered=[]
def visit(n):
    ordered.append(n)
    for c in children[n]:visit(c)
for n,p in parents.items():
    if not p:visit(n)
def ease(x):
    x=max(0,min(1,x));return x*x*(3-2*x)
def refresh(n):
    p=parents[n];poses[n]=(poses[p]@relative[n] if p else relative[n])@bases[n]
    for c in children[n]:refresh(c)
def assign(n,m):
    p=parents[n];bases[n]=(poses[p]@relative[n] if p else relative[n]).inverted()@m;refresh(n)
def point(n):return poses[n].translation.copy()
def rotate(n,q):
    m=q.to_matrix().to_4x4();m.translation=point(n);assign(n,m)
def aim(n,target):
    axis=poses[n].to_3x3()@Vector((0,1,0));rotate(n,axis.rotation_difference(target-point(n))@poses[n].to_quaternion())
def solve(upper,lower,end,target,pole):
    start=point(upper);a=rig.data.bones[upper].length;b=rig.data.bones[lower].length
    v=target-start;d=min(a+b-.00001,max(abs(a-b)+.00001,v.length));direction=v.normalized()
    along=(a*a-b*b+d*d)/(2*d);bend=(pole-direction*pole.dot(direction)).normalized()
    joint=start+direction*along+bend*math.sqrt(max(0,a*a-along*along))
    aim(upper,joint);aim(lower,start+direction*d)
    return (point(end)-target).length
def sample(f):
    if f<=129:return raw[f-1]
    t=ease((f-129)/27)
    return {'q':{n:raw[-1]['q'][n].slerp(raw[0]['q'][n],t) for n in rest},
            'p':{n:raw[-1]['p'][n].lerp(raw[0]['p'][n],t) for n in rest},'ball':raw[-1]['ball'].lerp(raw[0]['ball'],t)}
def reset_body(s):
    global poses,bases
    poses={};bases={n:Matrix.Identity(4) for n in rest}
    for n in ordered:
        p=parents[n];inherited=poses[p]@relative[n] if p else relative[n]
        q=s['q'][n]@old_rest[n].to_quaternion().inverted()@rq[n]
        m=q.to_matrix().to_4x4();m.translation=point_warp(s['p'][n]) if n=='spine' or not p else inherited.translation
        poses[n]=m;bases[n]=inherited.inverted()@m

axes={}
for suffix,sign in [('.L',1),('.R',-1)]:
    w=rest['hand'+suffix].translation;i=rest['f_index.01'+suffix].translation;p=rest['f_pinky.01'+suffix].translation;m=rest['f_middle.01'+suffix].translation
    normal=(i-w).cross(p-w).normalized()
    if normal.x*(-sign)<0:normal=-normal
    inv=rest['hand'+suffix].to_3x3().inverted();normal_local=inv@normal;finger=(inv@(m-w)).normalized();finger=(finger-normal_local*finger.dot(normal_local)).normalized()
    axes[suffix]=(Matrix((finger.cross(normal_local),finger,normal_local)).transposed(),inv@((i+p+m)/3-w),normal)
def grasp_q(suffix,normal,finger):
    normal.normalize();finger=(finger-normal*finger.dot(normal)).normalized()
    return (Matrix((finger.cross(normal),finger,normal)).transposed()@axes[suffix][0].transposed()).to_quaternion()

R=.11
fixed={};plant_delta={}
for suffix in ['.L','.R']:
    p=raw[0]['p']['foot'+suffix]
    fixed[suffix]=Vector((p.x*.94,p.y,rest['foot'+suffix].translation.z+.017))
    delta=(raw[0]['q']['foot'+suffix]@old_rest['foot'+suffix].to_quaternion().inverted()).to_euler()
    plant_delta[suffix]=Quaternion((0,0,1),delta.z)

observed=[(183,200),(179,204),(179,207),(181,202),(173,173),(172,156),(165,175),(164,227),(164,265),(165,184),(173,140),(174,132),(182,162),(181,169),(180,170),(179,175),(175,184),(175,190),(172,168),(165,156),(163,182),(159,239),(154,272),(151,201),(145,157),(140,153),(138,179),(140,195),(145,201),(152,200),(157,201),(165,203),(172,204)]
def observation(f):
    if f>129:return observation(129).lerp(observation(1),ease((f-129)/27))
    t=(f-1)/4;i=min(len(observed)-2,int(t));u=t-i
    a=Vector(observed[max(0,i-1)]);b=Vector(observed[i]);c=Vector(observed[i+1]);d=Vector(observed[min(len(observed)-1,i+2)])
    return .5*(2*b+(-a+c)*u+(2*a-5*b+4*c-d)*u*u+(-a+3*b-3*c+d)*u*u*u)
def flight_activity(f):
    return max(ease((f-21)/5)*(1-ease((f-38)/7)),ease((f-77)/5)*(1-ease((f-94)/8))) if f<=129 else 0

body_frames=[];hold_centres=[];foot_errors=[];foot_targets=[]
for f in range(1,157):
    s=sample(f);reset_body(s)
    # Keep both ankles reachable without stretching a supporting leg.
    max_z=10
    for suffix in ['.L','.R']:
        hip=point('thigh'+suffix);ankle=fixed[suffix]
        L=rig.data.bones['thigh'+suffix].length+rig.data.bones['shin'+suffix].length-.009
        horizontal=(Vector((hip.x,hip.y,0))-Vector((ankle.x,ankle.y,0))).length
        max_z=min(max_z,ankle.z+math.sqrt(max(.01,L*L-horizontal*horizontal))-(hip.z-point('spine').z))
    if point('spine').z>max_z:
        m=poses['spine'].copy();m.translation.z=max_z;assign('spine',m)
    activity=flight_activity(f)
    right=fixed['.R'].copy()
    if activity:
        # Smooth the existing capture locally, retaining its timing and knee lift.
        weights=[1,2,3,2,1];p=sum((raw[max(0,min(128,f-1+d))]['p']['foot.R']*w for d,w in zip(range(-2,3),weights)),Vector())/9
        initial=raw[0]['p']['foot.R'];lift=max(0,p.z-initial.z)
        right+=Vector(((p.x-initial.x)*.8,(p.y-initial.y)*.62,lift*.80))*activity
    errors=[]
    for suffix,sign,target in [('.L',1,fixed['.L']),('.R',-1,right)]:
        errors.append(solve('thigh'+suffix,'shin'+suffix,'foot'+suffix,target,Vector((sign*.12,-1,.05))))
        delta=plant_delta[suffix]
        if suffix=='.R' and activity:
            e=(s['q']['foot.R']@old_rest['foot.R'].to_quaternion().inverted()).to_euler()
            e.x=max(math.radians(-30),min(math.radians(14),e.x*.65));e.y=max(-.12,min(.12,e.y*.25))
            delta=delta.slerp(Euler(e,'XYZ').to_quaternion(),activity)
        rotate('foot'+suffix,delta@rq['foot'+suffix]);rotate('toe'+suffix,delta@rq['toe'+suffix])
        outsole=bpy.data.objects['Custom trainer outsole'+suffix]
        transform=poses['foot'+suffix]@rest['foot'+suffix].inverted()
        minimum=min((transform@v.co).z for v in outsole.data.vertices)
        if minimum<.003:
            target=target+Vector((0,0,.003-minimum))
            errors.append(solve('thigh'+suffix,'shin'+suffix,'foot'+suffix,target,Vector((sign*.12,-1,.05))))
            rotate('foot'+suffix,delta@rq['foot'+suffix]);rotate('toe'+suffix,delta@rq['toe'+suffix])
    foot_errors.append(max(errors));foot_targets.append(right.copy())
    body_frames.append({n:m.copy() for n,m in bases.items()})
    centre=s['ball'].copy();centre.x*=.95;centre.y+=.035;centre.z=.4*(381-observation(f).y)*.006+.6*centre.z
    hold_centres.append(centre)

events=[(18,33,49),(74,89,105)];anchors={}
def reset_bases(b):
    global bases,poses
    bases={n:m.copy() for n,m in b.items()};poses={}
    for n,p in parents.items():
        if not p:refresh(n)
for release,touch,catch in events:
    reset_bases(body_frames[touch-1]);delta=poses['foot.R'].to_quaternion()@rq['foot.R'].inverted()
    surface=poses['foot.R']@surfaces['.R'];anchors[touch]=surface+(delta@Vector((0,0,1)))*(R+.002)
    anchors[release]=hold_centres[release-1];anchors[catch]=hold_centres[catch-1]
def ball_at(f):
    for release,touch,catch in events:
        if release<=f<=catch:
            a,b=(release,touch) if f<=touch else (touch,catch);u=(f-a)/(b-a)
            diff=observation(f)-observation(a).lerp(observation(b),u)
            return anchors[a].lerp(anchors[b],u)+Vector((diff.x*.006,0,-diff.y*.006))
    return hold_centres[f-1]
def grip_at(f):
    for release,touch,catch in events:
        if release-3<=f<=catch:
            if f<release+3:return 1-ease((f-release+3)/6)
            if f>catch-7:return ease((f-catch+7)/7)
            return 0
    return 1

samples=[];frames=[]
for f in range(1,157):
    reset_bases(body_frames[f-1]);centre=ball_at(f);grip=grip_at(f);errors=[];wrist_bends=[];finger_clearance=[]
    for suffix,sign in [('.L',1),('.R',-1)]:
        old_wrist=point('hand'+suffix);old_q=poses['hand'+suffix].to_quaternion()
        normal=Vector((-sign*.90,.15,.40)).normalized();lift=max(-.6,min(.30,-.35+(centre.z-1.20)*2.5))
        q=grasp_q(suffix,normal.copy(),Vector((-sign*.15,-.95,lift)))
        relax=flight_activity(f)*(1-grip)
        relaxed_wrist=old_wrist+Vector((sign*.025,.075,-.14))*relax
        target=relaxed_wrist.lerp(centre-normal*(R+.031)-q@axes[suffix][1],grip)
        # Open slightly around the ball while entering/leaving a catch. A direct
        # wrist blend otherwise cuts the palm through the sphere mid-transition.
        target-=normal*(.035*4*grip*(1-grip))
        if grip<.99:
            shoulder=point('upper_arm'+suffix);reach=rig.data.bones['upper_arm'+suffix].length+rig.data.bones['forearm'+suffix].length-.015
            if (target-shoulder).length>reach:target=shoulder+(target-shoulder).normalized()*reach
        hand_q=old_q.slerp(grasp_q(suffix,Vector((-sign*.95,-.05,.15)),Vector((-sign*.1,-.55,-.8))),relax*.65).slerp(q,grip)
        if grip or relax:
            pole=point('forearm'+suffix)-point('upper_arm'+suffix)
            errors.append(solve('upper_arm'+suffix,'forearm'+suffix,'hand'+suffix,target,pole))
            d=(point('hand'+suffix)-point('forearm'+suffix)).normalized()
            sharing=(hand_q@Vector((0,1,0))).rotation_difference(d)@hand_q
            rotate('forearm'+suffix,poses['forearm'+suffix].to_quaternion().slerp(sharing,.70*max(grip,relax)))
            rotate('hand'+suffix,hand_q)
            if suffix == '.R' and grip > 0:
                # Swivel the elbow around the shoulder-to-wrist line to clear the jersey.
                # This keeps the hand on the ball through the hold and receive.
                shoulder = point('upper_arm.R')
                elbow = point('forearm.R')
                axis = (point('hand.R') - shoulder).normalized()
                outward = (shoulder - point('upper_arm.L')).normalized()
                radius = elbow - shoulder
                bend = (radius - axis * radius.dot(axis)).normalized()
                lateral = (outward - axis * outward.dot(axis)).normalized()
                angle = math.atan2(bend.cross(lateral).dot(axis), bend.dot(lateral))
                clearance = (elbow - point('spine.003')).dot(outward)
                strength = ease((.245 - clearance) / .095) * grip
                swivel = Quaternion(axis, max(-.66, min(.66, angle)) * strength)
                rotate('upper_arm.R', swivel @ poses['upper_arm.R'].to_quaternion())
                rotate('hand.R', hand_q)
            wrist_bends.append(math.degrees(d.angle(poses['hand'+suffix].to_quaternion()@Vector((0,1,0)))))
        for stem in ['f_index','f_middle','f_ring','f_pinky','thumb']:
            for j in [1,2,3]:
                n=f'{stem}.0{j}{suffix}';local_normal=rq[n].inverted()@axes[suffix][2]
                axis=Vector((0,1,0)).cross(local_normal).normalized()
                if stem=='thumb':curl=[-26,-8,0][j-1]*(1-grip)+[-18,-4,0][j-1]*grip;spread=0
                else:
                    curl=[-7,1,0][j-1]*(1-grip)+[-3,5,3][j-1]*grip
                    spread={'f_index':6,'f_middle':2,'f_ring':-3,'f_pinky':-7}[stem]*(1-.35*grip) if j==1 else 0
                across=(rest['f_index.01'+suffix].translation-rest['f_pinky.01'+suffix].translation).normalized()
                spread_axis=rq[n].inverted()@((rq[n]@Vector((0,1,0))).cross(across).normalized())
                bases[n]=(Quaternion(spread_axis,math.radians(spread))@Quaternion(axis,math.radians(curl))).to_matrix().to_4x4()
        refresh('hand'+suffix)
        if grip>.99:
            for stem in ['f_index','f_middle','f_ring','f_pinky','thumb']:
                for j in [1,2,3]:
                    n=f'{stem}.0{j}{suffix}'
                    for p in [point(n),poses[n]@Vector((0,rig.data.bones[n].length,0))]:finger_clearance.append((p-centre).length-R)
    frames.append({n:m.copy() for n,m in bases.items()})
    samples.append({'frame':f,'ball':list(centre),'held':grip>.99,'hand_contact':grip,'ik_error':max(errors,default=0),'foot_error':foot_errors[f-1],
        'wrist_bend_max':max(wrist_bends,default=0),'finger_bone_clearance':min(finger_clearance,default=1),
        'support_ankle':list(point('foot.L')),'right_ankle':list(point('foot.R'))})
    for n,b in rig.pose.bones.items():
        b.rotation_mode='QUATERNION';b.rotation_quaternion=bases[n].to_quaternion();b.location=bases[n].translation
        b.keyframe_insert(data_path='rotation_quaternion',frame=f,group=n)
        if n=='spine' or not parents[n]:b.keyframe_insert(data_path='location',frame=f,group=n)
    ball.location=centre;ball.keyframe_insert(data_path='location',frame=f);ball.rotation_euler=(0,0,0)

scene.frame_start=1;scene.frame_end=155;scene.render.fps=30
report={'source':'03-front-touch-catch.fbx, reviewed capture from supplied video','frames':155,'fps':30,'duration':155/30,
    'character_edits':'Subtle waist/shoulder taper, 15 mm leg proportion adjustment, closer jersey fit, shorter shorts; original face and trial marks retained',
    'shoes':'Locally modelled rounded 276 mm trainers with thinner soles and bound laces',
    'motion_edits':'Planted foot targets; compact kicking reach; reduced ankle roll; lower source-guided hold; shared wrist roll; 0.9 s authored grounded reset',
    'max_foot_ik_error':max(s['foot_error'] for s in samples),'max_hand_ik_error':max(s['ik_error'] for s in samples),
    'min_held_finger_bone_clearance':min(s['finger_bone_clearance'] for s in samples),
    'support_ankle_drift':max((Vector(s['support_ankle'])-Vector(samples[0]['support_ankle'])).length for s in samples),
    'loop_ball_error':(Vector(samples[0]['ball'])-Vector(samples[-1]['ball'])).length,
    'loop_rotation_error_degrees':max(math.degrees(frames[0][n].to_quaternion().rotation_difference(frames[-1][n].to_quaternion()).angle) for n in rest),
    'local_trial_only':True,'samples':samples}
(ROOT/'refinement-review.json').write_text(json.dumps(report,indent=2))
assert report['max_foot_ik_error']<.001,report['max_foot_ik_error']
assert report['max_hand_ik_error']<.003,report['max_hand_ik_error']
assert report['min_held_finger_bone_clearance']>.006,report['min_held_finger_bone_clearance']
assert report['support_ankle_drift']<.001,report['support_ankle_drift']
assert report['loop_ball_error']<.0001,report['loop_ball_error']
scene.render.engine='CYCLES';scene.cycles.device='CPU';scene.cycles.samples=8;scene.cycles.use_denoising=True
scene.render.use_persistent_data=True;scene.render.threads_mode='FIXED';scene.render.threads=8
scene.render.resolution_x=600;scene.render.resolution_y=800;scene.render.resolution_percentage=100
target=Vector((0,-.06,.90));scene.camera.location=(0,-6,1.45);scene.camera.rotation_euler=(target-scene.camera.location).to_track_quat('-Z','Y').to_euler();scene.camera.data.ortho_scale=2.02
scene.frame_set(1);bpy.ops.wm.save_as_mainfile(filepath=str(ROOT/'refined-capture.blend'))
print('REFINEMENT_READY',json.dumps({k:v for k,v in report.items() if k!='samples'}),flush=True)
if '--check-only' in sys.argv:sys.exit(0)
for angle,location in [('Front',(0,-6,1.45)),('Side',(5.6,-2.1,1.45))]:
    scene.camera.location=location;scene.camera.rotation_euler=(target-scene.camera.location).to_track_quat('-Z','Y').to_euler()
    for f in [1,33,49,89,129,143]:
        scene.frame_set(f);scene.render.filepath=str(ROOT/f'{angle.lower()}-{f:04d}.png');bpy.ops.render.render(write_still=True)
