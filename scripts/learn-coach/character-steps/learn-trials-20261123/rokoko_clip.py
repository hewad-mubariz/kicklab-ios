"""Read the observed Rokoko Newton FBX skeleton into HumGen's clip format."""
import bpy
from mathutils import Vector
from HumGen3D.human.animation import mixamo
from HumGen3D.human.animation.clip import FORMAT_VERSION

ROKOKO_MAP = {
    'Hips': 'spine', 'Spine1': 'spine.001', 'Spine2': 'spine.002',
    'Spine4': 'spine.003', 'Neck': 'neck', 'Head': 'head',
}
for side, suffix in [('Left', '.L'), ('Right', '.R')]:
    for source, target in [('Shoulder','shoulder'), ('Arm','upper_arm'),
                           ('ForeArm','forearm'), ('Hand','hand'),
                           ('Thigh','thigh'), ('Shin','shin'),
                           ('Foot','foot'), ('Toe','toe')]:
        ROKOKO_MAP[side+source] = target+suffix


def read_rokoko_clip(filepath, context):
    scene = context.scene
    state = mixamo._SceneState(scene)
    before = {name: set(getattr(bpy.data, name)) for name in mixamo.IMPORTED_DATA}
    try:
        mixamo._import_fbx(filepath)
        rigs = [o for o in bpy.data.objects if o not in before['objects'] and o.type == 'ARMATURE']
        rig = next((r for r in rigs if {'Hips','Spine4','LeftThigh','RightShin'}.issubset(r.pose.bones.keys())), None)
        if rig is None:
            raise ValueError('Expected the inspected Rokoko Newton skeleton')
        action = rig.animation_data.action
        assert action is not None, 'Export has no animation'
        bones = {target: rig.pose.bones[source] for source,target in ROKOKO_MAP.items()}
        world = rig.matrix_world.copy()
        rest = {name: world @ b.bone.matrix_local for name,b in bones.items()}
        rest_inv = {name: m.to_3x3().normalized().inverted() for name,m in rest.items()}
        start, end = [int(round(f)) for f in action.frame_range]
        # The observed export includes a reference T-pose at frame 1. Verify it
        # before removing it; do not discard an arbitrary recorded frame.
        scene.frame_set(start)
        left = rig.pose.bones['LeftHand'].head
        right = rig.pose.bones['RightHand'].head
        shoulder = rig.pose.bones['LeftArm'].head
        first_is_t = abs(left.z-right.z)<0.02 and abs(left.z-shoulder.z)<0.03 and (left-right).length>1.2
        if first_is_t:
            start += 1
        rotations = {name: [] for name in bones}
        roots = []
        for frame in range(start, end+1):
            scene.frame_set(frame)
            for name,bone in bones.items():
                delta = (rig.matrix_world @ bone.matrix).to_3x3().normalized() @ rest_inv[name]
                rotations[name].append(delta.to_quaternion())
            roots.append((rig.matrix_world @ bones['spine'].matrix).translation-rest['spine'].translation)
        vectors = {name: world.to_3x3() @ (b.bone.tail_local-b.bone.head_local) for name,b in bones.items()}
        clip = {
            'format_version': FORMAT_VERSION, 'source': '', 'license': '',
            'fps': scene.render.fps/scene.render.fps_base, 'frame_count': end-start+1,
            'loop': False, 'root_motion': True,
            'reference_leg_length': sum(vectors[n].length for n in ('thigh.L','shin.L')),
            'reference_directions': {n:v.normalized() for n,v in vectors.items()},
            'rotations': rotations, 'root_location': roots,
        }
        return clip, {'skeleton': 'Rokoko Newton', 'reference_frame_removed': first_is_t,
                      'sampled_fbx_frames': [start,end], 'finger_motion_captured': False}
    finally:
        mixamo._remove_imported(before)
        state.restore(scene)
