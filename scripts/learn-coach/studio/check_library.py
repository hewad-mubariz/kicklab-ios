"""Audit the exported ball against the footballer at quarter-frame intervals."""
import math
import sys
from pathlib import Path
import numpy as np
from mathutils import Vector
sys.path.insert(0,str(Path(__file__).parent))
from check_maya_touches import read_study, screen_distance
from studio_moves import plans

def check(path, move):
    nodes, parts = read_study(path)
    count, beats = plans[move]
    parts = {k:v for k,v in parts.items() if not k.startswith(('FootballPanel','BallLeather'))}
    camera_bases = []
    for camera in ('FrontThreeQuarter','BootSide'):
        rotation = nodes[camera].at(1).to_3x3()
        camera_bases.append((camera,np.array(rotation.transposed())[:2],rotation@Vector((0,0,1))))
    minimum = (1000,None,None)
    failures = []
    previous_boot = {}
    checking_circle = move in ('aroundTheWorld', 'bounceAroundWorld')
    orbit = []
    if checking_circle:
        lift, control = beats[1][0], beats[-1][0]
    for tick in range(count*4+1):
        f = 1+tick/4
        matrices = {}
        for name, node in nodes.items():
            local = node.at(f)
            matrices[name] = matrices[node.parent]@local if node.parent else local
        center = matrices['Football'].translation
        if f.is_integer():
            planted = min(abs(matrices['Boot'+side].translation.y-8) for side in ('R','L'))
            if planted > .03: failures.append((f,'both feet airborne',round(planted,3)))
        gaps = {name:part.tree.find_nearest(matrices[name].inverted()@center)[3]-10.97 for name,part in parts.items()}
        name = min(gaps,key=gaps.get)
        if gaps[name]<minimum[0]: minimum=(gaps[name],f,name)
        if gaps[name]<-.01: failures.append((round(f,2),name,round(gaps[name],3)))
        if move == 'bounceAroundWorld' and f != beats[0][0] and center.y <= 10.97:
            failures.append((f,'unexpected ground contact',center.y))
        if checking_circle and lift <= f <= control:
            # Follow the middle lace relative to the moving ball in the front
            # camera plane. One winding requires both sides and an overhead pass.
            lace = matrices['BootR'] @ Vector((0,1.36,9))
            delta = camera_bases[0][1] @ np.array(lace-center)
            orbit.append(math.atan2(delta[1],delta[0]))
            if lift < f < control and gaps[name] <= 0:
                failures.append((f,'unexpected contact in circle',name))
        if tick % 2 == 0:
            for n,p in parts.items():
                if not n.startswith(('LongSock','Shin','Kneecap')): continue
                for camera,basis,axis in camera_bases:
                    gap = screen_distance(p,matrices[n],np.array(center),basis,axis)-10.97
                    if gap >= -.03: continue
                    if checking_circle or move == 'aroundWorldLift':
                        # From the frontal teaching view a shin can project behind
                        # the ball. Test the actual nearest surface on the sightline.
                        inv = matrices[n].inverted()
                        ray = inv.to_3x3() @ (-axis)
                        hit = p.tree.ray_cast(inv @ (center+500*axis),ray,500-10.97)[0]
                        if hit is None: continue
                    failures.append((f,camera+' '+n,round(gap,3)))
        for frame,kind in beats:
            if frame!=f: continue
            if kind in ('R','L','thigh'):
                if kind in ('R','L'):
                    approach = matrices['Boot'+kind].translation - previous_boot[kind]
                    if approach.y <= abs(approach.z):
                        failures.append((f,'foot drives forward through contact',tuple(approach)))
                if (checking_circle and frame == lift) or move == 'aroundWorldLift':
                    matrix = matrices[name]
                    point = matrix @ parts[name].tree.find_nearest(matrix.inverted() @ center)[0]
                    radial = point-center
                    if not (3.7 < radial.x < 6.6 and radial.y < -8 and approach.x > .2):
                        failures.append((f,'miss lower edge or inward approach',tuple(radial),tuple(approach)))
                elif checking_circle and abs(matrices['BootR'].translation.x-center.x) > .3:
                    failures.append((f,'miss centred recovery',name))
                expected = 'ThighR' if kind=='thigh' else 'Lace'+kind+'1'
                if name!=expected or abs(gaps[expected])>.15: failures.append((f,'miss '+expected,gaps[expected]))
            elif kind == 'ground':
                if abs(center.y-10.97) > .02: failures.append((f,'miss ground',center.y))
            elif kind in ('drop','catch'):
                for side in ('R','L'):
                    hand = min(gaps[n] for n in gaps if n.startswith(('Palm'+side,'Finger'+side,'Thumb'+side)))
                    if abs(hand)>.75: failures.append((f,'miss hand '+side,hand))
        if f.is_integer():
            previous_boot = {side: matrices['Boot'+side].translation for side in ('R','L')}
    if checking_circle:
        # In free flight, gravity determines the height and spin runs freely
        # from the edge touch until the next boot contact.
        ball = nodes['Football']
        height = ball.at(lift).translation.y
        angles = []
        for f in range(lift,control+1):
            pose = ball.at(f)
            expected_y = height + 981/2*(f-lift)*(control-f)/30**2
            if abs(pose.translation.y-expected_y) > .02:
                failures.append((f,'unexpected flight height',pose.translation.y))
            angles.append(pose.to_euler().z)
        rotation = np.unwrap(angles)
        increments = np.diff(rotation)
        if not math.radians(50) < rotation[-1]-rotation[0] < math.pi or np.ptp(increments) > .001:
            failures.append(('unexpected spin during wrap',math.degrees(rotation[-1]-rotation[0])))
        angle = np.unwrap(orbit)
        # The edge launch already points inwards. Close the loop below the
        # ball between the centred recovery and that deliberately angled lift.
        sweep = angle[-1]-angle[0]
        turns = (sweep + orbit[0]-orbit[-1])/math.tau
        if abs(turns-1) > .02 or sweep < .9*math.tau or np.diff(angle).min() < -.025:
            failures.append(('incomplete inside circle',round(turns,3)))
    print(move,'minimum',minimum,'issues',len(failures),failures[:8],flush=True)
    return not failures

if __name__=='__main__':
    root=Path(sys.argv[sys.argv.index('--')+1])
    moves=sys.argv[sys.argv.index('--')+2:]
    assert all([check(root/move/'study.ma',move) for move in moves])
