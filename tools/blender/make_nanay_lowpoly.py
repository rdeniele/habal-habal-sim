"""Nanay in the same flat low-poly style as the riders: mauve blouse, long pleated skirt, sandals,
shoulder bag, watch and low bun.

    blender -b -P tools/blender/make_nanay_lowpoly.py

Writes assets/characters/npc/nanay_v2.glb (the older nanay.glb is not touched).
The head comes from make_rider_lowpoly.py; the body is modeled straight onto her skeleton.
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_rider_lowpoly as R   # noqa: E402

V = Vector
BLOUSE, TRIM, SKIRT = "#a8625f", "#7a4446", "#55494f"
SANDAL, BAG, GREY = "#60402f", "#59423a", "#9b928c"

R.FEMALE, R.NAME, R.SKIN = True, "nanay", "#c4875c"
R.OUT = os.path.join(os.path.dirname(R.OUT), "npc", "nanay_v2.glb")
rider_build, rider_refit = R.build, R.refit


def spine_w(co):
    keys = [(.95, "Hips"), (1.05, "Spine02"), (1.19, "Spine01"), (1.29, "Spine")]
    if co.z <= keys[0][0]:
        return {"Hips": 1}
    for (z0, a), (z1, b) in zip(keys, keys[1:]):
        if co.z <= z1:
            t = R.smooth((co.z - z0) / (z1 - z0))
            return R.mix((a, 1 - t), (b, t))
    return {"Spine": 1}


def blouse_w(co):
    p = R.side_of(co)
    edge = R.smooth((abs(co.x) - .11) / .08) * R.smooth((co.z - 1.15) / .10)
    if edge <= 0:
        return spine_w(co)
    return R.mix(*[(n, w * (1 - edge)) for n, w in spine_w(co).items()], (p + "Arm", edge * .8),
                 (p + "Shoulder", edge * .2))


def skirt_w(co):
    """Hips at the top, easing into thighs and shins, so it drapes when she sits."""
    if co.z > .95:
        return spine_w(co)
    drop = R.smooth((.95 - co.z) / .28) * .92
    left = R.smooth(.5 + co.x / .16)
    low = R.smooth((.55 - co.z) / .16)
    return R.mix(("Hips", 1 - drop + 1e-4), ("LeftUpLeg", drop * left * (1 - low)),
                 ("RightUpLeg", drop * (1 - left) * (1 - low)), ("LeftLeg", drop * left * low),
                 ("RightLeg", drop * (1 - left) * low))


def skirt():
    bm = bmesh.new()
    rings = []
    for z, rx, ry, fold in ((1.045, .112, .088, 0), (.945, .146, .108, .03), (.76, .162, .126, .07),
                            (.50, .176, .140, .09), (.205, .205, .162, .12)):
        rings.append([bm.verts.new((rx * (1 - fold * (k % 2)) * math.cos(a), ry * (1 - fold * (k % 2)) * math.sin(a), z))
                      for k, a in ((k, 2 * math.pi * k / 20) for k in range(20))])
    for a, b in zip(rings, rings[1:]):
        for k in range(20):
            bm.faces.new((a[k], a[(k + 1) % 20], b[(k + 1) % 20], b[k]))
    bm.faces.new(rings[0])
    bm.faces.new(rings[-1][::-1])
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    return R.finish("skirt", bm, SKIRT, skirt_w, jitter=.006)


def build():
    parts, hair = rider_build()
    keep = ("head", "nose", "brow", "eye", "ear", "mouth", "neck")
    for obj in [o for o in parts if not o.name.startswith(keep)] + hair:
        if obj in parts:
            parts.remove(obj)
        bpy.data.objects.remove(obj, do_unlink=True)
    head_w = lambda co: {"Head": 1}
    # her face and neck move onto her skeleton; the rest is already modeled there
    rider_refit(parts)
    R.refit = lambda objs: None
    R.BONES.update({n: (R.F_HEADS[n], tuple(R.f_tail(n)), R.BONES[n][2]) for n in list(R.BONES)})
    joint = R.joint

    # blouse with short sleeves, V-neck and a flared hem
    bm = bmesh.new()
    R.loft(bm, [((0, .004, .945), .176, .138), ((0, .004, 1.05), .112, .088), ((0, 0, 1.16), .134, .098),
                ((0, -.006, 1.235), .152, .118), ((0, .002, 1.305), .160, .095), ((0, .006, 1.378), .074, .064)])
    for s, p in ((1, "Left"), (-1, "Right")):
        a, e = joint(p + "Arm"), joint(p + "ForeArm")
        R.loft(bm, [(a + V((-s * .050, 0, -.045)), .046, .054), (a + V((-s * .008, 0, -.028)), .046, .054),
                    (a.lerp(e, .55), .040, .042)])

    def blouse_paint(c, n):
        if c.y < -.02 and c.z > 1.275 and abs(c.x) < (c.z - 1.275) * .62:
            return R.SKIN
        return TRIM if c.z < .975 else BLOUSE
    blouse = R.finish("blouse", bm, BLOUSE, blouse_w, voxel=.010, tris=900, jitter=.002, paint=blouse_paint,
                      cuts=[((0, 0, 1.275), (1, 0, -.62)), ((0, 0, 1.275), (1, 0, .62)), ((0, 0, .975), (0, 0, 1))])
    parts.append(blouse)
    for i, z in enumerate((1.235, 1.17, 1.105)):   # buttons
        bm = bmesh.new()
        R.box(bm, (0, -.120 + (1.235 - z) * .22, z), (.012, .012, .012))
        parts.append(R.finish("button%d" % i, bm, TRIM, spine_w))
    parts.append(skirt())

    for s, p in ((1, "Left"), (-1, "Right")):
        a, e, w, tip = joint(p + "Arm"), joint(p + "ForeArm"), joint(p + "Hand"), V(R.BONES[p + "Hand"][1])
        d = (tip - w).normalized()
        bm = bmesh.new()
        R.loft(bm, [(a.lerp(e, .40), .034, .034), (a.lerp(e, .75), .031, .032), (e, .025, .027),
                    (e.lerp(w, .25), .031, .030), (e.lerp(w, .70), .022, .021), (w + d * .012, .018, .015)], 8)
        parts.append(R.finish("arm" + p, bm, R.SKIN, R.chain([p + "Arm", p + "ForeArm", p + "Hand"], .045),
                              voxel=.007, tris=160, jitter=.001))
        bm = bmesh.new()   # hand
        R.loft(bm, [(w, .017, .020), (w + d * .040, .016, .035), (w + d * .075, .014, .032)], 8)
        for i, y in enumerate((-.024, -.008, .008, .024)):
            base = w + d * .070 + V((0, y, 0))
            R.loft(bm, [(base, .009, .009), (base + d * .038 + V((-s * .006, 0, 0)), .007, .007)], 6)
        R.loft(bm, [(w + d * .022 + V((0, -.026, 0)), .012, .012), (w + d * .070 + V((-s * .008, -.046, 0)), .008, .008)], 6)
        parts.append(R.finish("hand" + p, bm, R.SKIN, lambda co, p=p: {p + "Hand": 1}, voxel=.005, tris=180))

        knee, ankle = joint(p + "Leg"), joint(p + "Foot")
        bm = bmesh.new()   # lower shin (the skirt covers the rest; a knee would poke through it)
        R.loft(bm, [(knee.lerp(ankle, .55), .036, .040),
                    (knee.lerp(ankle, .92), .024, .027), (ankle + V((0, 0, -.01)), .028, .032)], 8)
        parts.append(R.finish("shin" + p, bm, R.SKIN, R.chain([p + "Leg", p + "Foot"], .04), voxel=.007, tris=110))
        x = ankle.x
        foot_w = lambda co, p=p: {p + "ToeBase": 1} if co.y < -.12 else {p + "Foot": 1}
        bm = bmesh.new()   # foot
        R.loft(bm, [((x, .040, .045), .028, .028), ((x, -.020, .048), .038, .028), ((x, -.100, .036), .040, .020),
                    ((x, -.160, .028), .020, .012)], 8)
        parts.append(R.finish("foot" + p, bm, R.SKIN, foot_w, voxel=.006, tris=90))
        bm = bmesh.new()   # sandal: sole and two straps
        R.loft(bm, [((x, .058, .012), .030, .012), ((x, -.040, .012), .048, .012), ((x, -.140, .012), .044, .012),
                    ((x, -.182, .012), .016, .010)], 8)
        R.box(bm, (x, -.092, .055), (.094, .022, .014), .8)
        R.box(bm, (x, .004, .074), (.088, .020, .014), .8)
        parts.append(R.finish("sandal" + p, bm, SANDAL, foot_w))

    # watch on the left wrist
    e, w = joint("LeftForeArm"), joint("LeftHand")
    bm = bmesh.new()
    R.loft(bm, [(e.lerp(w, .86), .026, .025), (e.lerp(w, .93), .025, .023)], 8)
    parts.append(R.finish("watch", bm, "#2b2528", lambda co: {"LeftForeArm": 1}))

    # shoulder bag on the left hip, strap over the shoulder
    bm = bmesh.new()
    R.box(bm, (.188, .004, 1.005), (.072, .185, .150), .82)
    bmesh.ops.bevel(bm, geom=bm.edges[:], offset=.014, segments=1, affect="EDGES")
    parts.append(R.finish("bag", bm, BAG, lambda co: {"Spine02": 1}))
    for name, points in (("strapF", ((.185, -.060, 1.07), (.160, -.100, 1.19), (.112, -.102, 1.30), (.100, -.045, 1.372))),
                         ("strapT", ((.100, -.045, 1.372), (.100, .040, 1.372))),
                         ("strapB", ((.100, .040, 1.372), (.130, .100, 1.28), (.170, .095, 1.14), (.185, .060, 1.07)))):
        bm = bmesh.new()
        R.loft(bm, [(pt, .012, .007) for pt in points], 6)
        parts.append(R.finish(name, bm, "#3f2e29", blouse_w))

    # hair: center-parted, pulled into a low bun with a few grey strands
    c = R.V(R.F_HEADS["Head"]) + V((0, .004, .13))
    def at(x, y, z):
        return c + V((x, y, z))
    hair = []
    bm = bmesh.new()
    R.loft(bm, [(at(0, .052, -.075), .052, .040), (at(0, .040, -.025), .082, .064), (at(0, .028, .022), .088, .084),
                (at(0, .012, .060), .084, .095), (at(0, .004, .090), .068, .084), (at(0, -.002, .108), .036, .048)])
    hair.append(R.finish("haircap", bm, R.HAIR, head_w, voxel=.008, tris=340, jitter=.0015))
    bm = bmesh.new()
    R.loft(bm, [(at(0, .075, -.070), .030, .026), (at(0, .115, -.058), .054, .048), (at(0, .135, -.040), .036, .032)], 9)
    hair.append(R.finish("bun", bm, R.HAIR, head_w, voxel=.007, tris=170, jitter=.003))
    for i, (root, mid, tip, thick, color) in enumerate((
            (at(.004, -.060, .098), at(.060, -.088, .060), at(.086, -.050, -.015), .024, R.HAIR),
            (at(-.004, -.060, .098), at(-.060, -.088, .060), at(-.086, -.050, -.015), .024, R.HAIR),
            (at(.012, -.055, .106), at(.070, -.060, .076), at(.090, .020, .020), .006, GREY),
            (at(-.020, -.040, .108), at(-.075, -.020, .076), at(-.084, .060, .000), .005, GREY),
            (at(.080, -.030, .005), at(.092, -.042, -.050), at(.074, -.058, -.105), .010, R.HAIR),
            (at(-.080, -.030, .005), at(-.092, -.042, -.050), at(-.074, -.058, -.105), .010, R.HAIR))):
        bm = bmesh.new()
        R.loft(bm, [(root, thick, thick * .6), (mid, thick * .75, thick * .45), (tip, .003, .003)], 5)
        hair.append(R.finish("lock%d" % i, bm, color, head_w))
    return parts, hair


R.build = build
R.main()
