"""Check the ball against the polygons and cameras in the exported two-touch study.

Run with Blender's bundled Python and mathutils:
  blender -b --python-exit-code 1 -P check_maya_touches.py -- scene.ma
"""
from bisect import bisect_right
from dataclasses import dataclass, field
import math
from pathlib import Path
import re
import sys

import numpy as np
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree


@dataclass
class Transform:
    parent: str | None
    channels: dict = field(default_factory=dict)
    curves: dict = field(default_factory=dict)

    def at(self, frame):
        values = self.channels.copy()
        for channel, (times, keys) in self.curves.items():
            i = max(0, min(len(times) - 2, bisect_right(times, frame) - 1))
            amount = (frame - times[i]) / (times[i + 1] - times[i])
            values[channel] = keys[i] + amount * (keys[i + 1] - keys[i])
        xyz = Vector([values.get('t' + axis, 0) for axis in 'xyz'])
        angles = Euler([math.radians(values.get('r' + axis, 0)) for axis in 'xyz'])
        return Matrix.LocRotScale(xyz, angles, None)


@dataclass
class Surface:
    vertices: np.ndarray
    edges: np.ndarray
    tree: BVHTree


def read_study(path):
    """Read the specific polygon and linear animation records written by the study."""
    transforms, surfaces, curves = {}, {}, {}
    for line in path.read_text().splitlines():
        if line.startswith('createNode'):
            kind = line.split()[1]
            name, *parent = re.findall(r'"([^"]+)"', line)
            if kind == 'transform':
                transforms[name] = Transform(parent[0] if parent else None)
        elif line.startswith('select -ne'):
            name = re.search(r'"([^"]+)"', line)[1]
            kind = 'transform' if name in transforms else None
        elif line.startswith('setAttr'):
            quoted = line.split('"')
            attr, data = quoted[1], quoted[-1].strip().rstrip(';')
            if kind == 'transform' and attr in ('.t', '.r'):
                for axis, value in zip('xyz', data.split()):
                    transforms[name].channels[attr[1] + axis] = float(value)
            elif kind == 'mesh':
                if attr.startswith('.vt['):
                    vertices = np.fromstring(data, sep=' ').reshape(-1, 3)
                elif attr.startswith('.ed['):
                    edges = np.fromstring(data, sep=' ', dtype=int).reshape(-1, 3)[:, :2]
                elif attr.startswith('.fc['):
                    faces = []
                    for face in data.split('f ')[1:]:
                        _, *indices = map(int, face.split())
                        faces.append([edges[i, 0] if i >= 0 else edges[-1-i, 1] for i in indices])
                    tree = BVHTree.FromPolygons(vertices, faces)
                    surfaces[parent[0]] = Surface(vertices, edges, tree)
            elif kind and kind.startswith('animCurve') and attr.startswith('.ktv['):
                pairs = np.fromstring(data, sep=' ').reshape(-1, 2)
                curves[name] = pairs.T
        elif line.startswith('connectAttr'):
            source, target = re.findall(r'"([^"]+)"', line)
            curve = source.split('.')[0]
            if curve in curves:
                node, channel = target.split('.')
                transforms[node].curves[channel] = curves[curve]
    return transforms, surfaces


def screen_distance(surface, matrix, center, basis, view_axis):
    """Shortest projected distance to the ball centre, or zero inside the silhouette."""
    rotation = np.array(matrix.to_3x3())
    points = surface.vertices @ (basis @ rotation).T + basis @ (np.array(matrix.translation) - center)
    outside = np.maximum(0, np.maximum(points.min(axis=0), -points.max(axis=0)))
    lower_bound = np.linalg.norm(outside)
    if lower_bound > 32:
        return lower_bound  # Already well outside the ball.
    if lower_bound == 0:
        local = matrix.inverted() @ Vector(center)
        direction = matrix.to_3x3().transposed() @ view_axis
        if surface.tree.ray_cast(local + 500*direction, -direction, 1000)[0] is not None:
            return 0
    a = points[surface.edges[:, 0]]
    delta = points[surface.edges[:, 1]] - a
    lengths_squared = np.einsum('ij,ij->i', delta, delta)
    t = np.clip(-np.einsum('ij,ij->i', a, delta) / np.maximum(1e-14, lengths_squared), 0, 1)
    return np.linalg.norm(a + t[:, None] * delta, axis=1).min()


def check(path, move='closeControl'):
    transforms, surfaces = read_study(path)
    ball_meshes = [n for n in surfaces if n.startswith(('FootballPanel', 'BallLeather'))]
    radius = max(np.linalg.norm(surfaces[n].vertices, axis=1).max() for n in ball_meshes)
    player = {name: part for name, part in surfaces.items() if name not in ball_meshes}
    cameras = {}
    for camera in ('FrontThreeQuarter', 'BootSide'):
        rotation = transforms[camera].at(1).to_3x3()
        cameras[camera] = (np.array(rotation.transposed())[:2], rotation @ Vector((0, 0, 1)))
    minimum_body = float('inf')
    minimum_screen = dict.fromkeys(cameras, float('inf'))
    kicking_side, support_side = ('L', 'R') if move == 'otherFoot' else ('R', 'L')
    boot_parts = tuple(part + kicking_side for part in ('Lace', 'Outsole', 'BootUpper', 'Stud'))
    second_touch = 32 if move == 'changeHeight' else 28
    previous_ankle = None
    for tick in range(321):
        frame = 1 + tick / 8
        matrices = {}
        for name, node in transforms.items():
            local = node.at(frame)
            matrices[name] = matrices[node.parent] @ local if node.parent else local
        center = matrices['Football'].translation
        if tick == 0:
            plant = matrices['Boot'+support_side].translation.copy()
        assert (matrices['Boot'+support_side].translation - plant).length < .02, ('sliding support foot', frame)
        contact = frame in (8, second_touch)
        boot_gaps = {}
        for name, surface in player.items():
            matrix = matrices[name]
            local_center = matrix.inverted() @ center
            gap = surface.tree.find_nearest(local_center)[3] - radius
            boot = name.startswith(boot_parts)
            if boot:
                boot_gaps[name] = gap
                assert gap > -.01, ('ball penetrates boot', frame, name, gap)
            else:
                minimum_body = min(minimum_body, gap)
                assert gap > 0, ('ball intersects player', frame, name, gap)
            if tick % 2:
                continue
            for camera, (basis, axis) in cameras.items():
                clearance = screen_distance(surface, matrix, np.array(center), basis, axis) - radius
                if not boot:
                    minimum_screen[camera] = min(clearance, minimum_screen[camera])
                if not boot or (not contact and frame.is_integer()):
                    assert clearance > 0, ('overlap in camera', camera, frame, name, clearance)
        closest = min(boot_gaps, key=boot_gaps.get)
        if contact:
            approach = matrices['Boot'+kicking_side].translation - previous_ankle
            assert approach.y > abs(approach.z), ('foot drives forward through contact', frame, tuple(approach))
            assert closest == 'Lace'+kicking_side+'1' and abs(boot_gaps[closest]) < .02, (frame, closest, boot_gaps[closest])
        else:
            assert boot_gaps[closest] > 0, ('unexpected touch', frame, closest)
        if tick % 8 == 0:
            previous_ankle = matrices['Boot'+kicking_side].translation
    print(f'Both instep contacts verified. Minimum ball-to-body clearance: {minimum_body:.2f} cm.')
    print('Minimum projected ball-to-body clearance (cm):', minimum_screen)


if __name__ == '__main__':
    scene, *move = sys.argv[sys.argv.index('--') + 1:]
    check(Path(scene), *move)
