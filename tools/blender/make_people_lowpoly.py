"""All the other people in the flat low-poly style, from the outfit list in make_sheet_people.py.

    blender -b -P tools/blender/make_people_lowpoly.py                  (everyone)
    blender -b -P tools/blender/make_people_lowpoly.py -- vendor_f      (just some)

Writes assets/characters/npc/<name>_v2.glb. Older files are not touched.
Shapes and rig come from make_rider_lowpoly.py. Clothes are modeled on the male skeleton and
refitted for women; skirts are modeled straight onto the skeleton they're for.
"""
import ast
import math
import os
import sys

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_rider_lowpoly as R   # noqa: E402

V = Vector
NPC_DIR = os.path.join(os.path.dirname(R.OUT), "npc")
rider_build, rider_refit = R.build, R.refit
MALE_BONES = dict(R.BONES)


def plate(name, points, color, rule, thick=.008):
    """A flat panel through `points` (in order around its edge), given some thickness."""
    bm = bmesh.new()
    pts = [V(p) for p in points]
    n = (pts[1] - pts[0]).cross(pts[-1] - pts[0]).normalized() * thick / 2
    a, b = [bm.verts.new(p + n) for p in pts], [bm.verts.new(p - n) for p in pts]
    bm.faces.new(a)
    bm.faces.new(b[::-1])
    for i in range(len(pts)):
        j = (i + 1) % len(pts)
        bm.faces.new((a[j], a[i], b[i], b[j]))
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    return R.finish(name, bm, color, rule)


def load_looks():
    src = open(os.path.join(HERE, "make_sheet_people.py"), encoding="utf-8").read()
    env = {"dict": dict}
    for node in ast.parse(src).body:
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") in ("SKIN", "HAIR", "RIDER", "LOOKS"):
            exec(compile(ast.Module([node], []), "looks", "exec"), env)
    looks = env["LOOKS"]
    looks["neneng"] = dict(looks["vendor_f"], apron="#7f9a86", top_col="#c98f6a")   # Tita Neneng
    return looks


LOOKS = load_looks()
WOMEN = ("neneng",)
# grandparents and children (the game shrinks the children and gives them bigger heads)
LOOKS["lola_f"] = dict(top="blouse", top_col="#8f7f9e", trim="#776886", sleeve="short", legs="long_skirt", leg_col="#4e4a55",
                       shoes="sandals", shoe="#5a3d30", skin="#b97d52", hair="low_bun", haircol="#c4c1bd", extras=["glasses"])
LOOKS["lolo_m"] = dict(top="shirt", top_col="#cfc6ae", trim="#b5ab93", sleeve="short", legs="pants", leg_col="#55504a",
                       shoes="sandals", shoe="#4d362a", skin="#a86f47", hair="crop", haircol="#c9c6c2", extras=["collar", "belt"])
LOOKS["kid_m"] = dict(top="vneck", top_col="#3f86c9", trim="#326ca3", sleeve="short", legs="shorts", leg_col="#3d4252",
                      shoes="sandals", shoe="#c9473f", skin="#bd7c52", hair="messy", extras=[])
LOOKS["kid_f"] = dict(top="shirt", top_col="#e8739a", trim="#c75d82", sleeve="short", legs="skirt", leg_col="#4a5b8c",
                      shoes="sandals", shoe="#7a4fa0", skin="#c98a5e", hair="tied_bob", extras=[])


def head_w(co):
    return {"Head": 1}


def loft_part(name, sections, color, rule, count=8, **kw):
    bm = bmesh.new()
    R.loft(bm, sections, count)
    return R.finish(name, bm, color, rule, **kw)


def box_part(name, center, size, color, rule, taper=1.0):
    bm = bmesh.new()
    R.box(bm, center, size, taper)
    return R.finish(name, bm, color, rule)


def leg_w(co):
    if co.z > .78:
        return R.shorts_w(co)
    p = R.side_of(co)
    return R.chain([p + "UpLeg", p + "Leg"], .08)(co)


def skirt(female, long, color):
    """Built in the final skeleton's space (refitting would squash it around each leg)."""
    waist, knee = (1.045, .485) if female else (1.09, .51)
    hem = .21 if long else knee + .02
    bm = bmesh.new()
    rings = []
    for z, rx, ry in ((waist, .115, .092), (waist - .10, .158, .118), ((waist - .10 + hem) / 2, .170, .132),
                      (hem, .205 if long else .180, .160 if long else .142)):
        rings.append([bm.verts.new((rx * math.cos(2 * math.pi * k / 16), ry * math.sin(2 * math.pi * k / 16), z))
                      for k in range(16)])
    for a, b in zip(rings, rings[1:]):
        for k in range(16):
            bm.faces.new((a[k], a[(k + 1) % 16], b[(k + 1) % 16], b[k]))
    bm.faces.new(rings[0])
    bm.faces.new(rings[-1][::-1])
    bmesh.ops.triangulate(bm, faces=bm.faces[:])

    def weights(co):
        if co.z > waist - .09:
            return {"Hips": 1}
        drop = R.smooth((waist - .09 - co.z) / .28) * .92
        left = R.smooth(.5 + co.x / .16)
        low = R.smooth((knee + .07 - co.z) / .16)
        return R.mix(("Hips", 1 - drop + 1e-4), ("LeftUpLeg", drop * left * (1 - low)),
                     ("RightUpLeg", drop * (1 - left) * (1 - low)), ("LeftLeg", drop * left * low),
                     ("RightLeg", drop * (1 - left) * low))
    obj = R.finish("skirt", bm, color, weights, jitter=.004)
    obj["fitted"] = True
    return obj


def build():
    L = LOOKS[CURRENT]
    female = R.FEMALE
    skin, top, trim = L["skin"], L["top_col"], L["trim"]
    extras = L.get("extras", [])
    parts, old_hair = rider_build()
    keep = ("head", "nose", "brow", "eye", "ear", "mouth", "neck")
    for obj in [o for o in parts if not o.name.startswith(keep)] + old_hair:
        if obj in parts:
            parts.remove(obj)
        bpy.data.objects.remove(obj, do_unlink=True)
    J = R.joint
    add = parts.append

    # --- top ---
    kind, long_sleeve = L["top"], L["sleeve"] == "long"
    puffy = 1.08 if kind in ("jacket", "hoodie", "sweater") else 1.0
    bm = bmesh.new()
    R.loft(bm, [(c, rx * puffy, ry * puffy) for c, rx, ry in (
        ((0, .004, .985), .150, .108), ((0, .004, 1.09), .124, .094), ((0, 0, 1.17), .154, .106),
        ((0, -.004, 1.30), .182, .120), ((0, .002, 1.385), .198, .103))] + [((0, .006, 1.462), .092, .078)])
    for s, p in ((1, "Left"), (-1, "Right")):
        a, e, w = J(p + "Arm"), J(p + "ForeArm"), J(p + "Hand")
        rings = [(a + V((-s * .062, 0, -.060)), .054 * puffy, .064 * puffy),
                 (a + V((-s * .012, 0, -.038)), .052 * puffy, .062 * puffy)]
        if long_sleeve:
            rings += [(e, .043, .046), (e.lerp(w, .50), .040, .042), (e.lerp(w, .93), .031, .032)]
        else:
            rings += [(a.lerp(e, .55), .047, .049)]
        R.loft(bm, rings)

    def top_paint(c, n):
        if kind in ("vneck", "blouse", "shirt") and c.y < -.03 and c.z > 1.365 and abs(c.x) < (c.z - 1.365) * .66:
            return skin
        if "stripe" in extras and 1.245 < c.z < 1.285 and abs(c.x) < .20:
            return L.get("stripe_col", "#d9dee0")
        if kind == "sweater" and 1.20 < c.z < 1.245 and abs(c.x) < .20:
            return L.get("stripe_col", trim)
        return trim if c.z < 1.025 and abs(c.x) < .2 else top

    def top_w(co):
        p = R.side_of(co)
        a, e = J(p + "Arm"), J(p + "ForeArm")
        if (co - a).dot((e - a).normalized()) > .11 and abs(co.x) > .19:
            return R.chain([p + "Arm", p + "ForeArm"], .06)(co)
        return R.shirt_w(co)
    shirt = R.finish("top", bm, top, top_w, voxel=.011, tris=800, jitter=.002, paint=top_paint,
                     cuts=[((0, 0, z), (0, 0, 1)) for z in (1.025, 1.20, 1.245, 1.285)] +
                     [((0, 0, 1.365), (1, 0, -.66)), ((0, 0, 1.365), (1, 0, .66))])
    add(shirt)
    tree = BVHTree.FromObject(shirt, bpy.context.evaluated_depsgraph_get())

    def front(x, z, lift=.006):
        hit = tree.ray_cast(V((x, -1, z)), V((0, 1, 0)))[0]
        return V((x, (hit.y if hit else -.11) - lift, z))

    def strip(name, points, width, color, lift=.006):
        add(loft_part(name, [(front(x, z, lift), width, .006) for x, z in points], color, R.shirt_w, 6))

    if kind in ("jacket", "hoodie") or "hand_zip" in extras:
        strip("zip", [(0, z) for z in (1.04, 1.12, 1.20, 1.28, 1.36, 1.42)], .005, trim, .003)
    if kind in ("hoodie",) or "hood" in extras:
        add(loft_part("hood", [((0, .085, 1.465), .070, .028), ((0, .128, 1.420), .108, .050),
                               ((0, .120, 1.340), .076, .038), ((0, .100, 1.300), .018, .012)], top, R.spine_w))
    if "collar" in extras or kind == "jacket":
        for s in (1, -1):
            add(plate("collar%d" % s, [(s * .004, -.080, 1.452), (s * .070, -.062, 1.468), (s * .066, -.100, 1.420)],
                        trim, R.spine_w, .008))
    if "pockets" in extras:
        for s in (1, -1):
            add(box_part("chestpocket%d" % s, front(s * .082, 1.285, .002), (.065, .014, .060), trim, R.shirt_w))
    if "badge" in extras:
        add(box_part("badge", front(.080, 1.335, .006), (.026, .008, .030), "#e0b94a", R.shirt_w, .6))
    if "patch" in extras or "patches" in extras:
        a, e = J("RightArm"), J("RightForeArm")
        add(box_part("patch", a.lerp(e, .35) + V((-.052, -.012, -.014)), (.016, .042, .044), "#d9b24c",
                     lambda co: {"RightArm": 1}))
    if "lanyard" in extras:
        for s in (1, -1):
            strip("lanyard%d" % s, [(s * .060, 1.41), (s * .034, 1.31), (s * .006, 1.21)], .006, "#2f5fae")
        add(box_part("idcard", front(0, 1.175, .008), (.045, .008, .060), "#eef0f2", R.shirt_w))
    if "straps" in extras or "backpack" in extras:
        for s in (1, -1):
            strip("strap%d" % s, [(s * (.108 - .014 * (z > 1.38)), z) for z in (1.08, 1.17, 1.26, 1.34, 1.43)], .016,
                  L.get("bag", "#2b2a2e"), .007)

    # --- legs, then shoes ---
    legs, leg_col = L["legs"], L["leg_col"]
    wide = 1.18 if legs == "wide_jeans" else 1.0
    bottom = {"pants": 1.0, "cargo": 1.0, "wide_jeans": 1.0, "capri": .62, "shorts": -.06, "cargo_shorts": -.04}
    sandals, boots = L["shoes"] == "sandals", L["shoes"] == "boots"
    if legs in bottom:
        bm = bmesh.new()
        R.loft(bm, [((0, .004, .87), .135, .100), ((0, .004, .94), .152, .110), ((0, .004, 1.015), .142, .098)])
        for s, p in ((1, "Left"), (-1, "Right")):
            h, k, f = J(p + "UpLeg"), J(p + "Leg"), J(p + "Foot")
            rings = [(h + V((-s * .014, 0, .02)), .083, .093), (h.lerp(k, .35), .078 * wide, .088 * wide)]
            reach = bottom[legs]
            if reach < 0:      # shorts end above the knee
                rings.append((h.lerp(k, .96 + reach), .068, .074))
            else:
                rings.append((k, .060 * wide, .066 * wide))
                rings.append((k.lerp(f, min(reach, .40)), .060 * wide, .066 * wide))
                if reach > .5:
                    rings.append((k.lerp(f, min(reach, .90)), .042 if wide == 1 else .072, .046 if wide == 1 else .076))
                if reach >= 1:
                    rings.append((f + V((0, 0, .005)), .034 if wide == 1 else .068, .037 if wide == 1 else .072))
            R.loft(bm, rings)
        add(R.finish("pants", bm, leg_col, leg_w, voxel=.010, tris=700, jitter=.002))
        if legs.startswith("cargo"):
            for s, p in ((1, "Left"), (-1, "Right")):
                c = J(p + "UpLeg").lerp(J(p + "Leg"), .68) + V((s * .074, 0, 0))
                add(box_part("pocket" + p, c, (.032, .092, .110), leg_col, lambda co, p=p: {p + "UpLeg": 1}, .92))
    for s, p in ((1, "Left"), (-1, "Right")):
        k, f = J(p + "Leg"), J(p + "Foot")
        x = f.x
        if legs not in bottom or bottom[legs] < 1:   # bare shin
            start = {"long_skirt": .55, "skirt": .02, "capri": .55}.get(legs, -.12)
            top_pt = k.lerp(f, start)
            paint = (lambda c, n: "#ece8df" if c.z < .17 else skin) if "socks" in extras else None
            add(loft_part("shin" + p, [(top_pt, .042, .046), (k.lerp(f, max(.30, start + .12)), .045, .052),
                                       (k.lerp(f, .92), .026, .029), (f + V((0, 0, -.01)), .030, .034)],
                          skin, R.chain([p + "UpLeg", p + "Leg", p + "Foot"], .05), voxel=.008, tris=150,
                          paint=paint, cuts=[((0, 0, .17), (0, 0, 1))] if paint else ()))

        def foot_w(co, p=p):
            t = R.smooth((-.08 - co.y) / .06)
            return R.mix((p + "Foot", 1 - t + 1e-4), (p + "ToeBase", t))
        if sandals:
            add(loft_part("foot" + p, [((x, .040, .048), .030, .030), ((x, -.030, .048), .040, .028),
                                       ((x, -.120, .036), .040, .018), ((x, -.180, .028), .018, .012)], skin, foot_w))
            add(loft_part("sole" + p, [((x, .062, .012), .032, .012), ((x, -.060, .012), .050, .012),
                                       ((x, -.200, .012), .018, .010)], L["shoe"], foot_w))
            add(box_part("sandalstrap" + p, (x, -.090, .056), (.094, .022, .014), L["shoe"], foot_w, .8))
        else:
            sole = L.get("sole", L["shoe"])
            add(loft_part("shoe" + p, [((x, .058, .052), .036, .046), ((x, .015, .062), .050, .060),
                                       ((x, -.060, .052), .050, .050), ((x, -.160, .036), .036, .034),
                                       ((x, -.235, .030), .006, .006)], L["shoe"], foot_w, voxel=.008, tris=150,
                          paint=lambda c, n: sole if c.z < .030 else L["shoe"], cuts=[((0, 0, .030), (0, 0, 1))]))
            if boots:
                add(loft_part("bootcuff" + p, [(f + V((0, 0, -.01)), .046, .052), (f + V((0, 0, .11)), .052, .056)],
                              L["shoe"], R.chain([p + "Leg", p + "Foot"], .04)))

    # --- arms and hands ---
    gloves = "gloves" in extras
    for s, p in ((1, "Left"), (-1, "Right")):
        a, e, w, tip = J(p + "Arm"), J(p + "ForeArm"), J(p + "Hand"), V(R.BONES[p + "Hand"][1])
        d = (tip - w).normalized()
        if not long_sleeve:
            add(loft_part("arm" + p, [(a.lerp(e, .42), .036, .036), (e, .027, .029), (e.lerp(w, .28), .034, .033),
                                      (w + d * .012, .020, .017)], skin, R.chain([p + "Arm", p + "ForeArm", p + "Hand"], .05),
                          voxel=.007, tris=150))
        bm = bmesh.new()
        R.loft(bm, [(w, .019, .022), (w + d * .045, .018, .040), (w + d * .082, .016, .036)], 8)
        for i, y in enumerate((-.027, -.009, .009, .027)):
            base = w + d * .078 + V((0, y, 0))
            R.loft(bm, [(base, .010, .010), (base + d * .045 + V((-s * .008, 0, 0)), .008, .008)], 6)
        R.loft(bm, [(w + d * .025 + V((0, -.030, 0)), .013, .013), (w + d * .078 + V((-s * .010, -.052, 0)), .009, .009)], 6)
        add(R.finish("hand" + p, bm, "#2c2b30" if gloves else skin, lambda co, p=p: {p + "Hand": 1},
                     voxel=.005, tris=190))

    # --- belts, apron, bags, small things ---
    if "belt" in extras or "duty_belt" in extras:
        duty = "duty_belt" in extras
        add(loft_part("belt", [((0, .004, .985), .160, .118), ((0, .004, 1.028 if duty else 1.015), .150, .110)],
                      "#25242a" if duty else "#4a3a30", R.shorts_w, 10))
        if duty:
            for s in (1, -1):
                add(box_part("pouch%d" % s, (s * .125, -.095, .975), (.055, .040, .075), "#25242a", R.shorts_w, .85))
    if "apron" in extras:
        add(loft_part("apronbib", [((0, -.114, 1.02), .092, .008), ((0, -.124, 1.17), .082, .008),
                                   ((0, -.126, 1.28), .060, .008)], L["apron"], R.shirt_w, 4))
        add(loft_part("apronskirt", [((0, -.150, .66), .170, .009), ((0, -.142, .84), .152, .009),
                                     ((0, -.126, 1.025), .125, .009)], L["apron"], R.shorts_w, 4))
    bag = L.get("bag", "#2b2a2e")
    if "backpack" in extras:
        for name, c, size in (("pack", (0, .180, 1.225), (.235, .125, .320)), ("packpocket", (0, .252, 1.155), (.165, .042, .140))):
            add(box_part(name, c, size, bag, R.spine_w, .88))
    if "sling_bag" in extras:
        for name, points in (("slingF", ((.130, 1.435), (.070, 1.31), (-.030, 1.18), (-.125, 1.06))),):
            strip(name, points, .013, bag, .012)
        add(box_part("slingbag", (-.195, -.030, .950), (.060, .120, .130), bag, R.shorts_w, .86))
    if "shoulder_bag" in extras or "tote" in extras:
        size = (.070, .220, .230) if "tote" in extras else (.070, .180, .150)
        add(box_part("sidebag", (.205, .004, 1.02), size, bag, R.spine_w, .82))
        strip("sidestrap", ((.165, 1.10), (.140, 1.25), (.110, 1.41)), .010, bag, .010)
    if "watch" in extras:
        e, w = J("LeftForeArm"), J("LeftHand")
        add(loft_part("watch", [(e.lerp(w, .86), .033 if long_sleeve else .028, .033 if long_sleeve else .027),
                                (e.lerp(w, .93), .031 if long_sleeve else .027, .031 if long_sleeve else .025)],
                      "#d6b25a", lambda co: {"LeftForeArm": 1}))

    # --- head things (modeled full size, then shrunk like the head) ---
    face, top_of_head = [], []
    hair_col = L.get("haircol", "#2a1d18")
    style, hat = L.get("hair", "crop"), L.get("hat")
    if "glasses" in extras:
        for s in (1, -1):
            for name, c, size in (("gt", (s * .033, -.096, 1.652), (.050, .006, .006)), ("gb", (s * .033, -.096, 1.628), (.050, .006, .006)),
                                  ("gs", (s * .058, -.094, 1.640), (.006, .006, .028)), ("gi", (s * .010, -.096, 1.640), (.006, .006, .028)),
                                  ("ga", (s * .076, -.045, 1.648), (.006, .095, .006))):
                face.append(box_part(name + str(s), c, size, "#232024", head_w))
    if L.get("mole"):
        face.append(box_part("mole", (-.040, -.083, 1.578), (.007, .006, .007), "#4a2c20", head_w))
    if L.get("grin"):
        face.append(box_part("grin", (0, -.088, 1.576), (.046, .006, .011), "#f4efe6", head_w))
    cap_rings = [((0, .052, 1.600), .062, .046), ((0, .044, 1.645), .090, .070), ((0, .028, 1.692), .094, .092),
                 ((0, .012, 1.735), .093, .108), ((0, .004, 1.772), .078, .096), ((0, .000, 1.795), .044, .060)]
    if hat:
        cap_rings = cap_rings[:4]
    top_of_head.append(loft_part("haircap", cap_rings, hair_col, head_w, 12, voxel=.008, tris=260, jitter=.002))

    def lock(i, root, mid, tip, thick):
        top_of_head.append(loft_part("lock%d" % i, [(root, thick, thick * .7), (mid, thick * .75, thick * .5),
                                                    (tip, .003, .003)], hair_col, head_w, 5))
    if style == "messy" and not hat:
        for i, (x, y) in enumerate(((-.055, -.075), (-.022, -.085), (.015, -.088), (.050, -.078))):
            lock(i, (x * .8, y + .045, 1.785), (x * 1.2, y - .022, 1.752), (x * 1.5, y - .018, 1.695), .028)
        for s in (1, -1):
            lock(4 + s, (s * .075, 0, 1.755), (s * .110, -.020, 1.700), (s * .100, -.030, 1.635), .028)
            lock(8 + s, (s * .030, .030, 1.790), (s * .060, .050, 1.822), (s * .105, .060, 1.790), .028)
    elif style in ("tied_bob", "short_bob"):
        for s in (1, -1):
            lock(2 + s, (s * .080, -.010, 1.740), (s * .112, -.020, 1.640), (s * .085, -.045, 1.520), .030)
            lock(6 + s, (s * .060, .060, 1.720), (s * .095, .090, 1.620), (s * .060, .085, 1.515), .036)
            lock(10 + s, (s * .004, -.050, 1.790), (s * .060, -.100, 1.745), (s * .092, -.062, 1.665), .026)
        lock(20, (0, .080, 1.715), (0, .125, 1.615), (0, .095, 1.520), .042)
    elif style in ("low_bun", "bun"):
        top_of_head.append(loft_part("bun", [((0, .075, 1.600), .030, .028), ((0, .120, 1.610), .056, .050),
                                             ((0, .142, 1.628), .032, .030)], hair_col, head_w, 9))
        for s in (1, -1):
            lock(2 + s, (s * .004, -.062, 1.792), (s * .066, -.095, 1.752), (s * .092, -.048, 1.665), .024)
    elif style == "fringe":
        for i, x in enumerate((-.050, -.018, .016, .048)):
            lock(i, (x * .7, -.030, 1.795), (x, -.100, 1.755), (x * 1.1, -.104, 1.700), .030)
    hat_col = L.get("hatcol", "#333333")
    if hat == "cap":
        top_of_head.append(loft_part("cap", [((0, .008, 1.712), .099, .113), ((0, .006, 1.750), .096, .108),
                                             ((0, .006, 1.785), .072, .082), ((0, .006, 1.802), .028, .034)], hat_col, head_w, 10))
        top_of_head.append(loft_part("brim", [((0, -.070, 1.720), .082, .008), ((0, -.130, 1.712), .070, .006),
                                              ((0, -.168, 1.704), .038, .005)], hat_col, head_w))
    elif hat == "straw":
        bm = bmesh.new()
        rings = [[bm.verts.new((r * math.cos(2 * math.pi * k / 12), .008 + r * math.sin(2 * math.pi * k / 12), z))
                  for k in range(12)] for r, z in ((.205, 1.705), (.110, 1.735), (.094, 1.800), (.040, 1.822))]
        for a, b in zip(rings, rings[1:]):
            for k in range(12):
                bm.faces.new((a[k], a[(k + 1) % 12], b[(k + 1) % 12], b[k]))
        bm.faces.new(rings[0][::-1])
        bm.faces.new(rings[-1])
        top_of_head.append(R.finish("strawhat", bm, hat_col, head_w))
    elif hat == "kerchief":
        top_of_head.append(loft_part("kerchief", [((0, .030, 1.690), .102, .104), ((0, .018, 1.750), .100, .114),
                                                  ((0, .012, 1.795), .066, .082), ((0, .012, 1.812), .022, .028)],
                                     hat_col, head_w, 10))
        top_of_head.append(loft_part("knot", [((0, .115, 1.690), .034, .018), ((0, .150, 1.640), .006, .006)], hat_col, head_w, 6))
    for obj in face + top_of_head:
        for v in obj.data.vertices:
            v.co = V((0, 0, 1.50)) + (v.co - V((0, 0, 1.50))) * .90
    parts += face
    if legs in ("skirt", "long_skirt"):
        parts.append(skirt(female, legs == "long_skirt", leg_col))
    return parts, top_of_head


R.build = build
R.refit = lambda objs: rider_refit([o for o in objs if not o.get("fitted")])
names = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [n for n in LOOKS if not n.startswith("rider_") and n != "nanay"]
for CURRENT in names:
    look = LOOKS[CURRENT]
    R.BONES.update(MALE_BONES)
    R.FEMALE = CURRENT.endswith("_f") or CURRENT in WOMEN
    R.NAME = CURRENT
    R.OUT = os.path.join(NPC_DIR, CURRENT + "_v2.glb")
    R.SKIN, R.HAIR = look["skin"], look.get("haircol", "#2a1d18")
    R.BROW = R.HAIR
    R.main()
