"""Export an editable Maya ASCII scene for one original football lesson.

Run with Blender's Python (the choreography uses mathutils):
  blender -b --python-exit-code 1 -P footballer.py -- output/study.ma touchCatch
Coordinates are centimetres, +Y up, +Z forward. Frames are sampled at 30 fps.
"""
import argparse
import json
import math
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from studio_moves import STRIKE_ANKLE, STRIKE_PITCH, animate, foot_swing, plans

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('output', type=Path)
parser.add_argument('move', nargs='?', default='closeControl', choices=['closeControl', 'otherFoot', 'changeHeight', *plans])
args = parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else None)
kicking_side = 'L' if args.move in ('otherFoot','otherFootCatch') else 'R'
mirror = -1 if kicking_side == 'L' else 1

lines = ['//Maya ASCII 2025 scene', 'requires maya "2025";',
         'currentUnit -l centimeter -a degree -t ntsc;']
links = []
materials = {'Shirt':'287b65', 'Yoke':'45a78a', 'Leaf':'bbec97', 'Deep':'173c41',
             'Shorts':'213c49', 'Sock':'e7edd8', 'Skin':'bc7956', 'Lip':'884d40',
             'Hair':'252f31', 'Boot':'ed8050', 'Sole':'38464a', 'White':'faf5e5',
             'Panel':'244148', 'Gold':'edbe70'}


def nums(items):
    return ' '.join(f'{v:.6f}'.rstrip('0').rstrip('.') or '0' for v in items)


def transform(name, parent=None, loc=(0,0,0), rot=(0,0,0)):
    parent_flag = f' -p "{parent}"' if parent else ''
    lines.append(f'createNode transform {"-s " if name == "persp" else ""}-n "{name}"{parent_flag};')
    for attr, values in [('t',loc), ('r',rot)]:
        if any(values):
            lines.append(f'setAttr ".{attr}" -type "double3" {nums(values)};')
    return name


def mesh(name, parent, vs, faces, mat):
    transform(name, parent)
    shape = name + 'Shape'
    lines.append(f'createNode mesh -n "{shape}" -p "{name}";')
    lines.append(f'setAttr -s {len(vs)} ".vt[0:{len(vs)-1}]" ' + ' '.join(nums(v) for v in vs) + ';')
    edges, index, rings = [], {}, []
    for face in faces:
        ring = []
        for a,b in zip(face, face[1:]+face[:1]):
            key = tuple(sorted((a,b)))
            if key not in index:
                index[key] = len(edges)
                edges.append((a,b))
            i = index[key]
            ring.append(i if edges[i][0] == a else -i-1)
        rings.append(ring)
    lines.append(f'setAttr -s {len(edges)} ".ed[0:{len(edges)-1}]" ' +
                 ' '.join(f'{a} {b} 1' for a,b in edges) + ';')
    lines.append(f'setAttr -s {len(faces)} ".fc[0:{len(faces)-1}]" -type "polyFaces" ' +
                 ' '.join(f'f {len(r)} ' + ' '.join(map(str,r)) for r in rings) + ';')
    links.append(f'connectAttr "{shape}.iog" "{mat}SG.dsm" -na;')


def loft(name, parent, rows, mat, axis='y', count=24):
    """Rows specify axis position, two cross-section radii and two centre offsets."""
    vs = []
    for h,ra,rb,a,b in rows:
        for i in range(count):
            angle = i*math.tau/count
            u,v = a+ra*math.cos(angle), b+rb*math.sin(angle)
            vs.append((u,h,-v) if axis=='y' else (u,v,h))
    faces = [list(reversed(range(count)))]
    for j in range(len(rows)-1):
        for i in range(count):
            k = (i+1)%count
            faces.append([j*count+i,j*count+k,(j+1)*count+k,(j+1)*count+i])
    faces.append(list(range(len(vs)-count,len(vs))))
    mesh(name,parent,vs,faces,mat)


def oval(name,parent,center,radii,mat):
    x,y,z = center
    a,b,c = radii
    rows = []
    for i in range(13):
        angle = -math.pi/2 + i*math.pi/12
        w = max(.01,math.cos(angle))
        rows.append((y+b*math.sin(angle),a*w,c*w,x,-z))
    loft(name,parent,rows,mat)


def rings(name,parent,rows,mat):
    loft(name,parent,[(y,x,z,0,-front) for y,x,z,front in rows],mat)


def patch(name,parent,vertices,mat):
    mesh(name,parent,vertices,[list(range(len(vertices)))],mat)


def keys(node, attr, samples):
    if args.move not in plans and max(v for _,v in samples) - min(v for _,v in samples) < .00001:
        return
    typ = 'TA' if attr.startswith('r') else 'TL'
    name = node+'_'+attr
    lines.append(f'createNode animCurve{typ} -n "{name}";')
    # Linear in between samples, including the ball's change of direction at impact.
    lines.append('setAttr ".tan" 2;')
    lines.append(f'setAttr -s {len(samples)} ".ktv[0:{len(samples)-1}]" ' +
                 ' '.join(f'{f} {nums([v])}' for f,v in samples)+';')
    links.append(f'connectAttr "{name}.o" "{node}.{attr}";')


for mat, hexcolor in materials.items():
    srgb = [int(hexcolor[i:i+2],16)/255 for i in (0,2,4)]
    linear = [v/12.92 if v <= .04045 else ((v+.055)/1.055)**2.4 for v in srgb]
    lines += [f'createNode lambert -n "{mat}";', f'setAttr ".c" -type "float3" {nums(linear)};',
              f'createNode shadingEngine -n "{mat}SG";', 'setAttr ".ihi" 0;', 'setAttr ".ro" yes;']
    links += [f'connectAttr "{mat}.oc" "{mat}SG.ss";',
              f'connectAttr "{mat}SG.pa" ":renderPartition.st" -na;',
              f'connectAttr "{mat}.msg" ":defaultShaderList1.s" -na;']

root = transform('Footballer')
hips = transform('Pelvis',root,(0,87,0))
body = transform('Ribcage',hips)
rings('Waist',hips,[(-6,13,9,0),(0,15,10,0),(6,13,9,0)],'Shorts')
rings('Jersey',body,[(1,15.8,10,0),(4,16.3,10.5,0),(13,14.7,9,0),
                     (28,17.4,11,0),(40,20,11,0),(46,17.5,9,0),(48,7.3,6.8,0)],'Shirt')
rings('ShoulderPanel',body,[(41,19.65,11.05,0),(44,19,10.5,0),(46.5,17,9,0),(48.2,7.5,6.9,0)],'Yoke')
rings('Collar',body,[(46.6,8.5,7.5,0),(48.6,7.35,6.7,0)],'Leaf')
rings('Neck',body,[(46.8,5.6,5.6,0),(54,5.7,5.7,.5)],'Skin')
patch('ClubShield',body,[(6,39.6,10.45),(10,39.6,9.71),(9.7,36.3,9.86),(8,34.9,10.30),(6.2,36.4,10.6)],'Leaf')
patch('ShirtSeven',body,[(-5,31,10.83),(1.2,31,11.08),(1.2,29.8,11.05),
                         (-2.4,21.5,10.4),(-4.2,21.5,10.22),(-.55,29.5,11.03),(-5,29.5,10.78)],'White')

head = transform('Head',body,(0,52.4,1.3),(13,0,0))
rings('Face',head,[(0,3.8,4,2),(1,5,5.7,1.6),(4.5,7.4,7.3,1),
                   (10.3,8.8,8.4,.6),(16.7,8.3,8.4,0),(20.5,6,6.3,0),(22,2,2,0)],'Skin')
rings('HairFade',head,[(12.6,8.55,8.35,-.65),(15,8.9,8.85,-.2),
                       (19.8,8.45,8.3,0),(22,6.7,6.8,.4),(23,3,3,.4)],'Hair')
for i,(x,y,z,a,b,c) in enumerate([(-4.6,21,1.6,4.7,3.2,4.2),(0,22.2,2.4,5.3,3.9,4.6),
                                   (4.8,21.6,1.6,4.7,3.6,4.5),(-3.2,20.2,5.1,4.8,3.3,3.5),
                                   (3,20,5,4.9,2.9,3.4),(-6.3,17.8,2.5,2.7,2.5,3.5)]):
    oval(f'Curl{i}',head,(x,y,z),(a,b,c),'Hair')
oval('Nose',head,(0,8.9,8.65),(1.6,2.15,1.9),'Skin')
oval('Mouth',head,(0,5.25,8.23),(2.15,.22,.24),'Lip')
# Centre of each lace (forward, up), fitted to the sloping upper.
laces = [(3.5, 2.03), (9, 1.36), (13.6, .08)]
lace_height, lace_depth = .23, .42
for suffix,sign in [('R',-1),('L',1)]:
    oval('Ear'+suffix,head,(sign*8.15,9.3,.1),(1.55,2.6,1.8),'Skin')
    oval('Eye'+suffix,head,(sign*3.35,10.9,8.54),(.56,.64,.48),'Hair')
    oval('Brow'+suffix,head,(sign*3.5,12.25,8.48),(1.7,.32,.45),'Hair')

    upper = transform('UpperArm'+suffix,body,(sign*17.7,42.2,0),(0,0,sign*19))
    rings('UpperArmSkin'+suffix,upper,[(-24,3.4,3.5,0),(-19,4.3,4.7,0),(-9,5.1,5.1,0),(0,4.6,4.5,0)],'Skin')
    rings('Sleeve'+suffix,upper,[(-14.3,5.9,5.7,0),(-12,6.2,5.9,0),(-4,7.1,7,0),(1,6.4,6.4,0),(4,3.2,3.2,0)],'Shirt')
    rings('SleeveTrim'+suffix,upper,[(-14.3,6,5.8,0),(-12.9,6.1,5.9,0)],'Leaf')
    elbow = transform('Elbow'+suffix,upper,(0,-23,0),(-25,0,0))
    rings('Forearm'+suffix,elbow,[(-22,2.8,2.5,0),(-14,3.45,3.3,0),(-5,4,4.1,0),(0,3.55,3.55,0),(2,2,2,0)],'Skin')
    # Wrist pivot lets both palms cup the sides of the ball independently.
    wrist = transform('Wrist'+suffix,elbow,(0,-22,0))
    hand = transform('HandGeometry'+suffix,wrist,(0,22,0))
    oval('Palm'+suffix,hand,(0,-24.3,.45),(2.9,4.0,1.8),'Skin')
    for i in range(4):
        oval(f'Finger{suffix}{i}',hand,((i-1.5)*1.22,-27.1-.55*math.sin((i+1)*.7),.7),(.72,2.7,.82),'Skin')
    oval('Thumb'+suffix,hand,(-sign*2.35,-24.5,1.5),(1.15,2.65,1.15),'Skin')

    thigh = transform('Hip'+suffix,hips,(sign*10,0,0))
    rings('Thigh'+suffix,thigh,[(-41,5,5.2,.3),(-35,6,6.5,0),(-21,7.6,8.2,0),(-5,8,8.7,0),(0,5.4,6.3,0)],'Skin')
    rings('ShortLeg'+suffix,thigh,[(-24,8,8,0),(-22,8.4,8.55,0),(-6,9.1,9.4,0),(0,8.8,8.7,0),(3,7,7,0)],'Shorts')
    patch('KitPiping'+suffix,thigh,[(sign*6.6,-21,5),(sign*7.4,-21,4.4),(sign*8.3,-4,4.45),(sign*7.3,-4,5.6)],'Leaf')
    knee = transform('Knee'+suffix,thigh,(0,-41,0))
    oval('Kneecap'+suffix,knee,(0,-.35,0),(5.15,5,5.3),'Skin')
    rings('Shin'+suffix,knee,[(-9,5.2,5.1,-.55),(-5,5.15,5.1,-.3),(-1,4.85,4.85,0)],'Skin')
    rings('LongSock'+suffix,knee,[(-41,3.05,3.2,0),(-34,3.4,3.7,0),(-18,5.1,5.25,-.9),
                                    (-12,5.6,5.45,-.75),(-7,5.4,5.3,-.4)],'Sock')
    for i,h in enumerate([-10.2,-8]):
        rings('SockHoop'+suffix+str(i),knee,[(h,5.59,5.47,-.6),(h+.8,5.57,5.44,-.58)],'Shirt')
    foot = transform('Boot'+suffix,knee,(0,-41,0))
    # Sections across the boot, from heel to toe, with a raised tongue over the instep.
    loft('BootUpper'+suffix,foot,[(-6,3.3,2.5,0,-3.3),(-4.8,4.1,4.2,0,-2.5),
         (0,4.55,4.7,0,-2.4),(5,4.65,4.55,0,-2.55),(10,4.75,4.1,0,-2.9),
         (16,4.45,3.1,0,-3.9),(19,3.4,2.3,0,-4.5),(20,1.5,1.55,0,-4.6)],'Boot','z')
    loft('Outsole'+suffix,foot,[(-5.8,3,1,0,-6),(-3,4.25,1.3,0,-6.15),
         (8,4.8,1.3,0,-6.4),(16,4.4,1.15,0,-6.15),(19.8,1.7,.8,0,-5.7)],'Sole','z')
    for i,(z,y) in enumerate(laces):
        oval('Lace'+suffix+str(i),foot,(0,y,z),(2.5,lace_height,lace_depth),'White')
    for i,(x,z) in enumerate([(-2.2,-2.7),(2.2,-2.7),(-2.8,9),(2.8,9),(-2.2,16),(2.2,16)]):
        oval('Stud'+suffix+str(i),foot,(x,-7.2,z),(.88,.8,.9),'Sole')

radius=10.9
# Seat the ball on the forward face of the rounded middle lace. Its outward
# normal leaves room for the sock above the tongue.
strike_y, strike_z = STRIKE_ANKLE
normal_y = 1 / math.hypot(1, .31)
normal_z = .31 * normal_y
support = math.hypot(lace_height * normal_y, lace_depth * normal_z)
lace_z, lace_y = laces[1]
outer_radius = radius + .07  # stitched panels sit proud of the leather
local_y = lace_y + lace_height**2 * normal_y / support + outer_radius * normal_y
local_z = lace_z + lace_depth**2 * normal_z / support + outer_radius * normal_z
angle = math.radians(STRIKE_PITCH)
contact_y = strike_y + math.cos(angle) * local_y - math.sin(angle) * local_z
contact_z = strike_z + math.sin(angle) * local_y + math.cos(angle) * local_z
ball=transform('Football',loc=(-10*mirror,contact_y,contact_z))
oval('BallLeather',ball,(0,0,0),(radius,radius,radius),'White')


def unit(v):
    size=math.sqrt(sum(x*x for x in v))
    return tuple(x/size for x in v)


def dot(a,b):
    return sum(x*y for x,y in zip(a,b))


def cross(a,b):
    x,y,z=a; u,v,w=b
    return (y*w-z*v,z*u-x*w,x*v-y*u)


# The twelve pentagons follow a truncated icosahedron. Curve each patch to the ball.
phi=(1+math.sqrt(5))/2
centres=[unit(p) for a in [-1,1] for b in [-phi,phi] for p in [(0,a,b),(a,b,0),(b,0,a)]]
for i,n in enumerate(centres):
    near=[p for p in centres if .44<dot(n,p)<.46]
    u=unit(cross(n,near[0])); v=cross(n,u)
    near.sort(key=lambda p:math.atan2(dot(p,v),dot(p,u)))
    corners=[unit([2*a+b for a,b in zip(n,p)]) for p in near]
    rim=[]
    for a,b in zip(corners,corners[1:]+corners[:1]):
        rim.extend([a,unit([x+y for x,y in zip(a,b)])])
    vertices=[tuple(c*(radius+.07) for c in n)]
    for t in [.5,1]:
        for p in rim:
            direction=unit([(1-t)*a+t*b for a,b in zip(n,p)])
            vertices.append(tuple(c*(radius+.07) for c in direction))
    faces=[]
    for j in range(10):
        k=(j+1)%10
        faces.extend([[0,1+j,1+k],[1+j,11+j,11+k,1+k]])
    mesh(f'FootballPanel{i}',ball,vertices,faces,'Panel')


period = 20
sole_y = 8
tracks={}
def sample(obj,attr,f,value):
    tracks.setdefault((obj,attr),[]).append((f,value))


if args.move in plans:
    frame_count, events = animate(args.move, sample, contact_y, contact_z)
else:
    frame_count = 40
    events = [8, 32 if args.move == 'changeHeight' else 28]
    for f in range(1,42):
        elapsed = (f-8) % 40
        first_flight = 24 if args.move == 'changeHeight' else period
        if elapsed < first_flight:
            flight, progress = first_flight, elapsed
        else:
            flight, progress = 40 - first_flight, elapsed - first_flight
        t = progress / flight
        phase = period*t
        wave=math.cos(t*math.tau)
        hip_y=87-.95*wave
        sample(hips,'ty',f,hip_y)
        sample(body,'rx',f,5+1.4*wave)
        sample(head,'rx',f,14+2.7*wave)
        for suffix in ['R','L']:
            moving=suffix==kicking_side
            offset = phase if phase <= period/2 else phase-period
            if moving:
                ankle_y, ankle_z, foot_pitch = foot_swing(offset, STRIKE_ANKLE, rest=(12, 19))
            else:
                ankle_y, ankle_z, foot_pitch = sole_y, 0, 0
            # Both rigid 41 cm bones reach the requested ankle. Keep the standing
            # boot level and articulate the kicking ankle independently of the knee.
            down=hip_y-ankle_y
            half=math.degrees(math.acos(math.hypot(down,ankle_z)/82))
            thigh=-math.degrees(math.atan2(ankle_z,down))-half
            shin=2*half
            for node,value in [('Hip',thigh),('Knee',shin),('Boot',foot_pitch-thigh-shin)]:
                sample(node+suffix,'rx',f,value)
            sign=-1 if moving else 1
            sample('UpperArm'+suffix,'rx',f,-2+sign*7*wave)
            sample('UpperArm'+suffix,'rz',f,sign*(20+2*wave))
            sample('Elbow'+suffix,'rx',f,-25+sign*3*wave)
        ball_y=contact_y+4*(981/8)*(flight/30)**2*t*(1-t)
        sample(ball,'ty',f,ball_y)
        sample(ball,'rx',f,(f-1)*4.5)
for (node,attr),samples in tracks.items():
    keys(node,attr,samples)


def camera(name,loc,at,width,orthographic):
    dx,dy,dz=[a-b for a,b in zip(loc,at)]
    rot=(-math.degrees(math.atan2(dy,math.hypot(dx,dz))), math.degrees(math.atan2(dx,dz)),0)
    transform(name,None,loc,rot)
    lines.extend([f'createNode camera {"-s " if name == "persp" else ""}-n "{name}Shape" -p "{name}";',f'setAttr ".o" {int(orthographic)};',
                  f'setAttr ".ow" {width};','setAttr ".fl" 50;','setAttr ".ncp" 1;',
                  'setAttr ".fcp" 2000;',f'setAttr ".coi" {math.sqrt(dx*dx+dy*dy+dz*dz):.6f};'])


camera('persp',(276*mirror,117,224),(0,82,17),205,False)
# Frame the instep from across the ball so the sock stays distinct at impact.
azimuth_degrees = 68
if args.move == 'lowTouches':
    azimuth_degrees = 76
elif args.move == 'lacesSlow' or (args.move in plans and plans[args.move][1][0][1] == 'drop'):
    azimuth_degrees = 64
azimuth = math.radians(azimuth_degrees)
if args.move in ('aroundTheWorld', 'bounceAroundWorld', 'aroundWorldLift'):
    azimuth = math.radians(16)
front = (470*math.sin(azimuth)*mirror,115,17+470*math.cos(azimuth))
side_camera = (-470*mirror,110,-6)
target, width = (0,82,17), 186
if args.move in ('aroundTheWorld', 'bounceAroundWorld', 'aroundWorldLift'):
    side_camera = (-412,119,240)
if args.move in ('lacesSlow', 'aroundWorldLift'):
    offset, width = ((-8,-35,26), 106) if args.move == 'lacesSlow' else ((-6,-30,37), 80)
    front = tuple(v+d for v,d in zip(front,offset))
    side_camera = tuple(v+d for v,d in zip(side_camera,offset))
    target = tuple(v+d for v,d in zip(target,offset))
camera('FrontThreeQuarter',front,target,width,True)
camera('BootSide',side_camera,target,width,True)
lines += ['createNode script -n "sceneConfigurationScriptNode";',
          f'setAttr ".b" -type "string" "playbackOptions -min 1 -max {frame_count} -ast 1 -aet {frame_count+1};";',
          'setAttr ".st" 6;']
lines.extend(links)
args.output.write_text('\n'.join(lines)+'\n// End of scene\n')

timing = dict(frameCount=frame_count, events=events)
if args.move == 'aroundWorldLift':
    timing['contactSurface'] = 'LaceR1'
args.output.with_suffix('.events.json').write_text(json.dumps(timing))
