"""Check the evaluated hand skin against the ball, not just the finger bones.

Blender -b -P this_file -- --root <lesson-output> --only twoTouchCatch
The report stays with the local evaluation scenes.
"""
import argparse
import json
import sys
from pathlib import Path

import bpy
import numpy as np

parser = argparse.ArgumentParser()
parser.add_argument('--root', type=Path, required=True)
parser.add_argument('--only', required=True)
parser.add_argument('--frames', default='')
options = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
reports = []
for motion in options.only.split(','):
    directory = options.root / motion
    bpy.ops.wm.open_mainfile(filepath=str(directory / 'lesson.blend'))
    scene = bpy.context.scene
    body = bpy.data.objects['HG_Body']
    ball = bpy.data.objects['Tracked football — estimated depth']
    groups = {g.index for g in body.vertex_groups if g.name.startswith(
        ('hand.', 'f_index.', 'f_middle.', 'f_ring.', 'f_pinky.', 'thumb.'))}
    poses = json.loads((directory / 'motion-review.json').read_text())['samples']
    frames = [int(f) for f in options.frames.split(',')] if options.frames else range(1, len(poses) + 1)
    records = []
    for frame in frames:
        scene.frame_set(frame)
        evaluated = body.evaluated_get(bpy.context.evaluated_depsgraph_get())
        mesh = evaluated.to_mesh()
        ids = [v.index for v in mesh.vertices if sum(g.weight for g in v.groups if g.group in groups) > .8]
        xyz = np.empty(len(mesh.vertices) * 3, dtype=np.float64)
        mesh.vertices.foreach_get('co', xyz)
        xyz = xyz.reshape(-1, 3)[ids]
        transform = np.array(evaluated.matrix_world)
        xyz = xyz @ transform[:3, :3].T + transform[:3, 3]
        distances = np.linalg.norm(xyz - np.array(ball.matrix_world.translation), axis=1) - .11
        records.append({'frame': frame, 'held': poses[frame - 1]['held'],
                        'minimum_clearance': float(distances.min()),
                        'vertices_inside_ball': int((distances < -.001).sum())})
        evaluated.to_mesh_clear()
    report = {'motion': motion, 'frames_checked': len(records),
              'minimum_clearance': min(r['minimum_clearance'] for r in records),
              'frames_with_penetration': sum(r['vertices_inside_ball'] > 0 for r in records),
              'samples': records}
    (directory / 'hand-surface-review.json').write_text(json.dumps(report, indent=2))
    reports.append(report)
    print('HAND_SURFACE_REVIEW', json.dumps({k: v for k, v in report.items() if k != 'samples'}), flush=True)
if any(r['minimum_clearance'] < -.001 for r in reports):
    raise RuntimeError('Hand skin penetrates the ball; inspect hand-surface-review.json before rendering.')
