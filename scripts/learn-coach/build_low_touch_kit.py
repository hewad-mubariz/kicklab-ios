"""Transfer the reviewed 48-frame low-touch loop onto the current local kit.

Run in Blender. Source and character are local evaluation assets; retain trial
textures and watermarks, and keep output outside release bundles.
"""
import argparse
import hashlib
import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, required=True)
parser.add_argument('--character', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--skip-review-renders', action='store_true')
options = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
output = options.output.resolve()
output.mkdir(parents=True, exist_ok=True)
ball_name = 'Tracked football — estimated depth'

bpy.ops.wm.open_mainfile(filepath=str(options.source.resolve()))
scene = bpy.context.scene
rig = next(o for o in scene.objects if o.type == 'ARMATURE')
ball = bpy.data.objects[ball_name]
source_rest = {b.name: b.matrix_local.copy() for b in rig.data.bones}
source = []
for frame in range(1, 50):
    scene.frame_set(frame)
    source.append({
        'q': {b.name: (rig.matrix_world @ b.matrix).to_quaternion() for b in rig.pose.bones},
        'p': {b.name: rig.matrix_world @ b.head for b in rig.pose.bones},
        'ball': ball.matrix_world.copy(),
    })

bpy.ops.wm.open_mainfile(filepath=str(options.character.resolve()))
# Resolve textures in their original directory before saving the new scene.
bpy.ops.file.make_paths_absolute()
scene = bpy.context.scene
rig = next(o for o in scene.objects if o.type == 'ARMATURE')
ball = bpy.data.objects[ball_name]
rig.animation_data_clear()
ball.animation_data_clear()
rig.matrix_world = Matrix.Identity(4)
for bone in rig.pose.bones:
    bone.matrix_basis = Matrix.Identity(4)
    bone.rotation_mode = 'QUATERNION'

def asset_signature():
    digest = hashlib.sha256()
    for obj in sorted((o for o in scene.objects if o.type == 'MESH' and
                       o.name not in ('Studio floor', ball_name)), key=lambda o: o.name):
        digest.update(obj.name.encode())
        blocks = [k.data for k in obj.data.shape_keys.key_blocks] if obj.data.shape_keys else [obj.data.vertices]
        for block in blocks:
            xyz = np.empty(len(block) * 3, dtype=np.float64)
            block.foreach_get('co', xyz)
            digest.update(xyz.tobytes())
        digest.update(json.dumps([m.name for m in obj.data.materials]).encode())
    return digest.hexdigest()

kit_signature = asset_signature()
rest = {b.name: b.matrix_local.copy() for b in rig.data.bones}
assert rest.keys() == source_rest.keys(), 'The captured loop and kit must share bone names'
parents = {b.name: b.parent.name if b.parent else None for b in rig.data.bones}
children = {n: [] for n in rest}
for name, parent in parents.items():
    if parent:
        children[parent].append(name)
relative = {n: rest[p].inverted() @ m if (p := parents[n]) else m.copy() for n, m in rest.items()}
ordered = []
def visit(name):
    ordered.append(name)
    for child in children[name]:
        visit(child)
for name, parent in parents.items():
    if parent is None:
        visit(name)

def refresh(name):
    parent = parents[name]
    poses[name] = (poses[parent] @ relative[name] if parent else relative[name]) @ bases[name]
    for child in children[name]:
        refresh(child)

def assign(name, matrix):
    parent = parents[name]
    inherited = poses[parent] @ relative[name] if parent else relative[name]
    bases[name] = inherited.inverted() @ matrix
    refresh(name)

def rotate(name, rotation):
    matrix = rotation.to_matrix().to_4x4()
    matrix.translation = poses[name].translation
    assign(name, matrix)

def aim(name, target):
    direction = poses[name].to_3x3() @ Vector((0, 1, 0))
    rotate(name, direction.rotation_difference(target - poses[name].translation) @ poses[name].to_quaternion())

def solve(upper, lower, end, target, pole):
    start = poses[upper].translation.copy()
    a, b = rig.data.bones[upper].length, rig.data.bones[lower].length
    vector = target - start
    distance = min(a + b - .00001, max(abs(a - b) + .00001, vector.length))
    direction = vector.normalized()
    along = (a*a - b*b + distance*distance) / (2*distance)
    bend = (pole - direction * pole.dot(direction)).normalized()
    joint = start + direction * along + bend * math.sqrt(max(0, a*a - along*along))
    aim(upper, joint)
    aim(lower, start + direction * distance)
    return (poses[end].translation - target).length

visibility = [(o, o.hide_viewport) for o in scene.objects if o.type == 'MESH']
for obj, _ in visibility:
    obj.hide_viewport = True
bpy.context.view_layer.update()
samples = []
for frame, raw in enumerate(source, 1):
    poses, bases = {}, {}
    rotations = {n: raw['q'][n] @ source_rest[n].to_quaternion().inverted() @ rest[n].to_quaternion() for n in rest}
    for name in ordered:
        parent = parents[name]
        inherited = poses[parent] @ relative[name] if parent else relative[name]
        matrix = rotations[name].to_matrix().to_4x4()
        matrix.translation = raw['p'][name] if name == 'spine' or parent is None else inherited.translation
        poses[name] = matrix
        bases[name] = inherited.inverted() @ matrix
    errors = []
    # Preserve ankle and wrist paths while the kit's fitted skeleton changes
    # limb lengths. Captured knees/elbows provide each two-bone bend direction.
    for suffix in ('.L', '.R'):
        for upper, lower, end in [('thigh', 'shin', 'foot'), ('upper_arm', 'forearm', 'hand')]:
            upper, lower, end = [n + suffix for n in (upper, lower, end)]
            errors.append(solve(upper, lower, end, raw['p'][end], raw['p'][lower] - raw['p'][upper]))
            rotate(end, rotations[end])
        rotate('toe' + suffix, rotations['toe' + suffix])
    for name, bone in rig.pose.bones.items():
        bone.location = bases[name].translation
        bone.rotation_quaternion = bases[name].to_quaternion()
        bone.keyframe_insert(data_path='location', frame=frame, group=name)
        bone.keyframe_insert(data_path='rotation_quaternion', frame=frame, group=name)
    ball.matrix_world = raw['ball']
    ball.keyframe_insert(data_path='location', frame=frame)
    ball.keyframe_insert(data_path='rotation_euler', frame=frame)
    samples.append({'frame': frame, 'max_limb_target_error': max(errors),
                    'feet': {s: list(poses['foot' + s].translation) for s in ('.L', '.R')},
                    'ball': list(ball.location)})

for obj, state in visibility:
    obj.hide_viewport = state
bpy.context.view_layer.update()
scene.frame_start, scene.frame_end, scene.render.fps = 1, 48, 30

def evaluated_surface(obj):
    depsgraph = bpy.context.evaluated_depsgraph_get()
    evaluated = obj.evaluated_get(depsgraph)
    mesh = evaluated.to_mesh()
    xyz = np.empty(len(mesh.vertices)*3, dtype=np.float64)
    mesh.vertices.foreach_get('co', xyz)
    matrix = np.array(evaluated.matrix_world)
    world = xyz.reshape(-1, 3) @ matrix[:3, :3].T + matrix[:3, 3]
    mesh.calc_loop_triangles()
    triangles = [tuple(t.vertices) for t in mesh.loop_triangles]
    evaluated.to_mesh_clear()
    return world, triangles

ground_objects = [o for o in scene.objects if o.name.startswith(('Football boot sole', 'Football boot stud'))]
contacts = {1: '.R', 13: '.L', 25: '.R', 37: '.L', 49: '.R'}
ground_minima, contact_clearance = [], {}
for frame in range(1, 50):
    scene.frame_set(frame)
    ground_minima.append(min(float(evaluated_surface(o)[0][:, 2].min()) for o in ground_objects))
    if frame in contacts:
        points, triangles = evaluated_surface(bpy.data.objects['Football boot upper' + contacts[frame]])
        tree = BVHTree.FromPolygons(points.tolist(), triangles, all_triangles=True)
        contact_clearance[frame] = tree.find_nearest(ball.matrix_world.translation)[3] - .11

# The replacement sole has a different outline. Ground the complete performance
# with a shared vertical translation, preserving every relative body/ball pose.
floor = bpy.data.objects['Studio floor']
floor_height = max((floor.matrix_world @ v.co).z for v in floor.data.vertices)
offsets = [floor_height + .002 - minimum for minimum in ground_minima]
for frame, (raw, offset) in enumerate(zip(source, offsets), 1):
    scene.frame_set(frame)
    rig.location = (0, 0, offset)
    rig.keyframe_insert(data_path='location', frame=frame)
    ball.matrix_world = raw['ball']
    ball.location.z += offset
    ball.keyframe_insert(data_path='location', frame=frame)
    samples[frame - 1]['grounding_offset_m'] = offset
    samples[frame - 1]['ball'] = list(ball.location)
    for suffix in ('.L', '.R'):
        samples[frame - 1]['feet'][suffix][2] += offset
grounded_minima = []
for frame in range(1, 50):
    scene.frame_set(frame)
    grounded_minima.append(min(float(evaluated_surface(o)[0][:, 2].min()) for o in ground_objects) - floor_height)

report = {
    'source': str(options.source.resolve()), 'character': str(options.character.resolve()),
    'frames': 48, 'fps': 30, 'duration': 1.6, 'touch_frames': list(contacts),
    'character_geometry_and_materials_unchanged': asset_signature() == kit_signature,
    'character_asset_sha256': kit_signature,
    'max_limb_target_error_m': max(s['max_limb_target_error'] for s in samples),
    'boot_ground_clearance_before_m': [min(ground_minima) - floor_height, max(ground_minima) - floor_height],
    'boot_ground_clearance_after_m': [min(grounded_minima), max(grounded_minima)],
    'max_shared_vertical_grounding_shift_m': max(abs(v) for v in offsets),
    'ball_boot_surface_clearance_m': contact_clearance,
    'ball_loop_error_m': (Vector(samples[0]['ball']) - Vector(samples[-1]['ball'])).length,
    'max_ball_path_change_m': max((Vector(s['ball']) - raw['ball'].translation).length for s, raw in zip(samples, source)),
    'ball_path_change_excluding_shared_grounding_m': max((Vector(s['ball']) - raw['ball'].translation - Vector((0, 0, dz))).length for s, raw, dz in zip(samples, source, offsets)),
    'foot_loop_error_m': max((Vector(samples[0]['feet'][s]) - Vector(samples[-1]['feet'][s])).length for s in ('.L', '.R')),
    'local_trial_only': True, 'samples': samples,
}
(output / 'motion-review.json').write_text(json.dumps(report, indent=2))
assert report['character_geometry_and_materials_unchanged']
assert report['max_limb_target_error_m'] < .001, report['max_limb_target_error_m']
assert min(grounded_minima) > .0019 and max(grounded_minima) < .0021
assert min(contact_clearance.values()) > -.001 and max(contact_clearance.values()) < .01
assert report['ball_loop_error_m'] < .0001
assert report['foot_loop_error_m'] < .0001
scene.render.engine = 'CYCLES'
scene.cycles.device = 'CPU'
scene.cycles.samples = 10
scene.cycles.use_denoising = True
scene.render.use_persistent_data = True
scene.render.resolution_x, scene.render.resolution_y = 600, 800
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = 'PNG'
scene.render.image_settings.color_mode = 'RGB'
scene.frame_set(1)
bpy.ops.wm.save_as_mainfile(filepath=str(output / 'low-touches-kit.blend'), relative_remap=False)
print('LOW_TOUCH_KIT_READY', json.dumps({k: v for k, v in report.items() if k != 'samples'}), flush=True)
if not options.skip_review_renders:
    for angle, location in [('Front', (0, -6, 1.55)), ('Side', (5.6, -2.1, 1.55))]:
        scene.camera.location = location
        scene.camera.rotation_euler = (Vector((.035, -.08, .90)) - scene.camera.location).to_track_quat('-Z', 'Y').to_euler()
        scene.camera.data.ortho_scale = 2.02
        for frame in (1, 7, 13):
            scene.frame_set(frame)
            scene.render.filepath = str(output / f'{angle.lower()}-{frame:04d}.png')
            bpy.ops.render.render(write_still=True)
