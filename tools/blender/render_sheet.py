"""Render the character-sheet people side by side (and their faces), no window.

    blender -b -P tools/blender/render_sheet.py -- out.png [--faces] [--turn] name1 name2 ...
--turn shows one character from front, side, back and 3/4."""
import bpy
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CHARS = os.path.normpath(os.path.join(HERE, "..", "..", "assets", "characters"))

args = sys.argv[sys.argv.index("--") + 1:]
out = os.path.abspath(args[0])
faces = "--faces" in args
turn = "--turn" in args
names = [a for a in args[1:] if not a.startswith("--")]

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
step = 0.42 if faces else 0.95
count = 4 if turn else len(names)
for i in range(count):
    name = names[0] if turn else names[i]
    path = os.path.join(CHARS, name + ".glb" if name.startswith("rider_") else os.path.join("npc", name + ".glb"))
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before]
    for o in new:
        if o.parent is None:
            o.location.x = (i - (count - 1) / 2) * step
            o.rotation_mode = "XYZ"
            o.rotation_euler.z = [0.0, math.pi / 2, math.pi, -0.6][i] if turn else (-0.25 if faces else -0.3)
    for o in new:
        if o.type == "MESH" and o.name.startswith("Icosphere"):
            bpy.data.objects.remove(o)

cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
scene.collection.objects.link(cam)
cam.data.type = "ORTHO"
height = 0.44 if faces else 1.95
width = max(count * step, 1.0)
cam.location = (0, -8, 1.56 if faces else 0.9)
cam.rotation_euler = (math.radians(90), 0, 0)
cam.data.ortho_scale = max(width, height)
scene.camera = cam
res = 420 if faces else 900
scene.render.resolution_y = res
scene.render.resolution_x = int(res * width / height)
for rot, energy in (((50, 0, -30), 2.2), ((65, 0, 60), 0.7), ((55, 0, 170), 0.8)):
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.rotation_euler = tuple(math.radians(a) for a in rot)
    sun.data.energy = energy
    scene.collection.objects.link(sun)
world = bpy.data.worlds.new("w")
scene.world = world
try:
    world.use_nodes = True
except Exception:
    pass
bg = world.node_tree.nodes["Background"]
bg.inputs["Color"].default_value = (0.83, 0.77, 0.72, 1)
bg.inputs["Strength"].default_value = 0.75
engines = [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
scene.render.engine = "BLENDER_EEVEE" if "BLENDER_EEVEE" in engines else "BLENDER_EEVEE_NEXT"
scene.view_settings.view_transform = "Standard"
scene.render.filepath = out
bpy.ops.render.render(write_still=True)
print("Rendered:", out)
