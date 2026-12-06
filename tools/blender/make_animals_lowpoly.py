"""The dog and cat in the same flat low-poly style as the people: few, hard-edged facets with a
warm lit side and teal shadows baked into the vertex colors.

    blender -b -P tools/blender/make_animals_lowpoly.py   -> assets/animals/dog_v2.glb, cat_v2.glb

Shapes and part names come from make_animals.py (older files are not touched). The game still
recolors Coat / Patch / Muzzle; the baked shading multiplies over whatever coat it picks.
"""
import os

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = os.path.join(HERE, "make_animals.py")
SUN = Vector((0.86, 0.40, 0.55)).normalized()
LIT, MID, SHADE = (1.0, 0.98, 0.90), (0.82, 0.81, 0.80), (0.40, 0.55, 0.62)


def facet(obj):
    """Fewer triangles, hard edges, and one block of light per face."""
    bpy.context.view_layer.objects.active = obj
    mod = obj.modifiers.new("d", "DECIMATE")
    mod.ratio = 0.5
    mod.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier=mod.name)
    me = obj.data
    for poly in me.polygons:
        poly.use_smooth = False
    colors = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
    me.color_attributes.active_color = colors
    for poly in me.polygons:
        face = me.materials[poly.material_index].name.split(".")[0]
        facing = poly.normal.dot(SUN)
        tint = LIT if facing > 0.5 else (SHADE if facing < -0.05 else MID)
        if face in ("Eye", "Shine", "Nose", "Whisker"):
            tint = (1.0, 1.0, 1.0)
        for li in poly.loop_indices:
            colors.data[li].color_srgb = (*tint, 1.0)


code = open(SOURCE, encoding="utf-8").read()
code = code.replace('\nfor k in ("dog", "cat"):\n    animal(k)', "")
code = code.replace('kind + ".glb"), export_format="GLB")',
                    'kind + "_v2.glb"), export_format="GLB", export_vertex_color="ACTIVE",\n'
                    '                              export_all_vertex_colors=True, export_active_vertex_color_when_no_material=True)')
code = code.replace("        obj.location = origin\n", "        obj.location = origin\n        facet(obj)\n")
env = {"__file__": SOURCE, "__name__": "animals", "facet": facet}
exec(compile(code, SOURCE, "exec"), env)
for kind in ("dog", "cat"):
    env["animal"](kind)
