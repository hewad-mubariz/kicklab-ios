"""Export the animated coach and ball for iPhone, with no studio cameras or lighting.

blender -b --python-exit-code 1 -P export_usdz.py -- path/to/study.ma path/to/TouchCatchStudio.usdz
"""
from collections import defaultdict
import json
from pathlib import Path
import sys
import tempfile

import numpy as np
from mathutils import Matrix
from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdSkel, UsdUtils

sys.path.insert(0, str(Path(__file__).parent))
from maya_scene import load_scene

source, output = map(Path, sys.argv[sys.argv.index('--') + 1:])
frames = json.loads(source.with_suffix('.events.json').read_text())['frameCount']
scene, objects, geometry, _ = load_scene(source)
meters = 0.01


def usd_matrix(matrix):
    matrix = matrix.copy()
    matrix.translation = matrix.translation * meters
    # mathutils uses column vectors and Gf uses row vectors.
    return Gf.Matrix4d(*[matrix[column][row] for row in range(4) for column in range(4)])


def export(stage):
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(stage, 1)
    stage.SetTimeCodesPerSecond(30)
    stage.SetFramesPerSecond(30)
    stage.SetStartTimeCode(0)
    stage.SetEndTimeCode(frames)
    root = UsdSkel.Root.Define(stage, '/Coach')
    stage.SetDefaultPrim(root.GetPrim())
    skeleton = UsdSkel.Skeleton.Define(stage, '/Coach/Skeleton')
    animation = UsdSkel.Animation.Define(stage, '/Coach/Demo')
    UsdSkel.BindingAPI.Apply(skeleton.GetPrim()).CreateAnimationSourceRel().SetTargets([animation.GetPath()])
    UsdSkel.BindingAPI.Apply(root.GetPrim()).CreateSkeletonRel().SetTargets([skeleton.GetPath()])

    bones = [obj for obj in objects.values() if obj.animation_data]
    index = {obj.name: i for i, obj in enumerate(bones, start=1)}

    def joint(obj):
        while obj and obj.name not in index:
            obj = obj.parent
        return index[obj.name] if obj else 0

    parents = [joint(obj.parent) for obj in bones]
    paths = ['Root']
    for parent, obj in zip(parents, bones):
        paths.append(f'{paths[parent]}/{obj.name}')
    skeleton.CreateJointsAttr(paths)
    animation.CreateJointsAttr(paths)

    def pose(frame):
        scene.frame_set(frame)
        world = [Matrix.Identity(4)] + [obj.matrix_world.copy() for obj in bones]
        local = [world[0]] + [world[p].inverted() @ m for p, m in zip(parents, world[1:])]
        return world, local

    world, local = pose(1)
    skeleton.CreateBindTransformsAttr([usd_matrix(m) for m in world])
    skeleton.CreateRestTransformsAttr([usd_matrix(m) for m in local])
    translations = animation.CreateTranslationsAttr()
    rotations = animation.CreateRotationsAttr()
    animation.CreateScalesAttr([Gf.Vec3h(1) for _ in paths])
    prior = [None] * len(paths)
    for frame in range(frames + 1):
        _, local = pose(frame + 1)
        quaternion_values = []
        for i, matrix in enumerate(local):
            q = matrix.to_quaternion()
            if prior[i] and prior[i].dot(q) < 0:
                q.negate()
            prior[i] = q
            quaternion_values.append(Gf.Quatf(q.w, Gf.Vec3f(q.x, q.y, q.z)))
        translations.Set([tuple(m.translation * meters) for m in local], frame)
        rotations.Set(quaternion_values, frame)

    pose(1)
    groups = defaultdict(list)
    for obj in geometry.values():
        if obj.type == 'MESH':
            groups[obj.data.materials[0].name].append(obj)
    UsdGeom.Scope.Define(stage, '/Coach/Appearance')
    probes = defaultdict(list)
    meshes = []
    for name, pieces in groups.items():
        material = UsdShade.Material.Define(stage, '/Coach/Appearance/' + name)
        shader = UsdShade.Shader.Define(stage, material.GetPath().AppendChild('Surface'))
        shader.CreateIdAttr('UsdPreviewSurface')
        color = tuple(pieces[0].data.materials[0].diffuse_color[:3])
        shader.CreateInput('diffuseColor', Sdf.ValueTypeNames.Color3f).Set(color)
        shader.CreateInput('roughness', Sdf.ValueTypeNames.Float).Set(0.68)
        material.CreateSurfaceOutput().ConnectToSource(shader.CreateOutput('surface', Sdf.ValueTypeNames.Token))
        mesh = UsdGeom.Mesh.Define(stage, '/Coach/' + name)
        points, normals, triangles, joints = [], [], [], []
        for obj in pieces:
            data = obj.data
            data.calc_loop_triangles()
            matrix = obj.matrix_world
            offset = len(points)
            probes[name].append((offset, obj, data.vertices[0].co.copy()))
            points.extend(tuple((matrix @ v.co) * meters) for v in data.vertices)
            normals.extend(tuple((matrix.to_3x3() @ v.normal).normalized()) for v in data.vertices)
            triangles.extend(offset + i for tri in data.loop_triangles for i in tri.vertices)
            joints.extend([joint(obj)] * len(data.vertices))
        mesh.CreatePointsAttr(points)
        mesh.CreateFaceVertexCountsAttr([3] * (len(triangles) // 3))
        mesh.CreateFaceVertexIndicesAttr(triangles)
        mesh.CreateNormalsAttr(normals)
        mesh.SetNormalsInterpolation(UsdGeom.Tokens.vertex)
        mesh.CreateSubdivisionSchemeAttr('none')
        mesh.CreateDoubleSidedAttr(True)
        mesh.CreateExtentAttr(UsdGeom.PointBased.ComputeExtent(points))
        UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(material)
        binding = UsdSkel.BindingAPI.Apply(mesh.GetPrim())
        binding.CreateGeomBindTransformAttr(Gf.Matrix4d(1))
        binding.CreateJointIndicesPrimvar(False, 1).Set(joints)
        binding.CreateJointWeightsPrimvar(False, 1).Set([1.0] * len(points))
        meshes.append((name, mesh))

    # Bound the entire motion and check an actual vertex from every rigid part against Maya.
    cache = UsdSkel.Cache()
    cache.Populate(root, Usd.PrimDefaultPredicate)
    query = cache.GetSkelQuery(skeleton)
    low, high = np.full(3, np.inf), np.full(3, -np.inf)
    for frame in range(frames + 1):
        pose(frame + 1)
        skin = query.ComputeSkinningTransforms(frame)
        for name, mesh in meshes:
            points = mesh.GetPointsAttr().Get()
            assert cache.GetSkinningQuery(mesh.GetPrim()).ComputeSkinnedPoints(skin, points, frame)
            vertices = np.array(points)
            low = np.minimum(low, vertices.min(axis=0))
            high = np.maximum(high, vertices.max(axis=0))
            for vertex, obj, original in probes[name]:
                expected = (obj.matrix_world @ original) * meters
                assert np.linalg.norm(vertices[vertex] - np.array(expected)) < 0.0001, (frame, obj.name)
    root.CreateExtentAttr([Gf.Vec3f(*map(float, low)), Gf.Vec3f(*map(float, high))])
    stage.GetRootLayer().Save()


with tempfile.TemporaryDirectory(dir=output.parent) as temp:
    layer = Path(temp) / (output.stem + '.usdc')
    export(Usd.Stage.CreateNew(str(layer)))
    package = Path(temp) / output.name
    assert UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(layer)), str(package))
    package.replace(output)
