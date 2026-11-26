"""Render a clothed trial character in a small teaching studio."""
from pathlib import Path
import json
import sys
import math
import bpy
import addon_utils
from mathutils import Vector

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "tools"))
addon_utils.enable("HumGen3D", default_set=True)
from HumGen3D import Human, get_prefs
content = ROOT / "humgen-content"
get_prefs().filepath = str(content) + "/"
import HumGen3D
HumGen3D.HG_start(None)
bpy.ops.object.select_all(action="SELECT")
bpy.ops.object.delete(use_global=False)

def available(options, ext):
    return [o for o in options if (content / Path(o).with_suffix(ext)).is_file()]

presets = available(Human.get_preset_options("male"), ".json")
if not presets:
    presets = available(Human.get_preset_options("female"), ".json")
assert presets, "The vendor trial must contain an available character"
print("CHARACTER", presets, flush=True)
human = Human.from_preset(presets[0])
choices = {}
for name, part in [("outfit", human.clothing.outfit), ("footwear", human.clothing.footwear), ("hair", human.hair.regular_hair), ("pose", human.pose)]:
    options = available(part.get_options(), ".json" if name == "hair" else ".blend")
    choices[name] = options
    print(name, options, flush=True)
    if options:
        selected = next((p for p in options if "HG_gesturing" in p), options[0]) if name == "pose" else options[0]
        part.set(selected)
assert len(human.clothing.outfit.objects) > 0, "Preview must show a clothed character"

scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.samples = 24
scene.cycles.use_denoising = True
scene.render.resolution_x = 720
scene.render.resolution_y = 960
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.view_settings.view_transform = "AgX"
scene.world.use_nodes = True
scene.world.node_tree.nodes["Background"].inputs[0].default_value = (.12,.16,.20,1)
scene.world.node_tree.nodes["Background"].inputs[1].default_value = .35

def material(name, color, roughness=.65):
    mat=bpy.data.materials.new(name)
    mat.use_nodes=True
    shader=mat.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value=(*color,1)
    shader.inputs["Roughness"].default_value=roughness
    return mat

bpy.ops.mesh.primitive_plane_add(size=200, location=(0,0,-.01))
bpy.context.object.name="Studio floor"
bpy.context.object.data.materials.append(material("Warm charcoal",(.045,.058,.065)))

def aim(obj, target):
    obj.rotation_euler=(Vector(target)-obj.location).to_track_quat('-Z','Y').to_euler()

def light(name, location, power, size, color):
    data=bpy.data.lights.new(name,"AREA")
    data.energy=power
    data.shape='DISK'
    data.size=size
    data.color=color
    obj=bpy.data.objects.new(name,data)
    scene.collection.objects.link(obj)
    obj.location=location
    aim(obj,(0,0,1))

light("Soft key",(3,-4,4.5),600,4,(1,.90,.80))
light("Fill",(-3,-2,2.5),260,3,(.74,.86,1))
light("Rim",(1,2.5,3.5),700,2,(.7,.86,1))
camdata=bpy.data.cameras.new("Teaching camera")
camera=bpy.data.objects.new("Teaching camera",camdata)
scene.collection.objects.link(camera)
scene.camera=camera
camdata.type='ORTHO'
camera.location=(.65,-6,1.65)
aim(camera,(0,0,.92))
camdata.ortho_scale=2.15

# Save the actual trial scene; no paid export path is used.
bpy.ops.wm.save_as_mainfile(filepath=str(ROOT/'character-trial.blend'))
(ROOT/'character-choices.json').write_text(json.dumps({'preset':presets[0],**choices},indent=2))
scene.render.filepath=str(ROOT/'character-full.png')
bpy.ops.render.render(write_still=True)
camera.location=(.18,-4,1.68)
aim(camera,(0,0,1.52))
camdata.ortho_scale=.70
scene.render.resolution_x=720
scene.render.resolution_y=800
scene.render.filepath=str(ROOT/'character-close.png')
bpy.ops.render.render(write_still=True)
