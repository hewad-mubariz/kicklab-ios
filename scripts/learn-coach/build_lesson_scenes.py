"""Retarget exported lesson contacts onto the local trial coach for evaluation.

Blender --background --python this_file -- --root <trial-artifact-directory>
The vendor trial model and watermarks stay in local artifacts, outside the app bundle.
"""
import argparse, hashlib, json, math, sys
from pathlib import Path
import bpy
from mathutils import Vector, Quaternion, Matrix

args = argparse.ArgumentParser()
args.add_argument('--root', type=Path, required=True)
args.add_argument('--only', default='')
args.add_argument('--output', type=Path)
args.add_argument('--skip-review-renders', action='store_true')
options = args.parse_args(sys.argv[sys.argv.index('--') + 1:])
ROOT = options.root.resolve()
OUT = options.output.resolve() if options.output else ROOT / 'all-lessons'
SOURCE = ROOT / 'relaxed-coach/relaxed-low-touches.blend'
RADIUS = .11
PALM_SKIN_CLEARANCE = .031

def ease(x):
    x = max(0, min(1, x))
    return x * x * (3 - 2 * x)

for entry in json.loads((OUT / 'choreography/manifest.json').read_text()):
    if options.only and entry['motion'] not in options.only.split(','):
        continue
    data = json.loads((OUT / 'choreography' / (entry['motion'] + '.json')).read_text())
    print('PREPARING_LESSON', entry['motion'], flush=True)
    bpy.ops.wm.open_mainfile(filepath=str(SOURCE))
    scene = bpy.context.scene
    rig = next(o for o in scene.objects if o.type == 'ARMATURE')
    ball = bpy.data.objects['Tracked football — estimated depth']
    rig.animation_data_clear()
    ball.animation_data_clear()
    rig.location = (0, 0, 0)
    # Use the vendor's Eevee-compatible hair shader, preserving the hairstyle.
    for material in bpy.data.materials:
        if material.use_nodes:
            for node in material.node_tree.nodes:
                if node.type == 'GROUP' and node.inputs.get('Fast/Accurate'):
                    node.inputs['Fast/Accurate'].default_value = 0
    # The sports-kit mask was made for low touches. Keep the skin inside the
    # shorts visible when the advanced thigh lift exposes the open hem.
    for obj in scene.objects:
        if obj.type == 'MESH' and (group := obj.vertex_groups.get('Skin exposed by sports kit')):
            if scene.objects.get('Football sock.L') and scene.objects.get('Football sock.R'):
                # The fitted cuffs top out at 0.443 m in rest space. Retain an
                # overlap inside the cuff while hiding the calf through knee flexion.
                group.remove([v.index for v in obj.data.vertices if v.co.z < .425])
                group.add([v.index for v in obj.data.vertices if .425 <= v.co.z < 1.02], 1, 'REPLACE')
            else:
                group.add([v.index for v in obj.data.vertices if .105 < v.co.z < 1.02], 1, 'REPLACE')
    rest = {b.name: b.matrix_local.copy() for b in rig.data.bones}
    rest_q = {n: m.to_quaternion() for n, m in rest.items()}
    parents = {b.name: b.parent.name if b.parent else None for b in rig.data.bones}
    children = {n: [] for n in rest}
    for n, parent in parents.items():
        if parent: children[parent].append(n)
    relative = {n: rest[parents[n]].inverted() @ m if parents[n] else m.copy() for n,m in rest.items()}
    bases = {n: Matrix.Identity(4) for n in rest}
    poses = {}
    def refresh(name):
        parent = parents[name]
        poses[name] = (poses[parent] @ relative[name] if parent else relative[name]) @ bases[name]
        for child in children[name]: refresh(child)
    def refresh_all():
        for name, parent in parents.items():
            if parent is None: refresh(name)
    def assign(name, matrix):
        parent = parents[name]
        inherited = poses[parent] @ relative[name] if parent else relative[name]
        bases[name] = inherited.inverted() @ matrix
        refresh(name)
    refresh_all()
    for bone in rig.pose.bones:
        bone.matrix_basis = Matrix.Identity(4)
        bone.rotation_mode = 'QUATERNION'
    # Avoid evaluating skin and hair after each IK joint update while baking.
    visibility = [(o, o.hide_viewport) for o in scene.objects if o.type == 'MESH']
    for o, _ in visibility:
        o.hide_viewport = True
    bpy.context.view_layer.update()

    def point(name):
        return poses[name].translation.copy()

    def set_rotation(name, q):
        matrix = q.to_matrix().to_4x4()
        matrix.translation = point(name)
        assign(name, matrix)

    def aim(name, target):
        direction = poses[name].to_3x3() @ Vector((0,1,0))
        delta = direction.rotation_difference(target - point(name))
        set_rotation(name, delta @ poses[name].to_quaternion())

    def solve(upper, lower, end, target, pole):
        start = point(upper)
        a = (rig.data.bones[upper].tail_local - rig.data.bones[upper].head_local).length
        b = (rig.data.bones[lower].tail_local - rig.data.bones[lower].head_local).length
        vector = target - start
        distance = min(a + b - .001, max(abs(a-b) + .001, vector.length))
        direction = vector.normalized()
        along = (a*a - b*b + distance*distance) / (2*distance)
        bend = (pole - direction * pole.dot(direction)).normalized()
        joint = start + direction * along + bend * math.sqrt(max(0, a*a - along*along))
        aim(upper, joint)
        aim(lower, start + direction*distance)
        return (point(end) - target).length

    hand_axes = {}
    shoe_points = {}
    for suffix, sign in (('.L', 1), ('.R', -1)):
        hand = rig.data.bones['hand' + suffix]
        wrist = hand.head_local
        index = rig.data.bones['f_index.01' + suffix].head_local
        pinky = rig.data.bones['f_pinky.01' + suffix].head_local
        middle = rig.data.bones['f_middle.01' + suffix].head_local
        normal = (index-wrist).cross(pinky-wrist).normalized()
        if normal.dot(Vector((-sign, 0, 0))) < 0:
            normal = -normal
        local = hand.matrix_local.to_3x3().inverted()
        finger = (local @ (middle-wrist)).normalized()
        normal = (local @ normal).normalized()
        finger = (finger - normal*finger.dot(normal)).normalized()
        basis = Matrix((finger.cross(normal), finger, normal)).transposed()
        palm = local @ ((index+pinky+middle)/3 - wrist)
        hand_axes[suffix] = (basis, palm, hand.matrix_local.to_3x3() @ normal)
        ankle = rig.data.bones['foot' + suffix].head_local
        toe = rig.data.bones['toe' + suffix].tail_local
        forward = Vector((toe.x-ankle.x, toe.y-ankle.y, 0)).normalized()
        surface = Vector((ankle.x, ankle.y, .082)) + forward*.105
        shoe_points[suffix] = (rest['foot' + suffix].inverted() @ surface, -math.atan2(forward.x, -forward.y))

    def hand_rotation(suffix, toward, finger):
        toward.normalize()
        finger = (finger - toward*finger.dot(toward)).normalized()
        basis = Matrix((finger.cross(toward), finger, toward)).transposed()
        return (basis @ hand_axes[suffix][0].transposed()).to_quaternion()

    forefoot_drill = entry['motion'] in ('closeControl', 'otherFoot')

    def body(pose):
        for name in bases: bases[name] = Matrix.Identity(4)
        refresh_all()
        pelvis = Vector(pose['pelvis'])
        if entry['motion'] == 'closeControl': pelvis.x *= .8
        if entry['motion'] == 'bounceCatch':
            # The higher receive point needs a small knee bend, rather than the
            # source rig's deep squat for its low catch.
            standing = data['frames'][0]['pelvis'][2]
            pelvis.z = standing + .35*(pelvis.z-standing)
        pelvis.z -= .038
        pelvis.y = 0
        matrix = (Quaternion((0, 1, 0), -pose['roll']) @ rest_q['spine']).to_matrix().to_4x4()
        matrix.translation = pelvis
        assign('spine', matrix)
        lean = pose['lean']
        if entry['motion'] == 'bounceCatch':
            lean = .055 + .5*(lean-.055)
        torso = Quaternion((0, 0, 1), pose['twist']) @ Quaternion((1, 0, 0), lean)
        set_rotation('spine.001', torso @ rest_q['spine.001'])
        for suffix, sign, key in (('.L', 1, 'positive'), ('.R', -1, 'negative')):
            foot = Vector(pose[key]['foot'])
            if entry['motion'] == 'closeControl': foot.x *= .8
            foot.z -= .0187
            knee_out = .08
            if forefoot_drill:
                # The ankle reaches the ball near the top of its swing, then
                # retracts while the ball rises. Wrap through the loop seam.
                count = data['frameCount']
                i = round(pose['sourceTime'] * count / data['sourceDuration'])
                lead = round(.1 * count / data['sourceDuration'])
                swing = data['frames'][(i + lead) % count][key]['foot']
                foot.y = 1.5 * swing[1]
                foot.z = .0863 + .55 * (swing[2] - .105)
                knee_out += .36 * min(1., max(0., -swing[1] / .16))
            solve('thigh'+suffix, 'shin'+suffix, 'foot'+suffix, foot, Vector((sign*knee_out, -1, 0)))
            pitch = pose[key]['pitch']
            delta = Quaternion((1, 0, 0), pitch) @ Quaternion((0, 0, 1), shoe_points[suffix][1])
            set_rotation('foot'+suffix, delta @ rest_q['foot'+suffix])
        set_rotation('neck', torso @ Quaternion((0, 0, 1), -pose['headYaw']) @ Quaternion((1, 0, 0), min(.60,.25+pose['headPitch']*.85)) @ rest_q['neck'])
        return pelvis

    contacts = data['contacts']
    # sourceTime and the encoded 30 fps clock differ. Align the instantaneous
    # floor impact to an actual sample, tapering the shift over three frames.
    floor_time = next((c['time'] for c in contacts if c['kind'] == 'floor'), None)
    if floor_time is not None:
        floor_sample = min((f['sourceTime'] for f in data['frames']), key=lambda t: abs(t-floor_time))
        floor_window = 3 * data['sourceDuration'] / data['frameCount']
    corrected = []
    for contact in contacts:
        body(contact['pose'])
        suffix = '.L' if contact['side'] > 0 else '.R'
        if contact['kind'] == 'floor':
            p = Vector(contact['point']); p.z = RADIUS
        elif contact['kind'] == 'thigh':
            hip, knee = point('thigh'+suffix), point('shin'+suffix)
            direction = (knee-hip).normalized()
            normal = (Vector((0,0,1)) - direction*direction.z).normalized()
            p = hip*.35 + knee*.65 + normal*.185
        elif forefoot_drill:
            # Put the sphere on the fitted boot upper at the forefoot. The
            # top of the upper slopes, so include the curvature of the ball.
            foot_name = 'foot'+suffix
            boot = scene.objects['Football boot upper'+suffix]
            transform = poses[foot_name] @ rest[foot_name].inverted() @ boot.matrix_world
            p = point(foot_name) + Vector((0, -.165, 0))
            heights = []
            for vertex in boot.data.vertices:
                v = transform @ vertex.co
                horizontal_sq = (v.x-p.x)**2 + (v.y-p.y)**2
                if horizontal_sq <= RADIUS**2:
                    heights.append(v.z + math.sqrt(RADIUS**2 - horizontal_sq))
            p.z = max(heights)
        else:
            p = poses['foot'+suffix] @ shoe_points[suffix][0]
            normal = Quaternion((1,0,0), contact['pose']['positive' if suffix == '.L' else 'negative']['pitch']) @ Vector((0,0,1))
            p += normal*RADIUS
        corrected.append(p - Vector(contact['point']))

    def correction(pose):
        t = pose['sourceTime']
        if data['catchTime'] is not None:
            if t <= contacts[0]['time']:
                return corrected[0]
            if t >= contacts[-1]['time']:
                reset = ease((t - data['catchTime'] - .12) / .55)
                return corrected[-1].lerp(corrected[0], reset)
        i = max((i for i,c in enumerate(contacts) if c['time'] <= t), default=0)
        j = (i+1) % len(contacts)
        end = contacts[j]['time'] if j else data['sourceDuration']
        u = max(0, min(1, (t-contacts[i]['time']) / max(.001, end-contacts[i]['time'])))
        return corrected[i].lerp(corrected[j], u)

    catches = data['catchTime'] is not None
    if catches:
        # The shorter arms of this character need a little more space in front
        # of the shirt. Keep the foot contacts, and rebuild the free ball flights
        # to a comfortable hold/catch instead of pulling the hands into the torso.
        contact_points = [Vector(c['point']) + d for c, d in zip(contacts, corrected)]
        start_ball = Vector(data['frames'][0]['ball']) + corrected[0] + Vector((0, -.06, .08))
        before_catch = next(p for p in data['frames'] if contacts[-1]['time'] < p['sourceTime'] < data['catchTime'])
        catch_ball = Vector(before_catch['catchTarget']) + corrected[-1] + Vector((0, -.06, .08))
        # A ground bounce used a much lower catch in the source rig. Bring the
        # receive point into this character's comfortable two-handed reach.
        start_ball.y = max(start_ball.y, -.31)
        catch_ball.y = max(catch_ball.y, -.31)
        catch_ball.z = max(catch_ball.z, 1.13)
        # Hold and receive the ball in front of the chest, as in the real capture.
        # Over the kicking foot, the far arm had to reach across the belly.
        start_ball.x *= .3
        catch_ball.x *= .3
        release = contacts[0]['time'] - math.sqrt(2 * (start_ball.z - contact_points[0].z) / 9.81)
        catch_time = data['catchTime']

    def balance(t, sign):
        # The arm opposite the touching leg rises a little, as a player balances.
        lift = 0.0
        for c in contacts:
            if c['kind'] == 'floor' or (1 if c['side'] > 0 else -1) == sign:
                continue
            dt = abs(t - c['time'])
            dt = min(dt, abs(data['sourceDuration'] - dt))
            lift = max(lift, math.exp(-(dt / .2) ** 2))
        return Vector((sign * .035, -.02, .065)) * lift

    def flight(a, b, t, duration):
        u = max(0, min(1, t / duration))
        return a.lerp(b, u) + Vector((0, 0, .5 * 9.81 * duration * duration * u * (1-u)))

    def catch_performance(t):
        if t < release:
            return start_ball.copy(), start_ball.copy(), True
        if t < contacts[0]['time']:
            p = flight(start_ball, contact_points[0], t-release, contacts[0]['time']-release)
            return p, start_ball.copy(), False
        if t < catch_time:
            i = max(i for i, c in enumerate(contacts) if c['time'] <= t)
            target = contact_points[i+1] if i+1 < len(contacts) else catch_ball
            end = contacts[i+1]['time'] if i+1 < len(contacts) else catch_time
            # Move the preparation target continuously when the final catch is
            # over the other foot. Switching it at contact caused a hand jump.
            prepare = start_ball.lerp(catch_ball, ease((t-contacts[0]['time'])/.32))
            return flight(contact_points[i], target, t-contacts[i]['time'], end-contacts[i]['time']), prepare, False
        elapsed = t-catch_time
        duration = catch_time-contacts[-1]['time']
        velocity = (catch_ball.z-contact_points[-1].z)/duration - .5*9.81*duration
        absorb = .16
        give = min(.095, max(.055, -velocity*absorb/2.6))
        if elapsed < absorb:
            u = elapsed/absorb
            p = catch_ball.copy()
            p.z += (-2*u*u*u+3*u*u)*(-give) + (u*u*u-2*u*u+u)*velocity*absorb
        else:
            p = (catch_ball-Vector((0,0,give))).lerp(start_ball, ease((elapsed-absorb)/.55))
        return p, p.copy(), True

    samples = []
    for frame, pose in enumerate(data['frames'], 1):
        pelvis = body(pose)
        offset = correction(pose)
        ball.location = Vector(pose['ball']) + offset
        ball.rotation_euler = (pose['spin'], 0, 0)
        reach = pose['readiness']
        target_offset = offset if pose['held'] or pose['sourceTime'] < contacts[0]['time'] else corrected[-1]
        centre = Vector(pose['catchTarget']) + target_offset
        held = pose['held']
        if catches:
            ball.location, centre, held = catch_performance(pose['sourceTime'])
            if floor_time is not None:
                t = pose['sourceTime']
                distance = abs(t - floor_sample)
                if distance < floor_window:
                    aligned = t + (floor_time - floor_sample) * (1 - ease(distance / floor_window))
                    ball.location = catch_performance(aligned)[0]
        errors = []
        palms = []
        finger_distances = []
        wrist_bends = []
        for suffix, sign in (('.L', 1), ('.R', -1)):
            if catches:
                t = pose['sourceTime']
                if t < contacts[0]['time']:
                    reach = 1 - .88*ease((t-release+.02)/.32)
                    grip = 1 - ease((t-release+.09)/.15)
                elif t < catch_time:
                    anticipation = min(.60 if sign > 0 else .575, catch_time-contacts[0]['time'])
                    reach = .12 + .88*ease((t-catch_time+anticipation)/(anticipation-.025))
                    grip = ease((t-catch_time+.06)/.20)
                else:
                    reach = 1
                    grip = ease((t-catch_time+.06)/.20)
                neutral_q = hand_rotation(suffix, Vector((-sign*.95,.05,.30)), Vector((0,-.6,-.6)))
                grasp_normal = Vector((-sign*.85,.35,.40)).normalized()
                # Follow the forearm into the hold instead of cocking the
                # fingers upward while the elbow sits above the wrist.
                finger_lift = max(-.38, min(.18, -.15+(centre.z-1.20)*1.6))
                grasp_q = hand_rotation(suffix, grasp_normal.copy(), Vector((-sign*.22,-.85,finger_lift)))
                # Relaxed, wide arms while the ball is in the air; elbows out, never across the belly.
                ready = pelvis + Vector((sign*.34, -.20, .18)) + balance(t, sign)*(1-reach)
                # Weight transfer must not pull the loose hand into the ball's
                # flight corridor. Leave room for the fingertips as well as the wrist.
                ready.x = pelvis.x*.5 + sign*.36 + balance(t, sign).x*(1-reach)
                pole = Vector((sign*.85,.15,-1)).lerp(Vector((sign*.40,-.50,-1)),reach)
            else:
                grip = pose['grip']
                neutral_q = hand_rotation(suffix, Vector((-sign,0,0)), Vector((sign*.05,-.1,-1)))
                grasp_normal = Vector((-sign*.90,0,.44)).normalized()
                grasp_q = hand_rotation(suffix, grasp_normal.copy(), Vector((0,-1,.08)))
                ready = pelvis + Vector((sign*.30, -.18, .10)) + balance(pose['sourceTime'], sign)*.8
                pole = Vector((sign*.5,.6,-.2)).lerp(Vector((sign*.5,-.1,-1)), reach)
            q = neutral_q.slerp(grasp_q, reach)
            # The palm marker is inside the hand mesh. Allow for its skin
            # thickness so a bone-space contact cannot bury skin in the ball.
            palm = centre - grasp_normal * (RADIUS+(PALM_SKIN_CLEARANCE if catches else .008))
            grasp = palm - grasp_q @ hand_axes[suffix][1]
            wrist = ready.lerp(grasp, reach)
            errors.append(solve('upper_arm'+suffix, 'forearm'+suffix, 'hand'+suffix, wrist, pole))
            if catches:
                # Let the forearm share the hand's axial orientation. Otherwise
                # the whole twist is concentrated at the wrist skinning joint.
                direction = (point('hand'+suffix)-point('forearm'+suffix)).normalized()
                finger_direction = q @ Vector((0,1,0))
                # Away from the ball, let the hand hang in line with its own
                # forearm. A fixed world-space palm pose kinks the wrist as the
                # player's weight shifts between feet.
                aligned = finger_direction.rotation_difference(direction) @ q
                q = q.slerp(aligned, 1-reach)
                finger_direction = q @ Vector((0,1,0))
                set_rotation('forearm'+suffix, finger_direction.rotation_difference(direction) @ q)
                wrist_bends.append(math.degrees(direction.angle(finger_direction)))
            set_rotation('hand'+suffix, q)
            palms.append(point('hand'+suffix) + q @ hand_axes[suffix][1])
            for finger, neutral in [('f_index',7),('f_middle',11),('f_ring',14),('f_pinky',18)]:
                for joint, factor in ((1,1), (2,1.1), (3,.55)):
                    name=f'{finger}.0{joint}{suffix}'
                    normal=rest_q[name].inverted() @ hand_axes[suffix][2]
                    axis=Vector((0,1,0)).cross(normal).normalized()
                    if catches:
                        # A loose hand has a small, uneven finger curl. Open it
                        # for the approaching ball, then settle around its side.
                        open_curl = [-5,0,0][joint-1]
                        relaxed_curl = [neutral,neutral*.85,neutral*.45][joint-1]
                        curl = (relaxed_curl*(1-reach)+open_curl*reach)*(1-grip) + [-3,5,3][joint-1]*grip
                        across = (rest['f_index.01'+suffix].translation-rest['f_pinky.01'+suffix].translation).normalized()
                        spread_axis = (rest_q[name] @ Vector((0,1,0))).cross(across).normalized()
                        spread_axis = rest_q[name].inverted() @ spread_axis
                        spread = {'f_index':5,'f_middle':1,'f_ring':-2,'f_pinky':-6}[finger] * (1-.4*grip) if joint == 1 else 0
                        bases[name]=(Quaternion(spread_axis,math.radians(spread)) @ Quaternion(axis,math.radians(curl))).to_matrix().to_4x4()
                    else:
                        curl=neutral*factor*(1-reach) + [18,30,19][joint-1]*reach*grip
                        bases[name]=Quaternion(axis, math.radians(curl)).to_matrix().to_4x4()
            if catches:
                for joint, curl in [(1,-18),(2,-4),(3,0)]:
                    name=f'thumb.0{joint}{suffix}'
                    normal=rest_q[name].inverted() @ hand_axes[suffix][2]
                    axis=Vector((0,1,0)).cross(normal).normalized()
                    open_curl = {1:-26,2:-8,3:0}[joint]
                    bases[name]=Quaternion(axis,math.radians(open_curl*(1-grip)+curl*grip)).to_matrix().to_4x4()
                refresh('hand'+suffix)
                for finger in ['f_index','f_middle','f_ring','f_pinky','thumb']:
                    for joint in [1,2,3]:
                        name=f'{finger}.0{joint}{suffix}'
                        length=(rig.data.bones[name].tail_local-rig.data.bones[name].head_local).length
                        for p in [point(name),poses[name]@Vector((0,length,0))]:
                            finger_distances.append((p-ball.location).length)
        for bone in rig.pose.bones:
            bone.matrix_basis = bases[bone.name]
            bone.keyframe_insert(data_path='rotation_quaternion', frame=frame, group=bone.name)
            if bone.name == 'spine':
                bone.keyframe_insert(data_path='location', frame=frame, group=bone.name)
        for path in ('location','rotation_euler'):
            ball.keyframe_insert(data_path=path, frame=frame)
        # Renderer reuse must follow the actual retargeted pose, including the
        # new hand preparation and catch absorption, rather than source holds.
        pose_values = [round(v,6) for name in sorted(bases) for row in bases[name] for v in row]
        pose_values += [round(v,6) for v in (*ball.location, *ball.rotation_euler)]
        pose_key = hashlib.sha256(json.dumps(pose_values).encode()).hexdigest()
        samples.append({'frame':frame,'ball':list(ball.location),'hand_error':max(errors),
                        'pose_key':pose_key,
                        'palm_distances':[(p-ball.location).length for p in palms], 'held':int(held),
                        'finger_distance':min(finger_distances) if finger_distances else None,'wrist_bends':wrist_bends,
                        'joints':{n:list(point(n)) for n in ['hand.L','hand.R','forearm.L','forearm.R','foot.L','foot.R','neck']}})

    if floor_time is not None and catches:
        lowest_ball = min(s['ball'][2] for s in samples[:data['frameCount']])
        assert abs(lowest_ball - RADIUS) < .0001, (entry['motion'], 'missed floor contact', lowest_ball)
    max_error = max(s['hand_error'] for s in samples)
    assert max_error < .008, (entry['motion'], 'unreachable wrist', max_error, max(samples, key=lambda s:s['hand_error']))
    seam = max((Vector(samples[0]['joints'][n])-Vector(samples[-1]['joints'][n])).length for n in samples[0]['joints'])
    assert seam < .002, (entry['motion'], 'loop seam', seam)
    assert (Vector(samples[0]['ball'])-Vector(samples[-1]['ball'])).length < .002
    held_distances = [d for s in samples if s['held'] == 1 for d in s['palm_distances']]
    if held_distances:
        assert max(abs(d-(RADIUS+PALM_SKIN_CLEARANCE)) for d in held_distances) < .008
    max_wrist_step = max((Vector(a['joints'][n])-Vector(b['joints'][n])).length
                         for a,b in zip(samples,samples[1:]) for n in ['hand.L','hand.R'])
    if catches:
        assert max_wrist_step < .07, (entry['motion'], 'abrupt hand transition', max_wrist_step)
        min_finger_distance = min(s['finger_distance'] for s in samples if s['held'])
        assert min_finger_distance > RADIUS+.003, (entry['motion'], 'finger skeleton inside ball', min_finger_distance)
    # Check the baked Blender skeleton against the fast forward-kinematic solve.
    # This catches hierarchy/inheritance differences before any video is rendered.
    for index in [0, len(samples)//2, len(samples)-1]:
        scene.frame_set(index+1)
        bpy.context.view_layer.update()
        error=max(((rig.matrix_world@rig.pose.bones[n].head)-Vector(p)).length for n,p in samples[index]['joints'].items())
        assert error < .0002, (entry['motion'], 'baked pose mismatch', error)
    for o, hidden in visibility:
        o.hide_viewport = hidden
    if forefoot_drill:
        # Check the posed render surfaces at every exported frame. The ball can
        # hit the boot, but the leg and its clothing must always clear it.
        for frame in range(1, data['frameCount'] + 1):
            scene.frame_set(frame)
            depsgraph = bpy.context.evaluated_depsgraph_get()
            centre = ball.evaluated_get(depsgraph).matrix_world.translation
            for name in ('HG_Body', 'Custom football shorts', 'Football sock.L', 'Football sock.R'):
                mesh = scene.objects[name].evaluated_get(depsgraph)
                world = mesh.matrix_world
                hit, nearest, _, _ = mesh.closest_point_on_mesh(world.inverted() @ centre)
                assert hit and (world @ nearest - centre).length >= RADIUS, (entry['motion'], frame, name)
    scene.frame_start=1; scene.frame_end=data['frameCount']; scene.render.fps=data['fps']
    scene.render.resolution_x=600; scene.render.resolution_y=800; scene.render.resolution_percentage=100
    scene.render.engine='BLENDER_EEVEE_NEXT'; scene.eevee.taa_render_samples=24
    scene.camera.location=(0,-6,1.55)
    target=Vector((.035,-.08,.90))
    scene.camera.rotation_euler=(target-scene.camera.location).to_track_quat('-Z','Y').to_euler()
    scene.camera.data.ortho_scale=2.02
    scene.frame_set(1)
    directory=OUT/entry['motion']; directory.mkdir(exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(directory/'lesson.blend'))
    review={'motion':entry['motion'],'max_hand_error':max_error,'max_wrist_step':max_wrist_step,'seam':seam,'contacts':[{k:v for k,v in c.items() if k!='pose'} for c in contacts],
            'actual_contacts':[list(Vector(c['point'])+d) for c,d in zip(contacts,corrected)], 'samples':samples}
    (directory/'motion-review.json').write_text(json.dumps(review,indent=2))
    # Review the start, first touch/bounce, and catch (or second contact).
    times=[0,contacts[0]['time'],data['catchTime'] if data['catchTime'] is not None else contacts[-1]['time']]
    for i,t in enumerate([] if options.skip_review_renders else times):
        frame=1+round(t/data['sourceDuration']*data['frameCount'])
        scene.frame_set(frame); scene.render.filepath=str(directory/f'review-{i}.png')
        bpy.ops.render.render(write_still=True)
    print('LESSON_SCENE_READY',entry['motion'],json.dumps({'hand_error':max_error,'loop_seam':seam}),flush=True)
