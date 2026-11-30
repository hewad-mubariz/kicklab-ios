"""Render the reviewed captured Low Touches scene, preserving its 48-frame loop."""
import argparse
import json
import subprocess
import sys
from pathlib import Path

import bpy
from mathutils import Vector

parser = argparse.ArgumentParser()
parser.add_argument('--scene', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--angle', choices=['Front', 'Side'], required=True)
parser.add_argument('--threads', type=int, default=5)
options = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
source = options.scene.resolve()
review = json.loads((source.parent / 'motion-review.json').read_text())
assert review['character_geometry_and_materials_unchanged']
assert review['frames'] == 48 and review['fps'] == 30
assert review['max_limb_target_error_m'] < .001
assert min(review['boot_ground_clearance_after_m']) > .0019
assert min(review['ball_boot_surface_clearance_m'].values()) > -.001
assert max(review['ball_boot_surface_clearance_m'].values()) < .01
bpy.ops.wm.open_mainfile(filepath=str(source))
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.device = 'CPU'
scene.cycles.samples = 10
scene.cycles.use_denoising = True
scene.render.use_persistent_data = True
scene.render.threads_mode = 'FIXED'
scene.render.threads = options.threads
scene.render.resolution_x, scene.render.resolution_y = 600, 800
scene.render.resolution_percentage = 100
scene.render.fps = 30
scene.render.image_settings.file_format = 'PNG'
scene.render.image_settings.color_mode = 'RGB'
scene.camera.location = (0, -6, 1.55) if options.angle == 'Front' else (5.6, -2.1, 1.55)
scene.camera.rotation_euler = (Vector((.035, -.08, .90)) - scene.camera.location).to_track_quat('-Z', 'Y').to_euler()
scene.camera.data.ortho_scale = 2.02
frames = source.parent / ('frames-' + options.angle.lower())
frames.mkdir(exist_ok=True)
output = options.output.resolve()
output.mkdir(parents=True, exist_ok=True)
for frame in range(1, 49):
    scene.frame_set(frame)
    scene.render.filepath = str(frames / f'{frame:04d}.png')
    bpy.ops.render.render(write_still=True)
    print('LOW_TOUCH_FRAME', options.angle, frame, flush=True)
destination = output / f'LowTouches{options.angle}.mp4'
temporary = destination.with_suffix('.partial.mp4')
subprocess.run(['/opt/homebrew/bin/ffmpeg', '-v', 'error', '-xerror', '-y',
                '-framerate', '30', '-start_number', '1', '-i', str(frames / '%04d.png'),
                '-frames:v', '48', '-c:v', 'libx264', '-crf', '17', '-pix_fmt', 'yuv420p',
                '-movflags', '+faststart', str(temporary)], check=True)
temporary.replace(destination)
print('LOW_TOUCH_VIDEO_READY', options.angle, flush=True)
