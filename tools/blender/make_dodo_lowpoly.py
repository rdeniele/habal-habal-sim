"""Manong Dodo in the flat low-poly style: the veteran rider. Orange hooded jacket with a grey
stripe, black pants, sneakers, sling bag and navy cap, with grey hair, a moustache and a belly.

    blender -b -P tools/blender/make_dodo_lowpoly.py

Writes assets/characters/npc/dodo_v2.glb. Shapes and rig come from make_rider_lowpoly.py.
"""
import os
import sys

import bmesh
import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_rider_lowpoly as R   # noqa: E402

V = Vector
R.FEMALE, R.NAME = False, "dodo"
R.OUT = os.path.join(os.path.dirname(R.OUT), "npc", "dodo_v2.glb")
R.SKIN, R.LIP, R.BROW, R.HAIR = "#a9704a", "#7d4a3a", "#5d5652", "#8b847e"
R.JACKET, R.TRIM, R.STRIPE = "#c4691f", "#8d4a17", "#b9c2c8"
R.PANTS, R.SHOE, R.SOLE = "#34333a", "#625c62", "#e9e2d6"
R.GLOVE = R.SKIN   # bare hands
CAP, BAG = "#2c3a5c", "#2b2a30"
rider_build = R.build


def build():
    parts, hair = rider_build()
    drop = ("strap", "logo", "flag", "pack", "pocket", "bandage")
    for obj in [o for o in parts if o.name.startswith(drop)] + hair:
        if obj in parts:
            parts.remove(obj)
        bpy.data.objects.remove(obj, do_unlink=True)
    head_w = lambda co: {"Head": 1}

    bm = bmesh.new()   # hood resting on his back
    R.loft(bm, [((0, .095, 1.465), .070, .028), ((0, .135, 1.420), .112, .052), ((0, .128, 1.340), .080, .040),
                ((0, .110, 1.300), .020, .014)], 8)
    parts.append(R.finish("hood", bm, R.JACKET, R.spine_w))

    # sling bag: strap from the left shoulder across to the right hip
    for name, points in (("slingF", ((.130, -.080, 1.435), (.085, -.135, 1.320), (-.020, -.130, 1.185),
                                     (-.120, -.110, 1.060), (-.185, -.060, .990))),
                         ("slingB", ((.130, -.080, 1.435), (.120, .020, 1.470), (.095, .120, 1.360),
                                     (-.060, .135, 1.160), (-.185, .040, .990)))):
        bm = bmesh.new()
        R.loft(bm, [(p, .016, .008) for p in points], 6)
        parts.append(R.finish(name, bm, BAG, R.shirt_w))
    bm = bmesh.new()
    R.box(bm, (-.198, -.030, .945), (.062, .120, .135), .86)
    bmesh.ops.bevel(bm, geom=bm.edges[:], offset=.012, segments=1, affect="EDGES")
    parts.append(R.finish("slingbag", bm, BAG, R.shorts_w))

    # a belly: he's heavier than the player
    for obj in parts:
        if obj.name.startswith(("jacket", "zip", "sling", "welt")):
            for v in obj.data.vertices:
                if abs(v.co.x) < .24:
                    k = max(0.0, 1 - abs(v.co.z - 1.11) / .24)
                    v.co.x *= 1 + .24 * k
                    v.co.y *= 1 + (.75 if v.co.y < 0 else .10) * k

    # moustache and chin stubble
    for s in (1, -1):
        bm = bmesh.new()
        R.loft(bm, [((s * .002, -.092, 1.592), .008, .008), ((s * .022, -.090, 1.588), .009, .007),
                    ((s * .040, -.080, 1.574), .003, .003)], 6)
        v_part = R.finish("moustache%d" % s, bm, R.BROW, head_w)
        for v in v_part.data.vertices:   # match the slightly smaller head
            v.co = V((0, 0, 1.50)) + (v.co - V((0, 0, 1.50))) * .92
        parts.append(v_part)

    # short grey hair and a navy cap (both hidden when he wears a helmet)
    extra = []
    bm = bmesh.new()
    R.loft(bm, [((0, .050, 1.600), .062, .046), ((0, .040, 1.645), .088, .072), ((0, .024, 1.690), .090, .092),
                ((0, .012, 1.730), .086, .100)])
    extra.append(R.finish("haircap", bm, R.HAIR, head_w, voxel=.008, tris=240, jitter=.002))
    bm = bmesh.new()
    R.loft(bm, [((0, .008, 1.712), .098, .112), ((0, .006, 1.748), .096, .108), ((0, .006, 1.782), .074, .084),
                ((0, .006, 1.800), .030, .036)], 10)
    extra.append(R.finish("cap", bm, CAP, head_w))
    bm = bmesh.new()   # brim
    R.loft(bm, [((0, -.070, 1.720), .082, .008), ((0, -.130, 1.712), .072, .006), ((0, -.168, 1.704), .040, .005)], 8)
    extra.append(R.finish("brim", bm, CAP, head_w))
    for obj in extra:
        for v in obj.data.vertices:
            v.co = V((0, 0, 1.50)) + (v.co - V((0, 0, 1.50))) * .92
    return parts, extra


R.build = build
R.main()
