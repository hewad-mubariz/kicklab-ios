"""Retarget an exported Mixamo-skeleton FBX onto the licensed HumGen trial.

Run in Blender, with -- followed by --fbx and an optional --render flag.
This renders a Blender preview; it does not export or redistribute the human.
"""
from pathlib import Path
import argparse
import json
import sys

import addon_utils
import bpy
from mathutils import Vector

ROOT = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("--fbx", type=Path, required=True)
parser.add_argument("--output", type=Path, default=ROOT / "rokoko-preview")
parser.add_argument("--source", default="Rokoko Vision; user-provided boy juggling footage, 1.5–7.5 seconds")
parser.add_argument("--license", default="User-provided recording; motion processed through Rokoko")
parser.add_argument("--render", action="store_true")
args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
assert args.fbx.is_file(), f"FBX export is missing: {args.fbx}"
args.output.mkdir(parents=True, exist_ok=True)

sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT))
addon_utils.enable("HumGen3D", default_set=True)
from HumGen3D import Human, get_prefs
from HumGen3D.human.animation.mixamo import fbx_to_clip
from HumGen3D.human.animation.clip import write_clip
import HumGen3D

get_prefs().filepath = str(ROOT / "humgen-content") + "/"
HumGen3D.HG_start(None)
bpy.ops.wm.open_mainfile(filepath=str(ROOT / "character-trial.blend"))
human = next((h for obj in bpy.context.scene.objects if obj.type == "ARMATURE"
              if (h := Human.from_existing(obj, strict_check=False)) is not None), None)
assert human is not None, "No HumGen trial human found in the saved scene"
scene = bpy.context.scene
scene.render.fps = 30
scene.render.fps_base = 1.0
scene.frame_start = 1

# The helper reads the exported skeleton. Correct its Mixamo-specific provenance
# because a Mixamo bone layout does not mean the motion came from Adobe.
if args.fbx.name == 'boy-motion-6s-framed.fbx':
    from rokoko_clip import read_rokoko_clip
    clip, import_info = read_rokoko_clip(str(args.fbx.resolve()), bpy.context)
else:
    clip = fbx_to_clip(str(args.fbx.resolve()), bpy.context, loop=False)
    import_info = {'skeleton': 'Mixamo'}
clip["source"] = args.source
clip["license"] = args.license
clip_path = args.output / "motion-clip.json"
write_clip(str(clip_path.resolve()), clip)
human.animation.set(str(clip_path.resolve()), loop=False, finger_curl=0.35)
rig = human.objects.rig

# Keep a fixed camera fitted to the complete movement, so framing never hides
# the feet or hands and camera tracking cannot disguise root drift.
sample_frames = sorted(set([scene.frame_start, scene.frame_end] + list(range(scene.frame_start, scene.frame_end + 1, 6))))
points = []
joint_samples = []
for frame in sample_frames:
    scene.frame_set(frame)
    joints = {}
    for name in ("spine", "head", "hand.L", "hand.R", "foot.L", "foot.R", "toe.L", "toe.R"):
        bone = rig.pose.bones.get(name)
        if bone:
            p = rig.matrix_world @ bone.head
            points.append(p)
            points.append(rig.matrix_world @ bone.tail)
            joints[name] = list(p)
    joint_samples.append({"frame": frame, "joints": joints})
lo = Vector([min(p[i] for p in points) for i in range(3)])
hi = Vector([max(p[i] for p in points) for i in range(3)])
center = (lo + hi) * 0.5
camera = scene.camera
target = Vector((center.x, center.y, (lo.z + hi.z + 0.15) / 2))
camera.location = target + Vector((0, -7, 1.3))
camera.rotation_euler = (target - camera.location).to_track_quat("-Z", "Y").to_euler()
camera.data.type = "ORTHO"
camera.data.clip_end = 500
camera.data.ortho_scale = max(2.15, hi.z - lo.z + 0.35, (hi.x - lo.x + 0.4) * 4 / 3)
scene.render.resolution_x = 600
scene.render.resolution_y = 800
scene.render.resolution_percentage = 100
scene.render.engine = "CYCLES"
scene.cycles.samples = 16
scene.cycles.use_denoising = True
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGB"
scene.frame_set(scene.frame_start)
bpy.ops.wm.save_as_mainfile(filepath=str((args.output / "motion-trial.blend").resolve()))

report = {
    "input_fbx": str(args.fbx.resolve()), "source": args.source,
    "import": import_info,
    "source_fps": clip["fps"], "source_frames": clip["frame_count"],
    "render_fps": scene.render.fps, "frame_range": [scene.frame_start, scene.frame_end],
    "captured_bones": list(clip["rotations"]), "bounds": [list(lo), list(hi)],
    "camera_ortho_scale": camera.data.ortho_scale, "joint_samples": joint_samples,
    "finger_curl": 0.35, "ball_included": False,
    "limitations": ["Visible vendor trial markings", "Casual trial outfit", "No separately tracked football in this body-motion preview", "Visual review pending"]
}
(args.output / "motion-review.json").write_text(json.dumps(report, indent=2))
print("RETARGET_REPORT", json.dumps({k: v for k, v in report.items() if k != "joint_samples"}), flush=True)
if args.render:
    frame_dir = args.output / "frames"
    frame_dir.mkdir(exist_ok=True)
    scene.render.filepath = str(frame_dir.resolve()) + "/"
    bpy.ops.render.render(animation=True)
else:
    for fraction in (0, 0.25, 0.5, 0.75, 1):
        frame = round(scene.frame_start + (scene.frame_end - scene.frame_start) * fraction)
        scene.frame_set(frame)
        scene.render.filepath = str((args.output / f"sample-{frame:04d}.png").resolve())
        bpy.ops.render.render(write_still=True)
