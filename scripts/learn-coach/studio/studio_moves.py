"""Choreography for the original footballer. Distances are centimetres and events are one-based frames."""
import math

# Events identify the visible change of direction, in playback order.
# The detail replay uses the same boot strike, recorded from two closer cameras.
# Briefly hold the contact pose. The two cuts meet at nearly the same ball height.
detail_frames = [15]*3 + list(range(16, 21)) + [20]*5 + list(range(21, 26)) + [25]*3
edge_replay = list(range(14, 21)) + [20]*5 + list(range(21, 28)) + [27]*3
plans = {
    'aroundWorldLift': (len(edge_replay), [(edge_replay.index(20)+1, 'R')]),
    'lacesSlow': (len(detail_frames), [(detail_frames.index(20)+1, 'R')]),
    'touchCatch': (56, [(9, 'drop'), (20, 'R'), (33, 'catch')]),
    'otherFootCatch': (56, [(9, 'drop'), (20, 'L'), (33, 'catch')]),
    'twoTouchCatch': (74, [(9, 'drop'), (20, 'R'), (38, 'R'), (51, 'catch')]),
    'alternatingCatch': (74, [(9, 'drop'), (20, 'R'), (38, 'L'), (51, 'catch')]),
    'alternating': (36, [(6, 'R'), (24, 'L')]),
    'lowTouches': (40, [(4, 'R'), (14, 'L'), (24, 'R'), (34, 'L')]),
    'moving': (72, [(6, 'R'), (24, 'L'), (42, 'R'), (60, 'L')]),
    'bounceAroundWorld': (54, [(12, 'ground'), (26, 'R'), (30, 'circle'), (44, 'R')]),
    'aroundTheWorld': (48, [(6, 'R'), (20, 'R'), (24, 'circle'), (38, 'R')]),
    'thigh': (46, [(7, 'R'), (29, 'thigh')]),
}


def smooth(t):
    t = max(0, min(1, t))
    return t*t*(3-2*t)


def interpolate(keys, time):
    if time <= keys[0][0]:
        return keys[0][1]
    for (a, va), (b, vb) in zip(keys, keys[1:]):
        if time <= b:
            return va+(vb-va)*smooth((time-a)/(b-a))
    return keys[-1][1]


# Y is up. A negative boot pitch raises the toes. Both metre-high and low
# flights share the same contact surface and ankle pose.
STRIKE_ANKLE = (26, 51.2)
LOW_STRIKE_ANKLE = (16, 41.5)
STRIKE_PITCH = -2.0


def foot_swing(offset, strike, rest=(8, 0)):
    """Cubic ankle path through one strike. Tangents are per frame at 30 fps."""
    rest_y, rest_z = rest
    # Each knot is (frame, (lift, reach, pitch), velocity). The foot reaches
    # underneath the drop early and is still rising when the ball leaves.
    knots = (
        (-9, (0, 0, 0), (0, 0, 0)),
        (-6, (.08, .30, 5), (.056, .15, .55)),
        (-3, (.46, .83, 2), (.17, .12, -1.8)),
        (0, (1, 1, STRIKE_PITCH), (.115, .009, -.65)),
        (2.5, (1.14, .94, -4.5), (0, -.065, 0)),
        (6, (.53, .49, 1.8), (-.22, -.19, 1.0)),
        (9, (0, 0, 0), (0, 0, 0)),
    )
    if offset <= knots[0][0] or offset >= knots[-1][0]:
        return rest_y, rest_z, 0
    for (a, start, va), (b, end, vb) in zip(knots, knots[1:]):
        if offset <= b:
            span = b-a
            t = (offset-a)/span
            mix = t*t*(3-2*t)
            lift, reach, pitch = (lo + (hi-lo)*mix + span*t*(1-t)*((1-t)*v0-t*v1)
                                  for lo,hi,v0,v1 in zip(start,end,va,vb))
            return rest_y+(strike[0]-rest_y)*lift, rest_z+(strike[1]-rest_z)*reach, pitch


def around_the_world_leg(move, time, hip_x, hip_y, touch_y, sample_rotation):
    """Right-foot inside circle, with one ordinary juggling touch on either side."""
    from mathutils import Matrix, Vector
    count, beats = plans[move]
    start, finish = beats[1][0], beats[-1][0]
    elapsed = time-start
    x = -10
    twist = yaw = 0
    if 0 <= elapsed <= finish-start:
        # Boot centers in the vertical plane of the ball. Approach and exit
        # low, with a higher knee and shorter reach as the laces pass over it.
        offsets = (0, 4.5, 11, 17.5, 21, 22, 19.5, 12, 0,
                   -11.5, -20, -22, -20.5, -16, -10.5, -4.6, 0)
        heights = (26, 31, 40, 52, 64, 74, 85, 92, 96,
                   92, 81, 67, 51, 37, 26, 23.5, 26)
        phase = elapsed/(finish-start)
        bend = math.sin(math.pi*phase)**2
        # The original arc was posed over 16 frame intervals. Retiming the
        # whole arc preserves the boot's clearance above the higher flight.
        u = phase*(len(offsets)-1)
        k = min(int(u), len(offsets)-2)
        x += offsets[k] + (offsets[k+1]-offsets[k])*(u-k)
        y = heights[k] + (heights[k+1]-heights[k])*(u-k)
        y += (981/2)*(((finish-start)/30)**2-(16/30)**2)*phase*(1-phase)
        z = STRIKE_ANKLE[1] - 6*bend
        pitch = STRIKE_PITCH + 12*bend
        yaw = 10*math.sin(2*math.pi*phase)
        twist = math.radians(33)*bend
    else:
        contacts = [n+lap*count for lap in (-1,0,1) for n,event in beats if event=='R']
        nearest = min(contacts,key=lambda n:abs(n-time))
        y,z,pitch = foot_swing(time-nearest,STRIKE_ANKLE,rest=(12,19))
    # Roll the contact pose about the ball centre. Its contact point stays
    # tangent to the lower quadrant as the instep starts moving inwards.
    roll = math.radians(interpolate([(-6,0), (-3,10), (-1,22), (0,28),
                                     (1,28), (3,17), (6,0)], elapsed))
    x += (touch_y-STRIKE_ANKLE[0])*math.sin(roll)
    y += (touch_y-STRIKE_ANKLE[0])*(1-math.cos(roll))
    offset = Vector((x-(hip_x-10),y-hip_y,z))
    horizontal = math.hypot(offset.x,offset.z)
    half = math.acos(offset.length/82)
    hip = -math.atan2(horizontal,-offset.y)-half
    plane = Matrix.Rotation(math.atan2(offset.x,offset.z),3,'Y')
    upper = Matrix.Rotation(twist,3,offset.normalized()) @ plane @ Matrix.Rotation(hip,3,'X')
    knee = Matrix.Rotation(2*half,3,'X')
    boot = Matrix.Rotation(roll,3,'Z') @ Matrix.Rotation(math.radians(yaw),3,'Y') @ Matrix.Rotation(math.radians(pitch),3,'X')
    sample_rotation('HipR',upper)
    sample_rotation('KneeR',knee)
    sample_rotation('BootR',(upper@knee).transposed()@boot)


def animate(move, sample, strike_ball_y, strike_ball_z):
    from mathutils import Vector, Matrix
    if move in ('lacesSlow', 'aroundWorldLift'):
        frames, source_move = (detail_frames, 'touchCatch') if move == 'lacesSlow' else (edge_replay, 'aroundTheWorld')
        tracks = {}
        def collect(node, channel, frame, value):
            tracks.setdefault((node, channel), {})[frame] = value
        animate(source_move, collect, strike_ball_y, strike_ball_z)
        for (node, channel), values in tracks.items():
            for frame, source in enumerate(frames + frames[:1], 1):
                sample(node, channel, frame, values[source])
        count, beats = plans[move]
        return count, [time for time, _ in beats]
    count, beats = plans[move]
    catching = beats[0][1] == 'drop'
    steps = [(f,s) for f,s in beats if s in ('R','L','thigh')]
    sequence = steps if catching else [(f+n*count,s) for n in (-1,0,1) for f,s in steps]
    low = move == 'lowTouches'
    # Low touches use a shallower reach and a lower ankle, with a matching contact point.
    strike_y, strike_z = LOW_STRIKE_ANKLE if low else STRIKE_ANKLE
    touch_y, touch_z = strike_ball_y+strike_y-STRIKE_ANKLE[0], strike_ball_z+strike_z-STRIKE_ANKLE[1]
    hand_height, hand_depth = 103, 53
    prev_angles = {}
    def rotation(node, matrix, frame):
        e = matrix.to_euler('XYZ', prev_angles[node]) if node in prev_angles else matrix.to_euler('XYZ')
        prev_angles[node] = e.copy()
        for axis,v in zip('xyz', e):
            sample(node, 'r'+axis, frame, math.degrees(v))

    def foot_x(frame, side):
        if move != 'moving':
            return -10 if side == 'R' else 10
        # The standing foot keeps its world position. Each boot steps across while lifted.
        phase = (frame - (6 if side == 'R' else 24)) % count
        travel = interpolate([(0,0),(5,1),(31,1),(36,0),(41,-1),(67,-1),(72,0)], phase)
        return (-10 if side == 'R' else 10) + 10*travel

    def position(event):
        f, name = event
        if name in ('drop','catch'):
            side = steps[0 if name=='drop' else -1][1]
            return Vector((-10 if side=='R' else 10,hand_height,hand_depth))
        if name == 'ground':
            return Vector((-10, 10.97, touch_z))
        if name == 'thigh':
            # Downward thigh axis is horizontal here. Its anterior surface faces up.
            return Vector((-10, 87+6.704+10.97, 34))
        x = foot_x(f,name)
        return Vector((x,touch_y,touch_z))

    ball_events = beats if catching else sequence
    if move == 'bounceAroundWorld':
        ball_events = [(frame + lap*count, kind) for lap in (-1, 0, 1)
                       for frame, kind in beats if kind != 'circle']
    for f in range(1, count+2):
        time = min(f, count+1) if catching else 1+(f-1)%count
        if catching and time <= beats[0][0]:
            ball = position(beats[0])
        elif catching and time >= beats[-1][0]:
            settle = interpolate([(0,0),(4,-2),(14,0)],time-beats[-1][0])
            ball = position(beats[-1]).lerp(position(beats[0]),smooth((time-beats[-1][0]-5)/15))+Vector((0,settle,0))
        else:
            a,b = next((a,b) for a,b in zip(ball_events, ball_events[1:]) if a[0]<=time<=b[0])
            n = b[0]-a[0]
            t = (time-a[0])/n
            ball = position(a).lerp(position(b),t)
            ball.y += 0.5*981*(n/30)**2*t*(1-t)
        hip_y = 84 if low else 87
        hip_x = (foot_x(time,'R')+foot_x(time,'L'))/2
        trick = move in ('aroundTheWorld', 'bounceAroundWorld')
        airborne_circle = 0
        if trick:
            phase = (time-beats[1][0])/(beats[-1][0]-beats[1][0])
            airborne_circle = math.sin(math.pi*phase)**2 if 0 < phase < 1 else 0
            hip_x += 2+2.2*airborne_circle
            hip_y += 1.3*airborne_circle-2.0
        if low:
            hip_x += 2.5*math.cos((time-steps[0][0])*math.tau/20)
        sample('Pelvis','ty',f,hip_y)
        sample('Pelvis','tx',f,hip_x)
        lean = 22 if catching else 6
        sample('Ribcage','rx',f,lean)
        sample('Head','rx',f,interpolate([(28,24),(104,7)],ball.y))
        for axis,v in zip('xyz',ball):
            sample('Football','t'+axis,f,v)
        spin = (f-1)*360/count
        if catching:
            # Release with a little backspin; instep contact checks it for the catch.
            spin = interpolate([(beats[0][0],0),(steps[0][0],-18),(beats[-1][0],0)],time)
        if trick:
            # The off-centre lift imparts side spin. The next ordinary touch
            # checks it. Between touches the ball rotates at constant speed.
            elapsed = (time-beats[1][0]) % count
            flight = beats[-1][0]-beats[1][0]
            turn = elapsed/flight if elapsed <= flight else (count-elapsed)/(count-flight)
            sample('Football','rz',f,100*turn)
        else:
            sample('Football','rx',f,spin)

        for side,sign in [('R',-1),('L',1)]:
            if trick and side == 'R':
                around_the_world_leg(move, time, hip_x, hip_y, touch_y,
                                     lambda node, matrix: rotation(node,matrix,f))
            else:
                nearest = min((n for n,s in sequence if s==side),key=lambda n:abs(n-time),default=-1000)
                d = time-nearest
                # Ten frames separate low touches. Shorten each swing so the
                # supporting studs stay planted while the other boot is airborne.
                if low:
                    y, z, pitch = foot_swing(d*1.8, LOW_STRIKE_ANKLE, rest=(8, 14))
                else:
                    y, z, pitch = foot_swing(d, STRIKE_ANKLE)
                dx = foot_x(time,side)-sign*10-hip_x
                down = hip_y-y
                # Rotate the leg's sagittal plane toward its world-space ankle.
                roll = math.atan2(dx,down)
                down = math.hypot(down,dx)
                half = math.acos(min(1,math.hypot(down,z)/82))
                hip = -math.atan2(z,down)-half
                knee = 2*half
                if move=='thigh' and side=='R':
                    delta = min((time-n for n,s in sequence if s=='thigh'),key=abs)
                    lift = interpolate([(-10,0),(-3,.66),(0,1),(3,.88),(10,0)],delta)
                    hip += (-math.pi/2-hip)*lift
                    knee += (math.pi/2+.24-knee)*lift
                sample('Hip'+side,'rz',f, math.degrees(roll))
                sample('Hip'+side,'rx',f, math.degrees(hip))
                sample('Knee'+side,'rx',f, math.degrees(knee))
                if low or move == 'moving' or trick:
                    lower_leg = Matrix.Rotation(roll,3,'Z') @ Matrix.Rotation(hip+knee,3,'X')
                    boot = Matrix.Rotation(math.radians(pitch),3,'X')
                    rotation('Boot'+side, lower_leg.transposed() @ boot, f)
                else:
                    sample('Boot'+side,'rx',f,pitch-math.degrees(hip+knee))
            if not catching:
                wave = math.cos((time-steps[0][0])*math.tau/count)
                sample('UpperArm'+side,'rz',f,sign*(22+3*wave+27*airborne_circle))
                sample('UpperArm'+side,'rx',f,-2+sign*7*wave-sign*9*airborne_circle)
                sample('Elbow'+side,'rx',f,-25+sign*3*wave)
                continue
            # Solve each arm against its own wrist target. Fingers point forward, palms face in.
            open_amount = interpolate([(beats[0][0],0),(beats[0][0]+5,1),(beats[-1][0]-7,1),(beats[-1][0],0)],time)
            torso = Matrix.Rotation(math.radians(lean),3,'X')
            shoulder = Vector((hip_x,hip_y,0)) + torso @ Vector((sign*17.7,42.2,0))
            height = ball.y if time>=beats[-1][0] else hand_height
            grip_x = ball.x if time >= beats[-1][0] else interpolate([(steps[0][0],position(beats[0]).x),
                                                                     (steps[-1][0]+1,position(beats[-1]).x)],time)
            wrist = Vector((grip_x*(1-open_amount)+sign*(13.9+18*open_amount),
                            height-4*open_amount,hand_depth-3-23*open_amount))
            axis = (wrist-shoulder).normalized()
            dist = (wrist-shoulder).length
            assert dist < 45, (move, f, dist)
            pole = Vector((sign*.65,-1,-.4))
            pole = (pole-axis*axis.dot(pole)).normalized()
            along = (23**2-22**2+dist**2)/(2*dist)
            elbow = shoulder+axis*along+pole*math.sqrt(23**2-along**2)
            down_axis = Vector((0,-1,0))
            upper = down_axis.rotation_difference((elbow-shoulder).normalized()).to_matrix()
            fore = down_axis.rotation_difference((wrist-elbow).normalized()).to_matrix()
            hand = Matrix(((0,0,-sign),(sign,0,0),(0,-1,0)))
            rotation('UpperArm'+side,torso.transposed()@upper,f)
            rotation('Elbow'+side,upper.transposed()@fore,f)
            rotation('Wrist'+side,fore.transposed()@hand,f)
    return count, [f for f,_ in beats]
