from pathlib import Path
import bpy,sys,subprocess
from mathutils import Vector
ROOT=Path(__file__).resolve().parent;angle=sys.argv[sys.argv.index('--')+1]
bpy.ops.wm.open_mainfile(filepath=str(ROOT/'football-kit.blend'));scene=bpy.context.scene
scene.camera.location=(0,-6,1.45) if angle=='Front' else (5.6,-2.1,1.45)
scene.camera.rotation_euler=(Vector((0,-.06,.9))-scene.camera.location).to_track_quat('-Z','Y').to_euler();scene.camera.data.ortho_scale=2.02
scene.render.engine='CYCLES';scene.cycles.device='CPU';scene.cycles.samples=10;scene.cycles.use_denoising=True
scene.render.use_persistent_data=True;scene.render.threads_mode='FIXED';scene.render.threads=5
scene.render.image_settings.file_format='PNG';scene.render.image_settings.color_mode='RGB'
frames=ROOT/f'frames-{angle.lower()}';frames.mkdir(exist_ok=True)
for f in range(1,156):
    scene.frame_set(f);scene.render.filepath=str(frames/f'{f:04d}.png');bpy.ops.render.render(write_still=True)
    assert (frames/f'{f:04d}.png').is_file();print('KIT_FRAME',angle,f,flush=True)
subprocess.run(['/opt/homebrew/bin/ffmpeg','-v','error','-xerror','-y','-framerate','30','-start_number','1','-i',str(frames/'%04d.png'),'-frames:v','155','-c:v','libx264','-crf','17','-pix_fmt','yuv420p','-movflags','+faststart',str(ROOT/f'TouchCatch{angle}.mp4')],check=True)
print('KIT_VIDEO_READY',angle,flush=True)
