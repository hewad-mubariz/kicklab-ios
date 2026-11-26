"""Review new Rokoko body captures on the existing local sports character.
No authored shoulder/arm paths, torso offsets or loop blending are applied.
The football stays hidden until its separate contact track has been prepared.
"""
from pathlib import Path
import argparse,json,sys,addon_utils,bpy
from mathutils import Vector,Matrix
parser=argparse.ArgumentParser();parser.add_argument('--fbx',type=Path,required=True);parser.add_argument('--output',type=Path,required=True);parser.add_argument('--samples',type=int,default=5)
args=parser.parse_args(sys.argv[sys.argv.index('--')+1:]);args.output.mkdir(parents=True,exist_ok=True)
trial=Path(__file__).resolve().parent.parent/'learn-trials-20261123'
sys.path[:0]=[str(trial/'tools'),str(trial)]
addon_utils.enable('HumGen3D',default_set=True)
from HumGen3D import Human,get_prefs
from HumGen3D.human.animation.clip import write_clip
from rokoko_clip import read_rokoko_clip
import HumGen3D
get_prefs().filepath=str(trial/'humgen-content')+'/'
HumGen3D.HG_start(None)
bpy.ops.wm.open_mainfile(filepath=str(trial/'relaxed-coach/relaxed-low-touches.blend'))
scene=bpy.context.scene
human=next(h for o in scene.objects if o.type=='ARMATURE' if (h:=Human.from_existing(o,strict_check=False)))
rig=human.objects.rig;rig.animation_data_clear();rig.location=(0,0,0)
for b in rig.pose.bones:b.matrix_basis=Matrix.Identity(4)
ball=bpy.data.objects['Tracked football — estimated depth'];ball.animation_data_clear();ball.hide_render=True;ball.hide_viewport=True
for o in scene.objects:
 if o.type=='MESH' and (group:=o.vertex_groups.get('Skin exposed by sports kit')):
  group.add([v.index for v in o.data.vertices if .105<v.co.z<1.02],1,'REPLACE')
scene.render.fps=30;scene.render.fps_base=1;scene.frame_start=1
clip,info=read_rokoko_clip(str(args.fbx.resolve()),bpy.context)
clip['source']='Rokoko capture of a selected excerpt from user-supplied reference footage'
clip['license']='Local evaluation of user-supplied reference footage; preserve vendor trial marks'
clip_path=args.output/'captured-motion.json';write_clip(str(clip_path.resolve()),clip)
human.animation.set(str(clip_path.resolve()),loop=False,finger_curl=0)
samples=[];bounds=[]
for frame in range(scene.frame_start,scene.frame_end+1):
 scene.frame_set(frame)
 points={n:list(rig.matrix_world@rig.pose.bones[n].head) for n in ['spine','neck','head','shoulder.L','shoulder.R','upper_arm.L','upper_arm.R','forearm.L','forearm.R','hand.L','hand.R','foot.L','foot.R','toe.L','toe.R']}
 samples.append({'frame':frame,'joints':points});bounds.extend(Vector(p) for p in points.values())
lo=Vector([min(p[i] for p in bounds) for i in range(3)]);hi=Vector([max(p[i] for p in bounds) for i in range(3)]);center=(lo+hi)*.5
scene.camera.data.ortho_scale=max(2.02,hi.z-lo.z+.35,(hi.x-lo.x+.35)*4/3)
scene.camera.location=center+Vector((0,-6,.5));scene.camera.rotation_euler=(center-scene.camera.location).to_track_quat('-Z','Y').to_euler()
scene.render.resolution_x=600;scene.render.resolution_y=800;scene.render.resolution_percentage=100;scene.render.engine='CYCLES';scene.cycles.device='CPU';scene.cycles.samples=8;scene.cycles.use_denoising=True
scene.frame_set(1);bpy.ops.wm.save_as_mainfile(filepath=str((args.output/'captured-body.blend').resolve()))
report={'fbx':str(args.fbx.resolve()),'import':info,'frames':scene.frame_end-scene.frame_start+1,'fps':scene.render.fps,'captured_bones':list(clip['rotations']),'body_motion_modified':False,'ball_track':'not yet prepared','finger_motion':'rest pose only; source export has no captured fingers','bounds':[list(lo),list(hi)],'samples':samples}
(args.output/'capture-review.json').write_text(json.dumps(report,indent=2))
for i in range(args.samples):
 frame=1+round((scene.frame_end-1)*i/max(1,args.samples-1));scene.frame_set(frame);scene.render.filepath=str((args.output/f'body-{frame:04d}.png').resolve());bpy.ops.render.render(write_still=True)
print('CAPTURE_BODY_READY',args.output,flush=True)
