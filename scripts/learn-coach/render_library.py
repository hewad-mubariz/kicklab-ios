"""Render the local evaluation library; never place trial media in the app bundle.

Blender -b --python scripts/learn-coach/render_library.py -- --root <trial-root>
The low-touch pair retains the already-reviewed cleaned motion-capture render.
"""
import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

import bpy
from mathutils import Vector

parser = argparse.ArgumentParser()
parser.add_argument('--root', type=Path, required=True)
parser.add_argument('--only', default='')
parser.add_argument('--resume', action='store_true')
parser.add_argument('--threads', type=int, default=0)
parser.add_argument('--output', type=Path)
parser.add_argument('--angles', nargs='+', choices=['Front', 'Side'], default=['Front', 'Side'])
options = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
root = options.root.resolve()
output = options.output.resolve() if options.output else root / 'all-lessons'
library = output / 'library'
library.mkdir(exist_ok=True)
ffmpeg = shutil.which('ffmpeg') or '/opt/homebrew/bin/ffmpeg'

for entry in json.loads((output / 'choreography/manifest.json').read_text()):
    motion = entry['motion']
    if options.only and motion not in options.only.split(','):
        continue
    directory = output / motion
    choreography = json.loads((output / 'choreography' / f'{motion}.json').read_text())
    review = json.loads((directory / 'motion-review.json').read_text())
    bpy.ops.wm.open_mainfile(filepath=str(directory / 'lesson.blend'))
    scene = bpy.context.scene
    # CPU rendering preserves the original particle hairstyle on this Mac.
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = 8
    scene.cycles.use_denoising = True
    scene.render.use_persistent_data = True
    if options.threads:
        scene.render.threads_mode = 'FIXED'
        scene.render.threads = options.threads
    scene.render.resolution_x = 600
    scene.render.resolution_y = 800
    scene.render.resolution_percentage = 100
    scene.render.fps = 30
    scene.frame_start = 1
    scene.frame_end = entry['frames']
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'RGB'
    for angle, location in [('Front', (0, -6, 1.55)), ('Side', (5.6, -2.1, 1.55))]:
        if angle not in options.angles:
            continue
        destination = library / f'{motion[0].upper()}{motion[1:]}{angle}.mp4'
        if options.resume and destination.exists():
            continue
        scene.camera.location = location
        scene.camera.rotation_euler = (Vector((.035, -.08, .90)) - scene.camera.location).to_track_quat('-Z', 'Y').to_euler()
        scene.camera.data.ortho_scale = 2.02
        frames = directory / ('frames-' + angle.lower())
        frames.mkdir(exist_ok=True)
        print('RENDERING_VIEW', motion, angle, entry['frames'], flush=True)
        identical_poses = {}
        for frame in range(1, entry['frames'] + 1):
            path = frames / f'{frame:04d}.png'
            pose = choreography['frames'][frame - 1]
            key = review['samples'][frame - 1].get('pose_key') or json.dumps(
                {k: v for k, v in pose.items() if k not in ('time', 'sourceTime', 'phase')}, sort_keys=True)
            if options.resume and path.exists():
                identical_poses[key] = path
                continue
            # The ready and reset holds are exactly still. Reuse their pixels
            # to avoid both redundant rendering and denoiser shimmer.
            if key in identical_poses:
                shutil.copy2(identical_poses[key], path)
                continue
            scene.frame_set(frame)
            scene.render.filepath = str(path)
            bpy.ops.render.render(write_still=True)
            identical_poses[key] = path
        temporary = destination.with_suffix('.partial.mp4')
        subprocess.run([ffmpeg, '-y', '-framerate', '30', '-start_number', '1',
                        '-i', str(frames / '%04d.png'), '-frames:v', str(entry['frames']),
                        '-c:v', 'libx264', '-preset', 'medium', '-crf', '17',
                        '-pix_fmt', 'yuv420p', '-movflags', '+faststart',
                        str(temporary), '-loglevel', 'error'], check=True)
        temporary.replace(destination)
        print('LESSON_VIDEO_READY', motion, angle, flush=True)

if not options.only or 'lowTouches' in options.only.split(','):
    for angle in options.angles:
        name = f'LowTouches{angle}.mp4'
        shutil.copy2(root / 'relaxed-coach' / name, library / name)
print('LIBRARY_PASS_FINISHED', flush=True)
