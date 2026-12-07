"""Render the Maya polygons, materials, transform hierarchy and keyed motion for iOS.

  blender -b --python-exit-code 1 -P render.py -- output/study.ma both
  python3 encode.py output touchCatch /path/to/CoachAssets.bundle/Studio

Set STUDIO_METAL=1 to render on an Apple GPU. Pass --draft for a 600 × 800 preview.
Frame numbers after the angle
select single stills. The marker follows the ball centre or the measured contact surface.
"""
import argparse
import bpy, math, sys, re, os, json, shutil
from pathlib import Path
from mathutils import Vector

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('file')
parser.add_argument('angle', choices=['both', 'FrontThreeQuarter', 'BootSide'])
parser.add_argument('frames', nargs='*', type=int)
parser.add_argument('--draft', action='store_true')
parser.add_argument('--timing-only', action='store_true')
args = parser.parse_args(sys.argv[sys.argv.index('--')+1:])
file, mode, frames = args.file, args.angle, args.frames
events=json.loads(Path(file).with_suffix('.events.json').read_text())
base=Path(file).parent
sys.path.insert(0, str(Path(__file__).parent))
from maya_scene import load_scene

sc, objects, render_objects, curves = load_scene(file)

# Match the in-app stage. Keep the floor lit evenly under the boots and ball.
for subject in render_objects.values():
    if subject.type == 'MESH':
        subject.visible_shadow = False
        subject.visible_diffuse = False

# Render directly from that hierarchy. Parentless camera and rig use Maya's Y-up basis.
basis=bpy.data.objects.new('YUp',None);sc.collection.objects.link(basis)
basis.rotation_euler.x=math.pi/2
for name,obj in objects.items():
    if not obj.parent:obj.parent=basis
bpy.ops.mesh.primitive_plane_add(size=20000,location=(0,0,-.3))
ground=bpy.context.object
mat=bpy.data.materials.new('StudioFloor');mat.diffuse_color=(.67,.75,.70,1);ground.data.materials.append(mat)
sc.render.engine='CYCLES'
sc.cycles.samples=10 if args.draft else 32
sc.cycles.use_denoising=True
sc.render.use_persistent_data=True
if os.getenv('STUDIO_METAL'):
    prefs=bpy.context.preferences.addons['cycles'].preferences
    prefs.compute_device_type='METAL'
    prefs.refresh_devices()
    for device in prefs.devices:
        device.use=device.type=='METAL'
    sc.cycles.device='GPU'
    sc.cycles.denoising_use_gpu=True
sc.world=bpy.data.worlds.new('Studio');sc.world.use_nodes=True
sc.world.node_tree.nodes.get('Background').inputs[0].default_value=(.82,.88,.94,1)
sc.world.node_tree.nodes.get('Background').inputs[1].default_value=.55
for loc,power,size in [((-180,-220,350),1250000,190),((160,80,240),1000000,160)]:
    lt=bpy.data.lights.new('Softbox','AREA');lt.energy=power;lt.shape='DISK';lt.size=size
    o=bpy.data.objects.new('Softbox',lt);sc.collection.objects.link(o);o.location=loc
    o.rotation_euler=(Vector((0,0,85))-o.location).to_track_quat('-Z','Y').to_euler()
sc.view_settings.view_transform='AgX'
sc.render.resolution_x, sc.render.resolution_y = (600,800) if args.draft else (1200,1600)
sc.render.resolution_percentage=100
sc.render.image_settings.file_format='PNG';sc.render.film_transparent=False
for angle in (['FrontThreeQuarter','BootSide'] if mode=='both' else [mode]):
    sc.camera=render_objects[angle]
    if angle=='FrontThreeQuarter':
        from bpy_extras.object_utils import world_to_camera_view
        import json
        contacts=[]
        for frame in events['events']:
            sc.frame_set(frame)
            point=objects['Football'].matrix_world.translation
            if 'contactSurface' in events:
                surface=render_objects[events['contactSurface']]
                matrix=surface.matrix_world
                hit, nearest, _, _=surface.closest_point_on_mesh(matrix.inverted() @ point)
                assert hit
                point=matrix @ nearest
            c=world_to_camera_view(sc,sc.camera,point)
            # App overlays use the same 600 x 800 coordinate space at either resolution.
            world = [round(v / 100, 5) for v in (point.x, point.z, -point.y)]
            contacts.append({'frame':frame-1,'x':round(c.x*600,3),'y':round((1-c.y)*800,3),'world':world})
        (base/'timing.json').write_text(json.dumps({'framesPerSecond':30,'frameCount':events['frameCount'],'contacts':contacts}))
    if args.timing_only:
        continue
    # Renders that share the same camera and rig pose are identical. Reuse held frames.
    rendered={}
    moving_nodes=sorted({node for node,channel in curves})
    for f in (frames or range(1, events['frameCount']+1)):
        sc.frame_set(f)
        sc.render.filepath=str(base/f'{angle}-{f:02}.png')
        pose=tuple(round(v,5) for node in moving_nodes for v in
                   (list(objects[node].location)+list(objects[node].rotation_euler)))
        if pose in rendered:
            shutil.copyfile(rendered[pose],sc.render.filepath)
        else:
            bpy.ops.render.render(write_still=True)
            rendered[pose]=sc.render.filepath
