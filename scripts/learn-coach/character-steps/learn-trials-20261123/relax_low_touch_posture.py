"""Correct the evaluated coach's torso and arm posture, preserving all footwork."""
from pathlib import Path
import bpy, math, json
from mathutils import Vector, Quaternion, Matrix

ROOT = Path(__file__).resolve().parent
OUT = ROOT / 'relaxed-coach'
OUT.mkdir(exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=str(ROOT / 'app-demo/low-touch-loop.blend'))
scene = bpy.context.scene
rig = next(o for o in scene.objects if o.type == 'ARMATURE')
ball = bpy.data.objects['Tracked football — estimated depth']
names = ['spine.001', 'spine.002', 'spine.003', 'neck'] + [stem + side for side in ('.L', '.R') for stem in ('shoulder', 'upper_arm', 'forearm', 'hand')]
original = []
for frame in range(1, 50):
    scene.frame_set(frame)
    original.append({
        'q': {n: rig.pose.bones[n].rotation_quaternion.copy() for n in names},
        'torso_world': (rig.matrix_world @ rig.pose.bones['spine.001'].matrix).to_quaternion(),
        'feet': {n: (rig.matrix_world @ rig.pose.bones[n].head).copy() for n in ('foot.L', 'foot.R', 'toe.L', 'toe.R')},
        'ball': ball.location.copy(),
        'hands': {n: (rig.matrix_world @ rig.pose.bones[n].head).copy() for n in ('hand.L', 'hand.R')},
        'neck': (rig.matrix_world @ rig.pose.bones['neck'].head).copy(),
        'hip': (rig.matrix_world @ rig.pose.bones['spine'].head).copy(),
    })

# Filter across the actual loop boundary, not a clamped start/end. Keep the
# captured balancing motion, while avoiding a sharp reversal at every repeat.
weights = [1, 2, 3, 4, 3, 2, 1]
def smooth_quaternion(values, frame):
    q = values[(frame - 3) % 48].copy()
    total = weights[0]
    for offset, weight in zip(range(-2, 4), weights[1:]):
        q = q.slerp(values[(frame + offset) % 48], weight / (total + weight))
        total += weight
    return q

smooth_torso = [smooth_quaternion([s['torso_world'] for s in original[:48]], i) for i in range(48)]
smooth_local = {n: [smooth_quaternion([s['q'][n] for s in original[:48]], i) for i in range(48)] for n in names}
smooth_hip = [sum((original[(i + offset) % 48]['hip'] * weight for offset, weight in zip(range(-3, 4), weights)), Vector()) / sum(weights) for i in range(48)]

def point(name):
    return rig.matrix_world @ rig.pose.bones[name].head

def aim(name, target):
    bone = rig.pose.bones[name]
    head = bone.head.copy()
    desired = rig.matrix_world.inverted() @ target - head
    delta = (bone.tail - head).rotation_difference(desired)
    matrix = (delta @ bone.matrix.to_quaternion()).to_matrix().to_4x4()
    matrix.translation = head
    bone.matrix = matrix
    bpy.context.view_layer.update()

report = []
for frame, raw in enumerate(original, 1):
    scene.frame_set(frame)
    # Restore source values before modifying a hierarchy with baked keyframes.
    for name in names:
        bone = rig.pose.bones[name]
        bone.rotation_mode = 'QUATERNION'
        bone.rotation_quaternion = smooth_local[name][(frame - 1) % 48]
    bpy.context.view_layer.update()
    torso = rig.pose.bones['spine.001']
    desired = Quaternion((1, 0, 0), math.radians(-19)) @ smooth_torso[(frame - 1) % 48]
    matrix = (rig.matrix_world.to_quaternion().inverted() @ desired).to_matrix().to_4x4()
    matrix.translation = torso.head
    torso.matrix = matrix
    bpy.context.view_layer.update()
    phase = 4 * math.pi * (frame - 1) / 48
    hip = point('spine')
    for suffix, sign in (('.L', 1), ('.R', -1)):
        shoulder = rig.pose.bones['shoulder' + suffix]
        shoulder.rotation_quaternion = Quaternion().slerp(smooth_local[shoulder.name][(frame - 1) % 48], .22)
        bpy.context.view_layer.update()
        start = point('upper_arm' + suffix)
        arm = rig.pose.bones['upper_arm' + suffix]
        forearm = rig.pose.bones['forearm' + suffix]
        length_a = (rig.matrix_world.to_3x3() @ (arm.tail - arm.head)).length
        length_b = (rig.matrix_world.to_3x3() @ (forearm.tail - forearm.head)).length
        side_phase = phase + (0 if sign == 1 else math.pi) + .35
        wrist = smooth_hip[(frame - 1) % 48] + Vector((sign * (.285 + .008 * math.sin(side_phase)),
                              -.145 + .012 * math.cos(side_phase),
                              .115 + .012 * math.sin(side_phase - .4)))
        direction = (wrist - start).normalized()
        distance = min((wrist - start).length, length_a + length_b - .015)
        wrist = start + direction * distance
        along = (length_a ** 2 - length_b ** 2 + distance ** 2) / (2 * distance)
        bend = math.sqrt(max(0, length_a ** 2 - along ** 2))
        pole = Vector((sign * .38, .9, -.05))
        pole = (pole - direction * pole.dot(direction)).normalized()
        elbow = start + direction * along + pole * bend
        aim('upper_arm' + suffix, elbow)
        aim('forearm' + suffix, wrist)
        # Retain the relaxed finger pose and only a small wrist deviation.
        hand = rig.pose.bones['hand' + suffix]
        hand.rotation_quaternion = Quaternion().slerp(smooth_local[hand.name][(frame - 1) % 48], .35)
        bpy.context.view_layer.update()
    for name in names:
        rig.pose.bones[name].keyframe_insert(data_path='rotation_quaternion', frame=frame, group=name)
    report.append({
        'frame': frame,
        'neck_forward_before': raw['hip'].y - raw['neck'].y,
        'neck_forward_after': hip.y - point('neck').y,
        'hands_forward_before': {s: raw['hip'].y - raw['hands']['hand' + s].y for s in ('.L', '.R')},
        'hands_forward_after': {s: hip.y - point('hand' + s).y for s in ('.L', '.R')},
        'feet_error': max((point(n) - p).length for n, p in raw['feet'].items()),
        'ball_error': (ball.location - raw['ball']).length,
        'joints': {n: list(point(n)) for n in ('neck', 'hand.L', 'hand.R', 'forearm.L', 'forearm.R')},
    })

assert max(f['feet_error'] for f in report) < .0001
assert max(f['ball_error'] for f in report) < .0001
assert min(v for f in report for v in f['hands_forward_after'].values()) > .08
seam = max((Vector(report[0]['joints'][n]) - Vector(report[-1]['joints'][n])).length for n in report[0]['joints'])
assert seam < .0001
summary = {
    'upper_body_pitch_correction_degrees': -19,
    'neck_forward_range_before': [min(f['neck_forward_before'] for f in report), max(f['neck_forward_before'] for f in report)],
    'neck_forward_range_after': [min(f['neck_forward_after'] for f in report), max(f['neck_forward_after'] for f in report)],
    'hands_forward_range_before': [min(v for f in report for v in f['hands_forward_before'].values()), max(v for f in report for v in f['hands_forward_before'].values())],
    'hands_forward_range_after': [min(v for f in report for v in f['hands_forward_after'].values()), max(v for f in report for v in f['hands_forward_after'].values())],
    'max_foot_change_m': max(f['feet_error'] for f in report),
    'max_ball_change_m': max(f['ball_error'] for f in report),
    'upper_body_loop_seam_m': seam,
    'cyclic_smoothing_frames': 7,
    'local_trial_preview_only': True,
}
(OUT / 'posture-review.json').write_text(json.dumps({'summary': summary, 'frames': report}, indent=2))
scene.frame_set(7)
scene.cycles.device = 'CPU'
bpy.ops.wm.save_as_mainfile(filepath=str(OUT / 'relaxed-low-touches.blend'))
target = Vector((0, -.08, .88))
for name, camera in [('front', (0, -6, 1.55)), ('side', (5.6, -2.1, 1.55))]:
    scene.camera.location = camera
    scene.camera.rotation_euler = (target - scene.camera.location).to_track_quat('-Z', 'Y').to_euler()
    scene.render.filepath = str(OUT / f'posture-{name}.png')
    bpy.ops.render.render(write_still=True)
print('RELAXED_POSTURE', json.dumps(summary), flush=True)
