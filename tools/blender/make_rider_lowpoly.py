"""Low-poly (faceted) male rider with the old rider's look: messy black hair, green jacket with a
reflective stripe, zip, logo and flag patch, backpack, cargo pants, fingerless gloves, sneakers.

    blender -b -P tools/blender/make_rider_lowpoly.py               (male)
    blender -b -P tools/blender/make_rider_lowpoly.py -- female

Writes assets/characters/rider_<male|female>_v2.glb. The older rider files are not touched.
Same bone names and positions as the older riders, so the game's poses still work.
The female rider is the male's shapes refitted onto her skeleton, with her own face and hair.
Conventions: Z up, faces -Y, the character's left is +X, feet on z = 0, A-pose.
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

V = Vector
FEMALE = "female" in sys.argv
NAME = "rider_female" if FEMALE else "rider_male"
OUT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", "assets", "characters", NAME + "_v2.glb"))

SKIN, HAIR, LIP, BROW = "#b97d4f", "#2a1d18", "#8e4f3d", "#1a1210"
JACKET, TRIM, STRIPE = "#4d7a3e", "#1f3328", "#e6efd8"
PANTS, POCKET, GLOVE = "#42434d", "#4d4a52", "#35343a"
SHOE, SOLE, PACK = "#8f9a98", "#e9e2d6", "#4f6a38"

# ---- skeleton (measured from rider_male.glb) --------------------------------------------
BONES = {"Hips": ((0, 0, .97), (0, 0, 1.05), None),
         "Spine02": ((0, 0, 1.05), (0, 0, 1.23), "Hips"),
         "Spine01": ((0, 0, 1.23), (0, 0, 1.33), "Spine02"),
         "Spine": ((0, 0, 1.33), (0, 0, 1.402), "Spine01"),
         "neck": ((0, 0, 1.46), (0, 0, 1.525), "Spine"),
         "Head": ((0, 0, 1.525), (0, 0, 1.59), "neck")}
for s, p in ((1, "Left"), (-1, "Right")):
    for name, head, tail, parent in (
            ("Shoulder", (.03, 0, 1.395), (.186, .006, 1.395), "Spine"),
            ("Arm", (.186, .006, 1.395), (.329, .014, 1.148), p + "Shoulder"),
            ("ForeArm", (.329, .014, 1.148), (.454, .002, .932), p + "Arm"),
            ("Hand", (.454, .002, .932), (.579, -.01, .715), p + "ForeArm"),
            ("UpLeg", (.096, 0, .935), (.114, -.006, .51), "Hips"),
            ("Leg", (.114, -.006, .51), (.134, .008, .085), p + "UpLeg"),
            ("Foot", (.134, .008, .085), (.134, -.11, .025), p + "Leg"),
            ("ToeBase", (.134, -.11, .025), (.134, -.242, .025), p + "Foot")):
        BONES[p + name] = ((s * head[0], head[1], head[2]), (s * tail[0], tail[1], tail[2]), parent)


def joint(name):
    return V(BONES[name][0])


# ---- shapes -----------------------------------------------------------------------------
def loft(bm, sections, count=12):
    """sections: (center, half_width_x, half_depth) rings, joined and capped."""
    rings = []
    for i, (c, rx, ry) in enumerate(sections):
        c = V(c)
        d = (V(sections[min(i + 1, len(sections) - 1)][0]) - V(sections[max(i - 1, 0)][0])).normalized()
        u = V((1, 0, 0))
        u = (u - d * u.dot(d)).normalized()
        w = d.cross(u).normalized()
        rings.append([bm.verts.new(c + u * rx * math.cos(a) + w * ry * math.sin(a))
                      for a in (2 * math.pi * k / count for k in range(count))])
    for a, b in zip(rings, rings[1:]):
        for k in range(count):
            bm.faces.new((a[k], a[(k + 1) % count], b[(k + 1) % count], b[k]))
    bm.faces.new(rings[0][::-1])
    bm.faces.new(rings[-1])


def box(bm, center, size, taper=1.0):
    c, (x, y, z) = V(center), (V(size) / 2)
    v = [bm.verts.new(c + V((sx * x * (taper if sz > 0 else 1), sy * y * (taper if sz > 0 else 1), sz * z)))
         for sz in (-1, 1) for sy in (-1, 1) for sx in (-1, 1)]
    for f in ((0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)):
        bm.faces.new([v[i] for i in f])


def finish(name, bm, color, rule, voxel=None, tris=None, jitter=0.0, paint=None, cuts=()):
    """Melt the shapes into one surface, cut it down to few triangles, color and weight it."""
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj

    def apply(kind, **settings):
        mod = obj.modifiers.new(kind, kind)
        for key, value in settings.items():
            setattr(mod, key, value)
        bpy.ops.object.modifier_apply(modifier=mod.name)

    if voxel:
        apply("REMESH", mode="VOXEL", voxel_size=voxel)
    if voxel:
        apply("SMOOTH", factor=0.6, iterations=6)
    if tris:
        have = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        apply("DECIMATE", ratio=min(1.0, tris * (0.55 if voxel else 1.0) / have), use_collapse_triangulate=True)
    me = obj.data
    rng = random.Random(name)
    for v in me.vertices:
        v.co += V((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))) * jitter * 0.15
    if cuts:   # add clean edges where two colors meet
        cut = bmesh.new()
        cut.from_mesh(me)
        for point, normal in cuts:
            bmesh.ops.bisect_plane(cut, geom=cut.verts[:] + cut.edges[:] + cut.faces[:],
                                   plane_co=V(point), plane_no=V(normal).normalized())
        bmesh.ops.triangulate(cut, faces=cut.faces[:])
        cut.to_mesh(me)
        cut.free()
    me.update()
    attr = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
    for poly in me.polygons:
        poly.use_smooth = False
        hexc = paint(poly.center, poly.normal) if paint else color
        rgb = [int(hexc[i:i + 2], 16) / 255 for i in (1, 3, 5)]
        for li in poly.loop_indices:
            attr.data[li].color_srgb = (*rgb, 1.0)
    groups = {}
    for v in me.vertices:
        for bone, w in rule(v.co).items():
            if w > 0.01:
                if bone not in groups:
                    groups[bone] = obj.vertex_groups.new(name=bone)
                groups[bone].add([v.index], w, "REPLACE")
    return obj


# ---- weights ----------------------------------------------------------------------------
def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def mix(*pairs):
    total = sum(w for _, w in pairs)
    out = {}
    for n, w in pairs:
        out[n] = out.get(n, 0) + w / total
    return out


def spine_w(co):
    keys = [(.99, "Hips"), (1.10, "Spine02"), (1.26, "Spine01"), (1.37, "Spine")]
    if co.z <= keys[0][0]:
        return {"Hips": 1}
    for (z0, a), (z1, b) in zip(keys, keys[1:]):
        if co.z <= z1:
            t = smooth((co.z - z0) / (z1 - z0))
            return mix((a, 1 - t), (b, t))
    return {"Spine": 1}


def chain(bones, blend):
    """Weights along a limb: each bone owns its length, blending over `blend` at the joints."""
    def f(co):
        best, along = 0, 0.0
        dist = 1e9
        for i, n in enumerate(bones):
            a, b = V(BONES[n][0]), V(BONES[n][1])
            t = max(0.0, min(1.0, (co - a).dot(b - a) / (b - a).length_squared))
            d = (co - a.lerp(b, t)).length
            if d < dist:
                best, dist, along = i, d, t
        n = bones[best]
        length = (V(BONES[n][1]) - V(BONES[n][0])).length
        if best + 1 < len(bones) and (1 - along) * length < blend:
            w = 0.5 * smooth(1 - (1 - along) * length / blend)
            return mix((n, 1 - w), (bones[best + 1], w))
        if best > 0 and along * length < blend:
            w = 0.5 * smooth(1 - along * length / blend)
            return mix((n, 1 - w), (bones[best - 1], w))
        return {n: 1}
    return f


def side_of(co):
    return "Left" if co.x > 0 else "Right"


def shirt_w(co):
    p = side_of(co)
    edge = smooth((abs(co.x) - .13) / .10) * smooth((co.z - 1.23) / .10)
    if edge <= 0:
        return spine_w(co)
    base = [(n, w * (1 - edge)) for n, w in spine_w(co).items()]
    return mix(*base, (p + "Arm", edge * .8), (p + "Shoulder", edge * .2))


def shorts_w(co):
    p = side_of(co)
    t = smooth((.99 - co.z) / .16) * smooth(abs(co.x) / .06 + .35)
    low = smooth((.55 - co.z) / .10)
    return mix(("Hips", 1 - t + 1e-4), (p + "UpLeg", t * (1 - low)), (p + "Leg", t * low))


# ---- female refit -----------------------------------------------------------------------
F_HEADS = {"Hips": (0, 0, .93), "Spine02": (0, 0, 1.01), "Spine01": (0, 0, 1.165), "Spine": (0, 0, 1.265),
           "neck": (0, 0, 1.37), "Head": (0, 0, 1.425)}
for s, p in ((1, "Left"), (-1, "Right")):
    for name, (x, y, z) in (("Shoulder", (.03, 0, 1.312)), ("Arm", (.15, .006, 1.312)), ("ForeArm", (.278, .014, 1.091)),
                            ("Hand", (.39, .002, .896)), ("UpLeg", (.087, 0, .89)), ("Leg", (.105, -.006, .485)),
                            ("Foot", (.125, .008, .085)), ("ToeBase", (.125, -.11, .025))):
        F_HEADS[p + name] = (s * x, y, z)


def f_tail(name):
    """Where a female bone ends: at its child's start, or like the male bone for end bones."""
    child = {"Hips": "Spine02", "Spine02": "Spine01", "Spine01": "Spine", "neck": "Head"}.get(name)
    for side in ("Left", "Right"):
        for a, b in (("Shoulder", "Arm"), ("Arm", "ForeArm"), ("ForeArm", "Hand"), ("UpLeg", "Leg"),
                     ("Leg", "Foot"), ("Foot", "ToeBase")):
            if name == side + a:
                child = side + b
    if child:
        return V(F_HEADS[child])
    return V(F_HEADS[name]) + (V(BONES[name][1]) - V(BONES[name][0])) * (.9 if "Hand" in name else 1)


def along_table(z, table):
    if z <= table[0][0]:
        return table[0][1]
    for (z0, a), (z1, b) in zip(table, table[1:]):
        if z <= z1:
            return a + (b - a) * (z - z0) / (z1 - z0)
    return table[-1][1]


def refit_point(co, bone):
    mh, mt, fh = V(BONES[bone][0]), V(BONES[bone][1]), V(F_HEADS[bone])
    if bone == "Head":
        return fh + (co - mh) * .96
    if bone.startswith("Hips") or bone.startswith("Spine") or bone == "neck" or "Shoulder" in bone:
        # torso: match heights, then shape it (hips a bit wider, waist and shoulders narrower)
        z = co.z + along_table(co.z, ((.60, -.03), (.97, -.04), (1.05, -.04), (1.23, -.065), (1.33, -.07),
                                      (1.40, -.085), (1.53, -.10)))
        width = along_table(co.z, ((.80, 1.0), (.94, 1.04), (1.09, .90), (1.20, .86), (1.30, .85), (1.40, .82),
                                   (1.50, .85)))
        depth = along_table(co.z, ((.90, .98), (1.09, .88), (1.20, .90), (1.28, .98), (1.38, .88), (1.50, .88)))
        bust = .016 * max(0, 1 - abs(co.z - 1.26) / .075) if co.y < -.05 and abs(co.x) < .15 else 0
        return V((co.x * width, co.y * depth - bust, z))
    ft = f_tail(bone)
    ma, fa = (mt - mh).normalized(), (ft - fh).normalized()
    along = (co - mh).dot(ma)
    side = ma.rotation_difference(fa) @ (co - mh - ma * along)
    return fh + fa * along * (ft - fh).length / (mt - mh).length + side * (.92 if "Foot" in bone or "Toe" in bone else .87)


def refit(objs):
    for obj in objs:
        names = {g.index: g.name for g in obj.vertex_groups}
        for v in obj.data.vertices:
            weights = [(names[g.group], g.weight) for g in v.groups if g.weight > 0]
            total = sum(w for _, w in weights)
            v.co = sum((refit_point(v.co.copy(), n) * (w / total) for n, w in weights), V((0, 0, 0)))
        obj.data.update()


def female_hair(head_w):
    """Her bun, side-swept bangs and loose strands (shapes are in the male head's space)."""
    out = []
    bm = bmesh.new()
    loft(bm, [((0, .052, 1.595), .060, .048), ((0, .044, 1.645), .092, .072), ((0, .030, 1.695), .098, .092),
              ((0, .014, 1.738), .096, .108), ((0, .006, 1.772), .080, .098), ((0, .000, 1.795), .046, .062)])
    out.append(finish("haircap", bm, HAIR, head_w, voxel=.008, tris=340, jitter=.002))
    bm = bmesh.new()
    loft(bm, [((0, .066, 1.765), .030, .030), ((0, .080, 1.795), .062, .058), ((0, .090, 1.830), .058, .054),
              ((0, .096, 1.858), .022, .022)], 9)
    out.append(finish("bun", bm, HAIR, head_w, voxel=.008, tris=200, jitter=.003))
    locks = [
        ((.040, -.040, 1.785), (-.020, -.108, 1.752), (-.082, -.082, 1.668), .032),   # side-swept bangs
        ((.045, -.038, 1.780), (.002, -.110, 1.735), (-.045, -.108, 1.690), .026),
        ((.030, -.040, 1.785), (.072, -.092, 1.742), (.094, -.060, 1.665), .026),
        ((.082, -.020, 1.725), (.105, -.050, 1.630), (.078, -.072, 1.535), .018),     # strands by the face
        ((-.082, -.020, 1.725), (-.105, -.050, 1.630), (-.078, -.072, 1.535), .018),
        ((.050, .085, 1.690), (.062, .108, 1.610), (.040, .092, 1.540), .020),        # nape
        ((-.045, .088, 1.690), (-.052, .112, 1.615), (-.060, .090, 1.548), .020),
        ((.030, .110, 1.835), (.075, .125, 1.800), (.085, .130, 1.740), .018),        # tuft off the bun
    ]
    for i, (root, mid, tip, thick) in enumerate(locks):
        bm = bmesh.new()
        loft(bm, [(root, thick, thick * .75), (mid, thick * .75, thick * .5), (tip, .003, .003)], 5)
        out.append(finish("lock%d" % i, bm, HAIR, head_w, jitter=.001))
    return out


# ---- the rider --------------------------------------------------------------------------
def build():
    parts, hair_parts = [], []

    # jacket: torso plus long puffy sleeves, melted together
    bm = bmesh.new()
    loft(bm, [((0, .004, .985), .160, .112), ((0, .004, 1.07), .138, .100), ((0, 0, 1.17), .160, .112),
              ((0, -.004, 1.30), .196, .132), ((0, .002, 1.385), .214, .112), ((0, .006, 1.462), .094, .080)])
    for s, p in ((1, "Left"), (-1, "Right")):
        a, e, w = joint(p + "Arm"), joint(p + "ForeArm"), joint(p + "Hand")
        loft(bm, [(a + V((-s * .062, 0, -.060)), .058, .068), (a + V((-s * .012, 0, -.038)), .056, .068),
                  (a.lerp(e, .45), .055, .060), (e, .047, .050), (e.lerp(w, .40), .050, .052),
                  (e.lerp(w, .80), .043, .044), (e.lerp(w, .93), .033, .034)])

    def jacket_paint(c, n):
        if 1.245 < c.z < 1.285 and abs(c.x) < .215 - max(0, c.z - 1.25):
            return STRIPE
        return TRIM if c.z < 1.025 and abs(c.x) < .2 else JACKET

    def jacket_w(co):
        p = side_of(co)
        a, e = joint(p + "Arm"), joint(p + "ForeArm")
        if (co - a).dot((e - a).normalized()) > .11 and abs(co.x) > .19:
            return chain([p + "Arm", p + "ForeArm"], .06)(co)
        return shirt_w(co)
    jacket = finish("jacket", bm, JACKET, jacket_w, voxel=.011, tris=1300, jitter=.0035, paint=jacket_paint,
                    cuts=[((0, 0, 1.025), (0, 0, 1)), ((0, 0, 1.245), (0, 0, 1)), ((0, 0, 1.285), (0, 0, 1))])
    parts.append(jacket)

    tree = BVHTree.FromObject(jacket, bpy.context.evaluated_depsgraph_get())

    def on_front(x, z, lift):
        hit = tree.ray_cast(V((x, -1, z)), V((0, 1, 0)))[0]
        return V((x, (hit.y if hit else -.11) - lift, z))

    def strip(name, points, half_w, half_d, color, lift):
        bm = bmesh.new()
        loft(bm, [(on_front(x, z, lift), half_w, half_d) for x, z in points], 6)
        parts.append(finish(name, bm, color, shirt_w))

    heights = [1.00, 1.05, 1.11, 1.17, 1.23, 1.26, 1.29, 1.34, 1.39, 1.43]
    strip("zip", [(0, z) for z in heights], .0055, .004, STRIPE, .003)
    for s in (1, -1):
        strip("strap%d" % s, [(s * (.105 - .012 * (z > 1.38)), z) for z in heights[1:]], .020, .009, TRIM, .008)
    for i, (x, z) in enumerate(((.052, 1.335), (.068, 1.348), (.084, 1.335))):   # bike logo
        bm = bmesh.new()
        box(bm, on_front(x, z, .004), (.015, .006, .014))
        parts.append(finish("logo%d" % i, bm, STRIPE, shirt_w))

    # flag patch on the right sleeve
    a, e = joint("RightArm"), joint("RightForeArm")
    c = a.lerp(e, .50) + V((-.058, -.016, -.014))
    for name, offset, size, color in (("flagb", (0, 0, .014), (.018, .066, .028), "#1d4fa8"),
                                      ("flagr", (0, 0, -.014), (.018, .066, .028), "#c62f35"),
                                      ("flagw", (-.002, -.022, 0), (.019, .024, .040), STRIPE)):
        bm = bmesh.new()
        box(bm, c + V(offset), size)
        parts.append(finish(name, bm, color, lambda co: {"RightArm": 1}))

    # stand-up collar
    bm = bmesh.new()
    loft(bm, [((0, .008, 1.425), .092, .080), ((0, .008, 1.462), .072, .068), ((0, .008, 1.490), .064, .062)], 10)
    parts.append(finish("collar", bm, JACKET, chain(["Spine", "neck"], .03), jitter=.002))

    # backpack
    pack_w = lambda co: spine_w(co)
    for name, center, size, color in (("pack", (0, .185, 1.235), (.250, .135, .350), PACK),
                                      ("packpocket", (0, .262, 1.160), (.175, .045, .150), "#3d4f2e"),
                                      ("packtop", (0, .185, 1.418), (.190, .105, .040), "#3d4f2e")):
        bm = bmesh.new()
        box(bm, center, size, .88)
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=.018, segments=1, affect="EDGES")
        parts.append(finish(name, bm, color, pack_w, jitter=.002))

    # neck
    bm = bmesh.new()
    loft(bm, [((0, .008, 1.40), .060, .056), ((0, .006, 1.49), .047, .047), ((0, .004, 1.56), .050, .050)], 8)
    parts.append(finish("neck", bm, SKIN, chain(["Spine", "neck", "Head"], .03), jitter=.002))

    for s, p in ((1, "Left"), (-1, "Right")):
        a, e, w, tip = joint(p + "Arm"), joint(p + "ForeArm"), joint(p + "Hand"), V(BONES[p + "Hand"][1])
        d = (tip - w).normalized()
        # fingerless glove: palm, four curled fingers and a thumb
        bm = bmesh.new()
        loft(bm, [(w, .020, .024), (w + d * .045, .020, .043), (w + d * .085, .018, .040)], 8)
        for i, y in enumerate((-.030, -.010, .010, .030)):
            base = w + d * .08 + V((0, y, 0))
            mid = base + d * (.04 if i in (1, 2) else .034)
            loft(bm, [(base, .011, .011), (mid, .010, .010), (mid + d * .022 + V((-s * .016, 0, 0)), .008, .008)], 6)
        loft(bm, [(w + d * .025 + V((0, -.032, 0)), .015, .014), (w + d * .060 + V((-s * .006, -.055, 0)), .012, .011),
                  (w + d * .090 + V((-s * .014, -.058, 0)), .009, .009)], 6)
        tips = lambda c, n, w=w, d=d: SKIN if (c - w).dot(d) > .112 else GLOVE
        parts.append(finish("hand" + p, bm, GLOVE, lambda co, p=p: {p + "Hand": 1},
                            voxel=.005, tris=300, jitter=.0008, paint=tips, cuts=[(w + d * .112, d)]))
        bm = bmesh.new()   # cuff
        loft(bm, [(w - d * .035, .033, .034), (w + d * .012, .027, .030)], 8)
        parts.append(finish("cuff" + p, bm, GLOVE, chain([p + "ForeArm", p + "Hand"], .02)))
        # shoe
        f = joint(p + "Foot")
        x = f.x
        bm = bmesh.new()
        loft(bm, [((x, .058, .052), .036, .046), ((x, .015, .062), .050, .060), ((x, -.060, .052), .050, .050),
                  ((x, -.160, .036), .036, .034), ((x, -.245, .030), .004, .004)], 8)
        def shoe_w(co, p=p):
            t = smooth((-.08 - co.y) / .06)
            return mix((p + "Foot", 1 - t + 1e-4), (p + "ToeBase", t))
        parts.append(finish("shoe" + p, bm, SHOE, shoe_w, voxel=.008, tris=170, jitter=.002,
                            paint=lambda c, n: SOLE if c.z < .032 else SHOE, cuts=[((0, 0, .032), (0, 0, 1))]))

    # cargo pants, loose, gathered at the ankle, with side pockets
    bm = bmesh.new()
    loft(bm, [((0, .004, .87), .135, .100), ((0, .004, .94), .156, .112), ((0, .004, 1.015), .146, .100)])
    for s, p in ((1, "Left"), (-1, "Right")):
        h, k, f = joint(p + "UpLeg"), joint(p + "Leg"), joint(p + "Foot")
        loft(bm, [(h + V((-s * .014, 0, .02)), .092, .108), (h.lerp(k, .35), .083, .093), (k, .064, .069),
                  (k.lerp(f, .35), .066, .072), (k.lerp(f, .78), .055, .060), (k.lerp(f, .90), .047, .052),
                  (f + V((0, 0, .005)), .046, .052)])

    def pants_w(co):
        if co.z > .78:
            return shorts_w(co)
        p = side_of(co)
        return chain([p + "UpLeg", p + "Leg"], .08)(co)
    parts.append(finish("pants", bm, PANTS, pants_w, voxel=.010, tris=1000, jitter=.0035))
    for s, p in ((1, "Left"), (-1, "Right")):
        c = joint(p + "UpLeg").lerp(joint(p + "Leg"), .70) + V((s * .082, 0, 0))
        bm = bmesh.new()
        box(bm, c, (.032, .095, .120), .92)
        box(bm, c + V((s * .004, 0, .060)), (.038, .104, .030))
        parts.append(finish("pocket" + p, bm, POCKET, lambda co, p=p: {p + "UpLeg": 1}))

    # head: skull, jaw and chin melted into an angular face
    head_w = lambda co: {"Head": 1}
    bm = bmesh.new()
    loft(bm, [((0, -.030, 1.522), .030, .030), ((0, -.012, 1.545), .062, .068), ((0, -.004, 1.590), .076, .083),
              ((0, .002, 1.640), .084, .094), ((0, .008, 1.700), .086, .100), ((0, .010, 1.745), .072, .084),
              ((0, .010, 1.770), .040, .048)])
    parts.append(finish("head", bm, SKIN, head_w, voxel=.008, tris=420, jitter=.0015))
    bm = bmesh.new()   # nose: a sharp wedge
    nose = [bm.verts.new(c) for c in ((0, -.088, 1.652), (-.019, -.084, 1.603), (.019, -.084, 1.603),
                                      (0, -.113, 1.607), (0, -.075, 1.64))]
    for f in ((0, 1, 3), (0, 3, 2), (1, 2, 3), (0, 4, 1), (0, 2, 4), (1, 4, 2)):
        bm.faces.new([nose[i] for i in f])
    parts.append(finish("nose", bm, SKIN, head_w))
    for s in (1, -1):
        bm = bmesh.new()   # brow ridge, eye and ear
        box(bm, (s * .033, -.087, 1.662 if FEMALE else 1.658), (.042, .016, .007) if FEMALE else (.046, .018, .012), .8)
        parts.append(finish("brow%d" % s, bm, BROW, head_w))
        bm = bmesh.new()
        box(bm, (s * .032, -.089, 1.641), (.025, .008, .015) if FEMALE else (.022, .008, .009))
        parts.append(finish("eye%d" % s, bm, "#2b1c14", head_w))
        bm = bmesh.new()
        loft(bm, [((s * .086, .012, 1.600), .007, .012), ((s * .092, .012, 1.628), .010, .024),
                  ((s * .091, .018, 1.660), .008, .016)], 7)
        parts.append(finish("ear%d" % s, bm, SKIN, head_w))
    bm = bmesh.new()
    box(bm, (0, -.082, 1.575), (.032, .013, .011) if FEMALE else (.040, .012, .007))
    parts.append(finish("mouth", bm, LIP, head_w))

    bm = bmesh.new()   # bandage on the left cheek
    box(bm, (.052, -.076, 1.597), (.026, .010, .013))
    parts.append(finish("bandage", bm, "#e8d3b4", head_w))

    # messy hair: a thick cap plus pointed locks (hidden by the game when a helmet is on)
    bm = bmesh.new()
    loft(bm, [((0, .056, 1.590), .066, .050), ((0, .048, 1.640), .097, .074), ((0, .034, 1.690), .103, .092),
              ((0, .014, 1.730), .103, .112), ((0, .004, 1.772), .090, .106), ((0, -.006, 1.805), .056, .070)])
    hair_parts.append(finish("haircap", bm, HAIR, head_w, voxel=.008, tris=340, jitter=.004))
    locks = [   # root, middle, tip, thickness
        # fringe falling over the forehead
        ((-.050, -.040, 1.775), (-.064, -.100, 1.745), (-.072, -.102, 1.682), .030),
        ((-.020, -.045, 1.785), (-.030, -.108, 1.748), (-.018, -.108, 1.690), .030),
        ((.012, -.045, 1.790), (.014, -.110, 1.755), (.038, -.105, 1.698), .032),
        ((.042, -.040, 1.780), (.060, -.098, 1.746), (.078, -.092, 1.690), .028),
        # sides, down over the ears
        ((.075, -.010, 1.755), (.114, -.030, 1.695), (.100, -.046, 1.620), .030),
        ((-.075, -.010, 1.755), (-.114, -.030, 1.695), (-.100, -.046, 1.620), .030),
        ((.080, .030, 1.750), (.116, .040, 1.675), (.102, .034, 1.602), .032),
        ((-.080, .030, 1.750), (-.116, .040, 1.675), (-.102, .034, 1.602), .032),
        # back
        ((.045, .075, 1.735), (.070, .125, 1.660), (.055, .105, 1.575), .034),
        ((-.045, .075, 1.735), (-.070, .125, 1.660), (-.055, .105, 1.575), .034),
        ((0, .085, 1.740), (.004, .138, 1.665), (-.008, .115, 1.578), .036),
        # tousled top
        ((.010, -.020, 1.790), (.028, -.045, 1.825), (.058, -.080, 1.798), .030),
        ((-.030, .010, 1.790), (-.052, -.005, 1.822), (-.092, -.030, 1.784), .030),
        ((.035, .030, 1.785), (.064, .040, 1.815), (.104, .035, 1.766), .028),
        ((-.005, .045, 1.790), (-.008, .088, 1.810), (-.028, .126, 1.758), .030),
    ]
    for i, (root, mid, tip, thick) in enumerate(locks):
        bm = bmesh.new()
        loft(bm, [(root, thick, thick * .8), (mid, thick * .75, thick * .55), (tip, .003, .003)], 5)
        hair_parts.append(finish("lock%d" % i, bm, HAIR, head_w, jitter=.002))
    if FEMALE:
        for obj in hair_parts:
            bpy.data.objects.remove(obj, do_unlink=True)
        hair_parts = female_hair(head_w)
    heads = ("head", "nose", "brow", "eye", "ear", "mouth", "bandage")
    for obj in [o for o in parts if o.name.startswith(heads)] + hair_parts:
        for v in obj.data.vertices:
            v.co = V((0, 0, 1.50)) + (v.co - V((0, 0, 1.50))) * .90
    return parts, hair_parts


def join(objs, name):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()
    objs[0].name = objs[0].data.name = name
    return objs[0]


def paint_light(meshes):
    """Bake big graphic blocks of light and shadow: one clear lit side, a teal shadow side.
    The light comes from the character's left, so one half of the face and body is in shadow."""
    sun = V((0.86, -0.40, 0.32)).normalized()
    for mesh in meshes:
        me = mesh.data
        attr = me.color_attributes["Col"]
        normals = [p.normal.copy() for p in me.polygons]
        by_edge = {}
        for p in me.polygons:
            for key in p.edge_keys:
                by_edge.setdefault(key, []).append(p.index)
        for _ in range(3):   # average with the neighbors, so shadows make big shapes, not speckles
            normals = [sum((normals[j] for key in p.edge_keys for j in by_edge[key]), V((0, 0, 0))).normalized()
                       for p in me.polygons]
        for poly in me.polygons:
            facing = normals[poly.index].dot(sun)
            for li in poly.loop_indices:
                c = list(attr.data[li].color_srgb)[:3]
                if facing > 0.62:      # brightest: warm
                    k = min(.07, max(c) * .12)
                    c = [c[0] * 1.20 + k, c[1] * 1.22 + k, c[2] * 1.04]
                elif facing < 0.12:    # shadow: deep teal
                    c = [c[0] * .30 + .035, c[1] * .45 + .155, c[2] * .45 + .175]
                attr.data[li].color_srgb = (*[min(1.0, v) for v in c], 1.0)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    parts, hair = build()
    if FEMALE:
        refit(parts + hair)
    meshes = [join(parts, NAME), join(hair, "HideWithHelmet")]

    paint_light(meshes)

    mat = bpy.data.materials.new("Body")   # the game switches vertex colors on for "Body"
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Roughness"].default_value = 0.9
    col = nodes.new("ShaderNodeVertexColor")
    col.layer_name = "Col"
    mat.node_tree.links.new(col.outputs["Color"], bsdf.inputs["Base Color"])

    data = bpy.data.armatures.new("Armature")
    arm = bpy.data.objects.new("Armature", data)
    bpy.context.collection.objects.link(arm)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    for name, (head, tail, _) in BONES.items():
        bone = data.edit_bones.new(name)
        bone.head, bone.tail = (F_HEADS[name], f_tail(name)) if FEMALE else (head, tail)
    for name, (_, _, parent) in BONES.items():
        if parent:
            data.edit_bones[name].parent = data.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")

    for mesh in meshes:
        mesh.data.materials.clear()
        mesh.data.materials.append(mat)
        for poly in mesh.data.polygons:
            poly.material_index = 0
        mesh.parent = arm
        mesh.modifiers.new("Armature", "ARMATURE").object = arm
    bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_animations=False)
    tris = sum(len(p.vertices) - 2 for m in meshes for p in m.data.polygons)
    print("BUILT %s_v2: %d triangles -> %s" % (NAME, tris, OUT))


if __name__ == "__main__":
    main()
