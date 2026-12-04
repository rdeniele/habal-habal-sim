"""The characters on the character sheet, built entirely in code: the female player rider,
Nanay, and the male + female vendor, enforcer, customer, pedestrian and fellow rider.
(The male player rider keeps its own model.)

    blender -b -P tools/blender/make_sheet_people.py                   (all 12)
    blender -b -P tools/blender/make_sheet_people.py -- nanay          (just some)

Rig: the same bone names as the male rider, so every game animation and the ragdoll work.
Weights are made joint by joint (smooth bend at shoulders, elbows, hips, knees, ankles).
Each model has two materials only (vertex colors + a painted face) to stay cheap to draw.
A second mesh called "HideWithHelmet" holds what a worn helmet would poke through.

Conventions: Blender Z up, faces -Y, the character's left is +X, feet on z = 0, A-pose.
"""
import bpy
import math
import os
import sys

import numpy as np
from mathutils import Vector, noise
from mathutils.bvhtree import BVHTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shapes import Part, loft, sweep, catmull, rrect, circle, rbox, tube, se, srgb_to_linear, TAU   # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
CHAR_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "assets", "characters"))
ARM_OUT = math.radians(30.0)   # A-pose: arms this far from hanging straight down

SKIN = "#c98a5e"
HAIR = "#2a1f1c"


def V(*a):
    return Vector(a)


def clamp01(t):
    return max(0.0, min(1.0, t))


def smooth(t):
    t = clamp01(t)
    return t * t * (3 - 2 * t)


def shade(hexc, k):
    h = hexc.lstrip("#")
    return "#" + "".join("%02x" % max(0, min(255, int(int(h[i:i + 2], 16) * k))) for i in (0, 2, 4))


def M(hexc):
    """A material per color while modeling (turned into vertex colors at the end)."""
    if hexc not in bpy.data.materials:
        bpy.data.materials.new(hexc)
    return hexc


# =======================================================================================
# Who everyone is (colors picked from the sheet)
# =======================================================================================

RIDER = dict(top="jacket", top_col="#536238", trim="#2f3328", sleeve="long", legs="cargo", leg_col="#403d3e",
             shoes="sneakers", shoe="#8f847a", sole="#e9e2d6", skin=SKIN, extras=["rider", "backpack", "gloves", "flag"],
             bag="#434a30")

LOOKS = {
    "rider_female": dict(RIDER, hair="rider_bun"),
    "nanay": dict(top="blouse", top_col="#9c6663", trim="#855451", sleeve="short", legs="long_skirt", leg_col="#454043",
                  shoes="sandals", shoe="#4f342a", skin="#c4875c", hair="low_bun", extras=["shoulder_bag", "watch"],
                  bag="#42322d", mature=True),
    "vendor_m": dict(top="shirt", top_col="#a49a91", trim="#8a8078", sleeve="short", legs="pants", leg_col="#474347",
                     shoes="sandals", shoe="#6d4530", skin="#bd7c52", hair="crop", hat="cap", hatcol="#454850",
                     extras=["collar", "apron"], apron="#4b484c"),
    "vendor_f": dict(top="shirt", top_col="#b49c8c", trim="#9b8476", sleeve="short", legs="capri", leg_col="#4a4346",
                     shoes="sandals", shoe="#6d4530", skin=SKIN, hair="low_bun", hat="kerchief", hatcol="#a98676",
                     extras=["apron"], apron="#b39a82"),
    "enforcer_m": dict(top="shirt", top_col="#74839b", trim="#5c6a82", sleeve="short", legs="pants", leg_col="#353c4c",
                       shoes="boots", shoe="#222125", skin="#bd7c52", hair="crop", hat="cap", hatcol="#303a52",
                       extras=["collar", "pockets", "duty_belt", "badge", "patches"]),
    "enforcer_f": dict(top="shirt", top_col="#74839b", trim="#5c6a82", sleeve="short", legs="pants", leg_col="#353c4c",
                       shoes="boots", shoe="#222125", skin=SKIN, hair="low_bun", hat="cap", hatcol="#303a52",
                       extras=["collar", "pockets", "duty_belt", "badge", "patches", "straps"]),
    "customer_m": dict(top="hoodie", top_col="#bdb4ac", trim="#a59c94", sleeve="long", legs="pants", leg_col="#414044",
                       shoes="sneakers", shoe="#77716d", sole="#e9e4da", skin=SKIN, hair="messy",
                       extras=["backpack", "hand_zip"], bag="#37363a"),
    "customer_f": dict(top="shirt", top_col="#e4d3c3", trim="#d2bfae", sleeve="short", legs="wide_jeans", leg_col="#667b94",
                       shoes="sneakers", shoe="#cfc8be", sole="#eee9df", skin="#d0956a", hair="tied_bob",
                       extras=["shoulder_bag", "belt"], bag="#4b3a35"),
    "pedestrian_m": dict(top="vneck", top_col="#6c6a69", trim="#585655", sleeve="short", legs="cargo_shorts", leg_col="#5d5048",
                         shoes="sneakers", shoe="#47464a", sole="#d8d2c8", skin="#bd7c52", hair="messy",
                         extras=["sling_bag", "belt"], bag="#46423f"),
    "pedestrian_f": dict(top="shirt", top_col="#bfa293", trim="#a98d7f", sleeve="short", legs="shorts", leg_col="#56687f",
                         shoes="sneakers", shoe="#6b6563", sole="#e7e1d7", skin="#d89d6f", hair="tied_bob",
                         extras=["tote", "belt", "socks"], bag="#d5c8b6"),
    "fellow_rider_m": dict(top="jacket", top_col="#38343a", trim="#27252a", sleeve="long", legs="cargo", leg_col="#37353a",
                           shoes="sneakers", shoe="#57545a", sole="#d8d2c8", skin="#bd7c52", hair="messy",
                           extras=["backpack", "gloves", "hood", "patch", "held_helmet"], bag="#2d2c31"),
    "rider_male": dict(RIDER, hair="messy", skin="#bd7c52"),
    "office_worker_m": dict(top="shirt", top_col="#bdb3c6", trim="#a79db2", sleeve="short", legs="pants", leg_col="#4a4a52",
                            shoes="sneakers", shoe="#332b29", sole="#57504c", skin="#c98a5e", hair="crop",
                            extras=["collar", "belt", "glasses", "lanyard", "sling_bag"], bag="#3a3331"),
    "office_worker_f": dict(top="shirt", top_col="#e6e0d8", trim="#cfc7bd", sleeve="short", legs="pants", leg_col="#524a48",
                            shoes="sneakers", shoe="#352c2a", sole="#58504c", skin="#bd7c52", hair="low_bun",
                            extras=["collar", "belt", "glasses", "lanyard", "sling_bag"], bag="#43362f"),
    "student_m": dict(top="shirt", top_col="#efece6", trim="#d9d4cb", sleeve="short", legs="shorts", leg_col="#34374a",
                      shoes="sneakers", shoe="#2b2a2e", sole="#d8d2c8", skin="#bd7c52", hair="messy",
                      extras=["collar", "lanyard", "backpack", "socks"], bag="#33405e"),
    "student_f": dict(top="shirt", top_col="#efece6", trim="#d9d4cb", sleeve="short", legs="skirt", leg_col="#3a4668",
                      shoes="sneakers", shoe="#3b2c27", sole="#6a5a50", skin="#d0956a", hair="tied_bob",
                      extras=["collar", "lanyard", "backpack", "socks"], bag="#7a5742"),
    "technician_m": dict(top="shirt", top_col="#4b5264", trim="#3d4354", sleeve="short", legs="cargo", leg_col="#474d5e",
                         shoes="boots", shoe="#242327", skin="#a86f47", hair="crop", hat="cap", hatcol="#394052",
                         extras=["collar", "pockets", "belt", "gloves"]),
    "technician_f": dict(top="shirt", top_col="#4b5264", trim="#3d4354", sleeve="short", legs="cargo", leg_col="#474d5e",
                         shoes="boots", shoe="#242327", skin="#bd7c52", hair="low_bun", hat="cap", hatcol="#394052",
                         extras=["collar", "pockets", "belt", "gloves", "stripe"]),
    "delivery_m": dict(top="hoodie", top_col="#d8772f", trim="#b86224", sleeve="long", legs="pants", leg_col="#403d41",
                       shoes="sneakers", shoe="#6a6568", sole="#e4dfd5", skin="#bd7c52", hair="crop", hat="cap", hatcol="#333b54",
                       extras=["sling_bag", "stripe"], bag="#37363c"),
    "delivery_f": dict(top="hoodie", top_col="#d07368", trim="#b05c53", sleeve="long", legs="shorts", leg_col="#3a393f",
                       shoes="sneakers", shoe="#8d8683", sole="#eee8de", skin="#d0956a", hair="tied_bob",
                       extras=["backpack", "socks"], bag="#8a3f52"),
    "misc_m": dict(top="shirt", top_col="#e6dcc6", trim="#cdc2aa", sleeve="short", legs="cargo_shorts", leg_col="#6a5a49",
                   shoes="sandals", shoe="#4d362a", skin="#a86f47", hair="crop", haircol="#8d8986", hat="straw",
                   hatcol="#c9a468", extras=["collar", "belt"], mature=True),
    "misc_f": dict(top="blouse", top_col="#c47f7a", trim="#a96964", sleeve="short", legs="long_skirt", leg_col="#4e4d57",
                   shoes="sandals", shoe="#654434", skin="#bd7c52", hair="low_bun", haircol="#9b9794",
                   extras=["shoulder_bag"], bag="#6a4a38", mature=True),
    "billionaire": dict(top="sweater", top_col="#8b5b43", trim="#764b37", sleeve="long", legs="cargo", leg_col="#3a3533",
                        shoes="sneakers", shoe="#e6e2da", sole="#f1ede5", stripe_col="#2c2b2e", skin="#c88b60", hair="fringe",
                        extras=["glasses", "watch"], grin=True, mole=True),
    "fellow_rider_f": dict(top="jacket", top_col="#6d737f", trim="#4e535d", sleeve="long", legs="pants", leg_col="#3b393e",
                           shoes="sneakers", shoe="#8a807a", sole="#e5dfd4", skin=SKIN, hair="short_bob",
                           extras=["backpack", "hood", "stripe", "worn_helmet"], bag="#2f2e33"),
}


# =======================================================================================
# Body plan and skeleton
# =======================================================================================

class Body:
    def __init__(self, female, look):
        self.female = female
        grow = {"jacket": 0.016, "hoodie": 0.014, "shirt": 0.0, "vneck": 0.003, "blouse": 0.004, "sweater": 0.014}[look["top"]]
        if female:   # (z, half width, front depth, back depth)
            t = [(0.86, 0.156, 0.090, 0.106), (0.93, 0.163, 0.095, 0.112), (1.01, 0.126, 0.082, 0.090),
                 (1.08, 0.118, 0.082, 0.086), (1.17, 0.132, 0.108, 0.090), (1.24, 0.142, 0.108, 0.092),
                 (1.30, 0.150, 0.090, 0.090), (1.345, 0.142, 0.072, 0.078), (1.38, 0.105, 0.058, 0.062),
                 (1.40, 0.056, 0.046, 0.048)]
            self.shoulder = V(0.150, 0.006, 1.312)
            self.upper, self.fore = 0.255, 0.225
            self.hip_w, self.hip_z, self.knee_z = 0.087, 0.89, 0.485
            self.arm_r, self.leg_r = 0.045, 0.074
            self.head_c = V(0.0, -0.006, 1.535)
        else:
            t = [(0.89, 0.164, 0.093, 0.104), (0.97, 0.160, 0.096, 0.106), (1.05, 0.140, 0.094, 0.096),
                 (1.15, 0.153, 0.102, 0.100), (1.27, 0.180, 0.114, 0.108), (1.36, 0.192, 0.106, 0.106),
                 (1.425, 0.180, 0.088, 0.092), (1.465, 0.130, 0.068, 0.076), (1.49, 0.066, 0.054, 0.056)]
            self.shoulder = V(0.186, 0.006, 1.395)
            self.upper, self.fore = 0.285, 0.250
            self.hip_w, self.hip_z, self.knee_z = 0.096, 0.935, 0.51
            self.arm_r, self.leg_r = 0.056, 0.081
            self.head_c = V(0.0, -0.008, 1.635)
        if look.get("mature"):
            t = [(z, w * 1.1, f * 1.08, b * 1.1) for z, w, f, b in t]
            self.arm_r *= 1.1
            self.leg_r *= 1.06
        self.torso = [(z, w + grow, f + grow, b + grow) if 2 <= i < len(t) - 1 else (z, w, f, b) for i, (z, w, f, b) in enumerate(t)]
        self.hips_z = self.torso[1][0]
        self.puff = {"jacket": 0.026, "hoodie": 0.018, "sweater": 0.006}.get(look["top"], 0.0)
        self.waist = self.hips_z + (0.075 if look["top"] in ("jacket", "hoodie", "sweater") else 0.05)
        self.top = self.torso[-1][0]
        self.ankle_z = 0.085
        self.head_k = 1.1 if female else 1.12

    def at(self, z):
        """(half width, front depth, back depth) at height z, including the jacket's roominess."""
        w, f, b = self.bare_at(z)
        if self.puff and z >= self.waist - 0.015:
            g = self.puff * math.exp(-((z - self.waist - 0.085) / 0.07) ** 2) + self.puff * 0.35 * smooth((z - self.waist) / 0.05)
            g *= smooth((self.top - 0.03 - z) / 0.08)
            return [w + g * 0.7, f + g, b + g * 0.8]
        return [w, f, b]

    def bare_at(self, z):
        """The torso alone."""
        secs = self.torso
        z = max(secs[0][0], min(secs[-1][0], z))
        for a, b in zip(secs, secs[1:]):
            if a[0] <= z <= b[0]:
                t = (z - a[0]) / (b[0] - a[0])
                return [u + (v - u) * t for u, v in zip(a[1:], b[1:])]
        return list(secs[-1][1:])

    def front(self, x, z):
        w, f, _b = self.at(z)
        c = min(abs(x) / w, 0.985)
        return -f * (1 - c ** 2.4) ** (1 / 2.4)

    def back(self, x, z):
        w, _f, b = self.at(z)
        c = min(abs(x) / w, 0.985)
        return b * (1 - c ** 2.4) ** (1 / 2.4)

    def arm(self, side):
        s = V(side * self.shoulder.x, self.shoulder.y, self.shoulder.z)
        d = V(side * math.sin(ARM_OUT), 0.0, -math.cos(ARM_OUT))
        e = s + d * self.upper + V(0, 0.008, 0)
        w = e + d * self.fore + V(0, -0.012, 0)
        return s, e, w

    def leg(self, side):
        h = V(side * self.hip_w, 0.0, self.hip_z)
        k = V(side * (self.hip_w + 0.018), -0.006, self.knee_z)
        a = V(side * (self.hip_w + 0.038), 0.008, self.ankle_z)
        return h, k, a

    def bones(self):
        hips, top, c = self.hips_z, self.top, self.head_c
        mid = (hips + top) / 2
        head0 = c.z - 0.11
        b = {
            "Hips": (V(0, 0, hips), V(0, 0, hips + 0.08), None),
            "Spine02": (V(0, 0, hips + 0.08), V(0, 0, mid), "Hips"),
            "Spine01": (V(0, 0, mid), V(0, 0, mid + 0.1), "Spine02"),
            "Spine": (V(0, 0, mid + 0.1), V(0, 0, top - 0.03), "Spine01"),
            "neck": (V(0, 0, top - 0.03), V(0, 0, head0), "Spine"),
            "Head": (V(0, 0, head0), V(0, 0, head0 + 0.25), "neck"),
        }
        for side, pre in ((1, "Left"), (-1, "Right")):
            s, e, w = self.arm(side)
            h, k, a = self.leg(side)
            toe = V(a.x, -0.11, 0.025)
            b[pre + "Shoulder"] = (V(side * 0.03, 0, s.z), s, "Spine")
            b[pre + "Arm"] = (s, e, pre + "Shoulder")
            b[pre + "ForeArm"] = (e, w, pre + "Arm")
            b[pre + "Hand"] = (w, w + (w - e).normalized() * 0.09, pre + "ForeArm")
            b[pre + "UpLeg"] = (h, k, "Hips")
            b[pre + "Leg"] = (k, a, pre + "UpLeg")
            b[pre + "Foot"] = (a, toe, pre + "Leg")
            b[pre + "ToeBase"] = (toe, toe + V(0, -0.05, 0), pre + "Foot")
        return b


# =======================================================================================
# Skin weights: one rule per kind of piece
# =======================================================================================

def mix(*pairs):
    out = {}
    for name, w in pairs:
        if w > 0.001:
            out[name] = out.get(name, 0.0) + w
    total = sum(out.values())
    return {n: w / total for n, w in out.items()}


def w_rigid(name):
    return lambda co: {name: 1.0}


def spine_weights(body, z):
    """Blend up the spine by height."""
    hips, top = body.hips_z, body.top
    mid = (hips + top) / 2
    keys = [(hips + 0.02, "Hips"), (hips + 0.13, "Spine02"), (mid + 0.05, "Spine01"), (mid + 0.16, "Spine")]
    if z <= keys[0][0]:
        return {keys[0][1]: 1.0}
    for (z0, n0), (z1, n1) in zip(keys, keys[1:]):
        if z <= z1:
            t = smooth((z - z0) / (z1 - z0))
            return mix((n0, 1 - t), (n1, t))
    return {keys[-1][1]: 1.0}


def w_torso(body):
    def f(co):
        ws = spine_weights(body, co.z)
        # the shoulder caps follow the upper arm a little, so lowering the arms doesn't tear them
        edge = smooth((abs(co.x) - body.shoulder.x * 0.62) / (body.shoulder.x * 0.45))
        edge *= smooth((co.z - (body.shoulder.z - 0.13)) / 0.1)
        if edge > 0:
            pre = "Left" if co.x > 0 else "Right"
            out = [(n, w * (1 - edge * 0.8)) for n, w in ws.items()]
            return mix(*out, (pre + "Shoulder", edge * 0.35), (pre + "Arm", edge * 0.45))
        return ws
    return f


def w_arm(body, side):
    s, e, w = body.arm(side)
    pre = "Left" if side > 0 else "Right"
    d1, d2 = (e - s).normalized(), (w - e).normalized()

    def f(co):
        t1 = (co - s).dot(d1)
        if t1 < body.upper - 0.055:
            root = smooth((t1 + 0.035) / 0.12)   # shoulder: torso -> arm
            return mix(("Spine", (1 - root) * 0.5), (pre + "Shoulder", (1 - root) * 0.5), (pre + "Arm", root))
        t2 = (co - e).dot(d2)
        if t2 < body.fore - 0.025:
            bend = smooth((t1 - (body.upper - 0.055)) / 0.11)
            return mix((pre + "Arm", 1 - bend), (pre + "ForeArm", bend))
        wrist = smooth((t2 - (body.fore - 0.025)) / 0.04)
        return mix((pre + "ForeArm", 1 - wrist), (pre + "Hand", wrist))
    return f


def w_leg(body, side):
    pre = "Left" if side > 0 else "Right"

    def f(co):
        z = co.z
        if z > body.hip_z - 0.09:
            t = smooth((body.hip_z + 0.05 - z) / 0.14)
            return mix(("Hips", 1 - t), (pre + "UpLeg", t))
        if z > body.knee_z - 0.075:
            t = smooth((body.knee_z + 0.075 - z) / 0.15)
            return mix((pre + "UpLeg", 1 - t), (pre + "Leg", t))
        t = smooth((body.ankle_z + 0.045 - z) / 0.06)
        return mix((pre + "Leg", 1 - t), (pre + "Foot", t))
    return f


def w_skirt(body):
    """Hips at the top, easing into the thighs and then the shins, so it drapes when sitting."""
    def f(co):
        if co.z > body.hips_z + 0.02:
            return spine_weights(body, co.z)
        drop = smooth((body.hips_z + 0.02 - co.z) / 0.3)
        left = smooth(0.5 + co.x / 0.16)
        low = smooth((body.knee_z + 0.07 - co.z) / 0.16)
        leg = drop * 0.92
        return mix(("Hips", 1 - leg), ("LeftUpLeg", leg * left * (1 - low)), ("RightUpLeg", leg * (1 - left) * (1 - low)),
                   ("LeftLeg", leg * left * low), ("RightLeg", leg * (1 - left) * low))
    return f


def w_head(body):
    def f(co):
        t = smooth((co.z - (body.head_c.z - 0.15)) / 0.07)
        return mix(("neck", 1 - t), ("Head", t))
    return f


class Pieces:
    """All the parts of one person, each with its weight rule."""

    def __init__(self):
        self.list = []
        self.garments = {}

    def new(self, name, rule, group="body"):
        part = Part(name)
        self.list.append((part, rule, group, None))
        return part

    def garment(self, name, rule, voxel, tris, folds=None, smooth_steps=6, group="body", paint=None):
        """Shapes added to the same garment are melted into ONE seamless surface (no tube
        joints), then given cloth folds and simplified."""
        if name not in self.garments:
            part = Part(name)
            self.garments[name] = part
            self.list.append((part, rule, group, dict(voxel=voxel, tris=tris, folds=folds, smooth=smooth_steps, paint=paint)))
        return self.garments[name]


def apply_modifiers(obj):
    """Bake the object's modifiers into its mesh."""
    mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    old = obj.data
    obj.modifiers.clear()
    obj.data = mesh
    bpy.data.meshes.remove(old)


def melt(obj, spec):
    mod = obj.modifiers.new("remesh", "REMESH")
    mod.mode = "VOXEL"
    mod.voxel_size = spec["voxel"]
    apply_modifiers(obj)
    mod = obj.modifiers.new("smooth", "SMOOTH")
    mod.factor, mod.iterations = 0.55, spec["smooth"]
    apply_modifiers(obj)
    me = obj.data
    if spec["folds"]:
        normals = [v.normal.copy() for v in me.vertices]
        for v, n in zip(me.vertices, normals):
            v.co += n * spec["folds"](v.co.copy())
        me.update()
    tris = sum(len(p.vertices) - 2 for p in me.polygons)
    if tris > spec["tris"]:
        mod = obj.modifiers.new("decimate", "DECIMATE")
        mod.ratio = spec["tris"] / tris
        apply_modifiers(obj)
    for poly in obj.data.polygons:
        poly.use_smooth = True


def gauss(x, width):
    return math.exp(-(x / width) ** 2)


def lumps(co, amp, scale):
    return noise.noise(co * scale) * amp


def crease(p, a, b, depth, width):
    """One fold line from a to b (2D, meters): a valley with a soft raised lip beside it."""
    ax, ay = a
    bx, by = b
    vx, vy = bx - ax, by - ay
    t = clamp01(((p[0] - ax) * vx + (p[1] - ay) * vy) / max(vx * vx + vy * vy, 1e-9))
    dx, dy = p[0] - ax - vx * t, p[1] - ay - vy * t
    side = 1.0 if vx * dy - vy * dx > 0 else -1.0
    d = math.hypot(dx, dy) * side
    taper = 0.35 + 0.65 * math.sin(math.pi * (0.1 + 0.8 * t))
    return 0.68 * depth * taper * (0.75 * gauss(d - width * 2.1, width * 1.6) - gauss(d, width * 1.15))


def upper_folds(body, long_sleeve, waist):
    """Big soft folds: bunched elbows and cuffs, pulls from the armpits, a bloused hem."""
    W = waist

    def f(co):
        side = 1 if co.x > 0 else -1
        s, _e, w = body.arm(side)
        d = (w - s).normalized()
        along = (co - s).dot(d)
        radial = co - (s + d * along)
        out = lumps(co, 0.0022, 13.0)
        if abs(co.x) > body.shoulder.x + 0.012:
            if long_sleeve:
                ang = math.atan2(radial.y, radial.x * side) * 0.055   # angle as meters around the sleeve
                el, wr = body.upper, body.upper + body.fore
                for a, b, dp in (((el - 0.05, -0.12), (el + 0.025, 0.0), 0.011), ((el + 0.04, -0.05), (el - 0.005, 0.1), 0.01),
                                 ((el + 0.06, 0.02), (el + 0.09, 0.14), 0.008), ((wr - 0.085, -0.1), (wr - 0.05, 0.05), 0.01),
                                 ((wr - 0.05, 0.02), (wr - 0.075, 0.15), 0.009), ((0.06, -0.08), (0.13, 0.04), 0.007)):
                    out += crease((along, ang), a, b, dp, 0.0095)
        else:
            q = (abs(co.x), co.z)
            front = 1.0 if co.y < 0 else 0.7
            soft = 1.0 if long_sleeve else 0.45
            sx, sz = body.shoulder.x, body.shoulder.z
            for a, b, dp in (((sx * 0.95, sz - 0.17), (sx * 0.45, W + 0.09), 0.0065),
                             ((0.0, W + 0.075), (sx * 0.8, W + 0.1), 0.009), ((sx * 0.25, W + 0.045), (sx, W + 0.055), 0.008)):
                out += crease(q, a, b, dp * soft * front, 0.01)
        return out
    return f


def lower_folds(body, loose):
    """Pulls from the crotch, a break at the knee, and cloth stacked over the shoes."""
    def f(co):
        side = 1 if co.x > 0 else -1
        _h, k, a = body.leg(side)
        out = lumps(co, 0.0024, 12.0)
        axis_x = k.x if co.z > k.z else k.x + (a.x - k.x) * clamp01((k.z - co.z) / max(k.z - a.z, 1e-6))
        ang = math.atan2((co.x - axis_x) * side, -co.y) * 0.08   # 0 = front, as meters around the leg
        q = (ang, co.z)
        cr, kz, az = body.hip_z - 0.07, k.z, a.z
        for a_, b_, dp, wd in (((-0.09, cr), (0.03, cr + 0.07), 0.008, 0.011), ((-0.1, cr - 0.045), (0.05, cr + 0.015), 0.007, 0.01),
                               ((-0.06, kz + 0.04), (0.07, kz - 0.005), 0.011, 0.012), ((0.02, kz - 0.06), (0.12, kz - 0.035), 0.007, 0.011),
                               ((-0.11, az + 0.16), (0.05, az + 0.125), 0.012, 0.012), ((-0.03, az + 0.07), (0.13, az + 0.095), 0.013, 0.012),
                               ((-0.12, az + 0.045), (0.04, az + 0.06), 0.012, 0.011), ((0.03, az + 0.2), (0.14, az + 0.17), 0.008, 0.012)):
            out += crease(q, a_, b_, dp * loose, wd)
        out -= 0.004 * loose * gauss(ang, 0.012) * smooth((kz - co.z) / 0.1) * smooth((co.z - az - 0.1) / 0.1)   # front crease
        return out
    return f


def w_upper(body):
    """Torso weights in the middle, arm weights out on the sleeves, blended at the armpit."""
    torso = w_torso(body)
    arms = {1: w_arm(body, 1), -1: w_arm(body, -1)}

    def f(co):
        side = 1 if co.x > 0 else -1
        s, e, _w = body.arm(side)
        d = (e - s).normalized()
        along = (co - s).dot(d)
        radial = (co - (s + d * max(0.0, min(body.upper + body.fore, along)))).length
        to_arm = radial - body.arm_r * 1.12
        hw, front, back = body.at(co.z)
        depth = front if co.y < 0 else back
        to_torso = (math.hypot(co.x / hw, co.y / depth) - 1.0) * min(hw, depth)
        if co.z < body.torso[0][0] or co.z > body.top:
            to_torso = 0.2
        a = smooth(0.5 + (to_torso - to_arm) / 0.06) * smooth((along + 0.02) / 0.08)
        if a <= 0.001:
            return torso(co)
        if a >= 0.999:
            return arms[side](co)
        return mix(*[(n, v * (1 - a)) for n, v in torso(co).items()], *[(n, v * a) for n, v in arms[side](co).items()])
    return f


def w_lower(body):
    legs = {1: w_leg(body, 1), -1: w_leg(body, -1)}

    def f(co):
        if co.z > body.hips_z + 0.02:
            return spine_weights(body, co.z)
        a = smooth(0.5 + co.x / 0.07)   # left / right, soft between the legs
        return mix(*[(n, v * a) for n, v in legs[1](co).items()], *[(n, v * (1 - a)) for n, v in legs[-1](co).items()])
    return f


def upper_garment(P, body, look):
    waist = body.hips_z + (0.075 if look["top"] in ("jacket", "hoodie", "sweater") else 0.05)
    folds = upper_folds(body, look["sleeve"] == "long", waist)
    if look["top"] == "sweater":
        return P.garment("upper", w_upper(body), 0.0046, 9000, lambda co: folds(co) * 0.55)
    return P.garment("upper", w_upper(body), 0.0046, 9000, folds)


def lower_garment(P, body, look):
    loose = {"cargo": 1.2, "pants": 0.85, "wide_jeans": 0.7}.get(look["legs"], 0.45)
    return P.garment("lower", w_lower(body), 0.0046, 7000, lower_folds(body, loose))


# =======================================================================================
# Shape helpers
# =======================================================================================

def ring(c, u, v, ru, rf, rb, count, n=2.2, mod=None):
    pts = []
    for i in range(count):
        a = TAU * i / count
        cs, sn = se(a, n)
        k = 1.0 + (mod(a) if mod else 0.0)
        pts.append(c + u * (ru * cs * k) + v * ((rf if sn > 0 else rb) * sn * k))
    return pts


def hring(z, cx, cy, w, front, back, count=28, n=2.4, mod=None):
    return ring(V(cx, cy, z), V(1, 0, 0), V(0, -1, 0), w, front, back, count, n, mod)


def path_rings(pts, radii, count=16, depth=1.0, mod=None):
    """Rings around a smooth path; radii are given at the path's key points."""
    keys = [(p.x, p.y, p.z, r) for p, r in zip(pts, radii)]
    dense = catmull(keys, 4)
    out = []
    for i, (x, y, z, r) in enumerate(dense):
        a, b = dense[max(i - 1, 0)], dense[min(i + 1, len(dense) - 1)]
        d = V(b[0] - a[0], b[1] - a[1], b[2] - a[2]).normalized()
        u = d.cross(V(0, -1, 0)).normalized()
        v = u.cross(d).normalized()
        if v.y > 0:
            v = -v
        out.append(ring(V(x, y, z), u, v, r, r * depth, r * depth, count, 2.1, (lambda ang, i=i: mod(i, ang)) if mod else None))
    return out


def blob(part, center, rx, ry, rz, mat, rows=6, count=14):
    c = Vector(center)
    rings_ = []
    for i in range(rows + 1):
        t = math.pi * (i + 0.3) / (rows + 0.6)
        rings_.append(hring(c.z + rz * math.cos(t), c.x, c.y, rx * math.sin(t), ry * math.sin(t), ry * math.sin(t), count, 2.0))
    loft(part, rings_, mat)


def strip(part, pts, half_w, mat, thick=0.004, up=Vector((0, -1, 0)), smooth_path=True, scales=None):
    """A flat band along a path (straps, trims, zippers)."""
    path = [Vector(p) for p in (catmull([tuple(p) for p in pts], 5) if smooth_path else pts)]
    sweep(part, path, rrect(thick, half_w, n=8), mat, up=up, scales=scales)


def on_front(body, xz, lift):
    """Points lying on the chest through (x, z) pairs, densely enough to follow the curve."""
    out = []
    for (x0, z0), (x1, z1) in zip(xz, xz[1:]):
        for i in range(6):
            t = i / 6
            x, z = x0 + (x1 - x0) * t, z0 + (z1 - z0) * t
            out.append(V(x, body.front(x, z) - lift, z))
    x, z = xz[-1]
    out.append(V(x, body.front(x, z) - lift, z))
    return out


def front_strip(part, body, xz, half_w, mat, lift=0.006, thick=0.003):
    sweep(part, on_front(body, xz, lift), rrect(thick, half_w, n=8), mat, up=V(0, -1, 0))


def band(part, body, z, height, mat, grow=0.006, count=32):
    """A ring around the torso (belt, hem, stripe)."""
    rows = []
    for zz, g in ((z - height / 2, grow * 0.6), (z - height * 0.3, grow), (z + height * 0.3, grow), (z + height / 2, grow * 0.6)):
        w, f, b = body.at(zz)
        rows.append(hring(zz, 0, 0, w + g, f + g, b + g, count))
    loft(part, rows, mat, cap0=False, cap1=False)


# =======================================================================================
# Torso, arms, legs
# =======================================================================================

def build_torso(P, body, look):
    part = P.new("torso", w_torso(body))
    top_col, leg_col = M(look["top_col"]), M(look["leg_col"])
    skirt = look["legs"] == "long_skirt"
    waist = body.hips_z + (0.075 if look["top"] in ("jacket", "hoodie", "sweater") else 0.05)
    dense = [tuple(r) for r in catmull(body.torso, 4)]
    rows_ = []
    for z, _w, _f, _b in dense:
        if z >= waist - 0.015:
            w, f, b = body.at(z)
            rows_.append(hring(z, 0, 0, w, f, b, 40, 2.4))
    loft(upper_garment(P, body, look), rows_, top_col)
    z0, w0, f0, b0 = body.torso[0]
    pelvis = [hring(z0 - 0.06, 0, 0, w0 * 0.34, f0 * 0.55, b0 * 0.6, 40), hring(z0 - 0.03, 0, 0, w0 * 0.76, f0 * 0.86, b0 * 0.94, 40)]
    for z, w, f, b in dense:
        if z <= waist + 0.012:
            seat = 1.0 + 0.1 * gauss(z - body.hip_z - 0.01, 0.06)
            pelvis.append(hring(z, 0, 0, w - 0.003, f - 0.003, (b - 0.003) * seat, 40))
    loft(lower_garment(P, body, look), pelvis, leg_col)
    trim = M(look["trim"])
    t = body.top
    if look["top"] in ("jacket", "hoodie", "sweater"):
        band(part, body, waist + 0.018, 0.05, trim, 0.01)                      # ribbed hem
    elif look["top"] == "blouse":   # peplum hem over the skirt
        peplum = []
        for i in range(6):
            u = i / 5
            z = waist + 0.05 - 0.115 * u
            w, f, b = body.at(max(z, body.hips_z - 0.03))
            g = 0.004 + 0.024 * u
            peplum.append(hring(z, 0, 0, w + g, f + g, b + g, 40, 2.4, lambda a, u=u: 0.018 * u * math.sin(a * 9)))
        loft(part, peplum, top_col, cap0=False, cap1=False)
    elif not skirt:
        band(part, body, waist, 0.014, trim, 0.003)
    # neckline
    skin = M(look["skin"])
    if look["top"] in ("jacket", "hoodie"):
        inner = M("#eee8de")
        verts = [part.v(V(x, body.front(x, z) - 0.006, z)) for x, z in ((-0.036, t - 0.006), (0.0, t - 0.062), (0.036, t - 0.006))]
        part.f(verts, inner, False)
        loft(part, [hring(t - 0.022, 0, 0.004, 0.077, 0.063, 0.07, 28, 2.1), hring(t + 0.032, 0, 0.008, 0.064, 0.054, 0.062, 28, 2.1),
                    hring(t + 0.036, 0, 0.008, 0.056, 0.047, 0.054, 28, 2.1)], top_col, cap0=False, cap1=False)
        front_strip(part, body, [(0.0, t - 0.062), (0.0, waist + 0.04)], 0.0055, M("#bdb6aa"), 0.012)   # zipper
        blob(part, (0, body.front(0, t - 0.085) - 0.016, t - 0.085), 0.006, 0.004, 0.013, M("#bdb6aa"), 4, 8)
    elif look["top"] in ("vneck", "blouse"):
        for side in (-1, 1):
            front_strip(part, body, [(side * 0.05, t - 0.012), (0.0, t - 0.095)], 0.008, trim, 0.012)
        verts = [part.v(V(x, body.front(x, z) - 0.0095, z)) for x, z in ((-0.045, t - 0.012), (0.0, t - 0.09), (0.045, t - 0.012))]
        part.f(verts, skin, False)
        if look["top"] == "blouse":
            for i in range(4):
                z = t - 0.13 - i * 0.07
                blob(part, (0, body.front(0, z) - 0.008, z), 0.0065, 0.004, 0.0065, M("#6f4442"), 3, 8)
    else:
        loft(part, [hring(t - 0.012, 0, 0.002, 0.064, 0.055, 0.058, 28, 2.0), hring(t + 0.01, 0, 0.004, 0.052, 0.045, 0.05, 28, 2.0)],
             trim, cap0=False, cap1=False)


def build_arm(P, body, look, side):
    part = P.new("arm", w_arm(body, side))
    upper = upper_garment(P, body, look)
    s, e, w = body.arm(side)
    d1, d2 = (e - s).normalized(), (w - e).normalized()
    r = body.arm_r
    skin, top, trim = M(look["skin"]), M(look["top_col"]), M(look["trim"])
    start = s + V(-side * 0.05, 0, -0.03)
    pts = [start, s + d1 * 0.02, s + d1 * body.upper * 0.5, e - d1 * 0.05, e, e + d2 * 0.055, e + d2 * body.fore * 0.55, w - d2 * 0.035, w]
    if look["sleeve"] == "long":   # a roomy jacket sleeve, wider at the shoulder and elbow
        radii = [r * 0.85, r * 1.34, r * 1.3, r * 1.18, r * 1.28, r * 1.36, r * 1.24, r * 1.1, r * 0.62]
        if look["top"] == "sweater":
            radii = [v * (0.9 if 0 < i < 7 else 1.0) for i, v in enumerate(radii)]
        loft(upper, path_rings(pts[:-1] + [w - d2 * 0.005], radii, 20), top)
        loft(part, path_rings([w - d2 * 0.04, w - d2 * 0.02, w + d2 * 0.006], [r * 0.68, r * 0.72, r * 0.6], 20), trim)
    else:                          # skin: shoulder, biceps, elbow, forearm, wrist
        radii = [r * 0.55, r * 0.9, r * 0.86, r * 0.68, r * 0.7, r * 0.84, r * 0.66, r * 0.45, r * 0.43]
        loft(part, path_rings(pts, radii, 20), skin)
        cuff = body.upper * 0.58
        sp = [start, s + d1 * 0.015, s + d1 * cuff * 0.55, s + d1 * cuff]
        loft(upper, path_rings(sp, [r * 0.8, r * 1.14, r * 1.04, r * 1.03], 20), top)
        loft(part, path_rings([s + d1 * (cuff - 0.016), s + d1 * (cuff + 0.006)], [r * 1.09, r * 1.07], 20), trim, cap0=False, cap1=False)
    build_hand(P.garment("hand%d" % side, w_arm(body, side), 0.0027, 1300, None, 3), body, look, side)
    return part


def build_hand(part, body, look, side):
    """Palm, four fingers and a thumb. The palm faces the thigh."""
    _s, e, w = body.arm(side)
    d = (w - e).normalized()
    across = V(0, -1, 0)                                   # from little finger to index
    across = (across - d * across.dot(d)).normalized()
    inward = d.cross(across).normalized()
    if inward.x * side > 0:
        inward = -inward
    k = 0.9 if body.female else 1.05
    gloves = "gloves" in look["extras"]
    glove, skin = M("#2b292d"), M(look["skin"])
    base = glove if gloves else skin
    palm = [(w - d * 0.012, 0.017, 0.025), (w + d * 0.025, 0.019, 0.038), (w + d * 0.062, 0.015, 0.04)]
    loft(part, [ring(c, inward, across, t * k, wd * k, wd * k, 14, 2.6) for c, t, wd in palm], base)
    for i, (off, length) in enumerate(((0.027, 0.058), (0.009, 0.066), (-0.009, 0.061), (-0.026, 0.047))):
        a = w + d * 0.058 + across * off * k
        m = a + d * length * 0.55 * k + inward * 0.004
        b = a + d * length * k + inward * 0.014
        loft(part, path_rings([a, m, b], [0.0095 * k, 0.0086 * k, 0.0065 * k], 8), base if gloves and i < 4 else skin)
    t0 = w + d * 0.012 + across * 0.03 * k
    loft(part, path_rings([t0, t0 + d * 0.032 + across * 0.016, t0 + d * 0.058 + across * 0.019 + inward * 0.008],
                          [0.0125 * k, 0.0105 * k, 0.0072 * k], 8), base)


def build_leg(P, body, look, side):
    part = P.new("leg", w_leg(body, side))
    h, k, a = body.leg(side)
    r = body.leg_r
    kind = look["legs"]
    cloth, skin = M(look["leg_col"]), M(look["skin"])
    seam = M(shade(look["leg_col"], 0.82))
    top = h + V(-side * 0.012, 0, 0.04)
    pts = [top, h - V(0, 0, 0.03), h.lerp(k, 0.45), k + V(0, 0, 0.06), k, k.lerp(a, 0.22) + V(0, 0.012, 0), k.lerp(a, 0.55),
           a + V(0, 0, 0.075), a]

    def bare(bottom_z):
        radii = [r * 0.88, r * 0.96, r * 0.82, r * 0.63, r * 0.6, r * 0.73, r * 0.55, r * 0.39, r * 0.4]
        sock = M("#efebe2") if "socks" in look["extras"] else skin
        if kind not in ("long_skirt", "skirt", "capri"):   # keep the skin well inside shorts and jeans
            radii = [v * k_ for v, k_ in zip(radii, (0.6, 0.68, 0.8, 0.94, 1, 1, 1, 1, 1))]
        loft(part, path_rings(pts, radii, 18), lambda c, n: sock if c.z < bottom_z else skin)

    if kind in ("shorts", "cargo_shorts"):
        bare(0.22 if "socks" in look["extras"] else 0.0)
        hem = body.knee_z + (0.2 if kind == "shorts" else -0.005)
        sp = [top, h - V(0, 0, 0.03), h.lerp(k, 0.5), V(h.lerp(k, 0.8).x, h.lerp(k, 0.8).y, hem)]
        if kind == "shorts":
            sp = [top, h - V(0, 0, 0.03), V((h.x + k.x) / 2, 0, (h.z + hem) / 2 - 0.02), V(k.x, k.y, hem)]
        loft(lower_garment(P, body, look), path_rings(sp, [r * 0.82, r * 1.02, r * 0.95, r * 0.93], 24), cloth)
        loft(part, path_rings([V(sp[-1].x, sp[-1].y, hem + 0.028), V(sp[-1].x, sp[-1].y, hem - 0.004)], [r * 0.97, r * 0.98], 24),
             seam, cap0=False, cap1=False)
    elif kind in ("pants", "cargo"):
        baggy = (1.16 if kind == "cargo" else 1.02) * (1.0 if body.female else 1.03)
        if kind == "cargo":   # very baggy, gathered at the ankle
            radii = [r * 0.84, r * 1.12, r * 1.12, r * 1.02, r * 0.98, r * 1.02, r * 1.0, r * 0.94, r * 0.56]
        else:
            radii = [r * 0.82, r * 1.05, r * 0.98, r * 0.85, r * 0.82, r * 0.84, r * 0.76, r * 0.74, r * 0.56]
        if body.female:
            radii = [v * (0.96 if i > 1 else 1.0) for i, v in enumerate(radii)]
        loft(lower_garment(P, body, look), path_rings(pts, [v * (baggy if kind == "pants" else 1.0) for v in radii], 28), cloth)
    elif kind == "wide_jeans":
        bare(0.0)
        hem = 0.17
        sp = [top, h - V(0, 0, 0.03), h.lerp(k, 0.45), k, k.lerp(a, 0.5), V(a.x, a.y, hem)]
        loft(lower_garment(P, body, look), path_rings(sp, [r * 0.82, r * 1.02, r * 0.9, r * 0.8, r * 0.82, r * 0.9], 24), cloth)
        loft(part, path_rings([V(a.x, a.y, hem + 0.055), V(a.x, a.y, hem - 0.004)], [r * 0.93, r * 0.94], 24),
             M(shade(look["leg_col"], 1.22)), cap0=False, cap1=False)
    elif kind == "capri":
        bare(0.0)
        hem = 0.27
        sp = [top, h - V(0, 0, 0.03), h.lerp(k, 0.45), k, k.lerp(a, 0.3), V(k.lerp(a, 0.55).x, 0, hem)]
        loft(lower_garment(P, body, look), path_rings(sp, [r * 0.82, r * 1.0, r * 0.86, r * 0.72, r * 0.74, r * 0.64], 24), cloth)
    else:   # under a skirt only the legs show
        bare(0.22 if "socks" in look["extras"] else 0.0)

    if kind in ("cargo", "cargo_shorts"):
        z = k.z + 0.1
        x = k.x + side * r * 0.95
        rbox(part, (x, -0.004, z), (0.036, 0.11, 0.135), cloth, bevel=0.015, segs=2)
        rbox(part, (x + side * 0.006, -0.004, z + 0.056), (0.034, 0.118, 0.036), seam, bevel=0.008, segs=1)


def build_long_skirt(P, body, look):
    part = P.new("skirt", w_skirt(body))
    cloth = M(look["leg_col"])
    hips = body.hips_z
    low = body.knee_z + 0.035 if look["legs"] == "skirt" else 0.17
    rows = []
    z_top = hips + 0.07
    for i in range(18):
        t = i / 17
        z = z_top - (z_top - low) * t
        w, f, b = body.at(max(z, hips - 0.04))
        flare = 0.006 + 0.075 * t
        fold = lambda a, t=t: 0.05 * t * math.sin(a * 11 + 0.7) + 0.02 * t * math.sin(a * 5)   # noqa: E731
        rows.append(hring(z, 0, 0.002, w + flare * (0.6 if t < 0.2 else 1.0), f + 0.008 + 0.05 * t, b + 0.008 + 0.05 * t, 44, 2.2, fold))
    loft(part, rows, cloth, cap0=False, cap1=False)
    band(part, body, hips + 0.055, 0.03, M(shade(look["leg_col"], 0.8)), 0.01)


def build_foot(P, body, look, side):
    part = P.new("foot", w_rigid("LeftFoot" if side > 0 else "RightFoot"))
    _h, _k, a = body.leg(side)
    x = a.x + side * 0.004
    s = 0.92 if body.female else 1.04

    def shape(profile, z0, mat):
        rows = []
        for y, hw, h in catmull(profile, 3):
            pts = []
            for i in range(18):
                cs, sn = se(TAU * i / 18, 2.7)
                pts.append(V(x + hw * s * cs, y * s, z0 + h * s / 2 + h * s / 2 * sn))
            rows.append(pts)
        loft(part, rows, mat)
    kind = look["shoes"]
    shoe, skin = M(look["shoe"]), M(look["skin"])
    if kind == "sandals":
        sole = M(shade(look["shoe"], 0.75))
        shape([(0.066, 0.03, 0.022), (0.035, 0.05, 0.026), (-0.06, 0.056, 0.024), (-0.14, 0.052, 0.022), (-0.17, 0.03, 0.018)], 0.0, sole)
        shape([(0.05, 0.026, 0.055), (0.025, 0.037, 0.085), (-0.02, 0.04, 0.062), (-0.09, 0.045, 0.034), (-0.14, 0.042, 0.024), (-0.156, 0.026, 0.016)], 0.02, skin)
        for i in range(5):   # toes
            blob(part, (x + (i - 2) * 0.017 * s, (-0.152 + abs(i - 1.5) * 0.004) * s, 0.032), 0.0088 * s, 0.014 * s, 0.01 * s, skin, 4, 8)
        for y, wide in ((-0.095, 0.05), (-0.005, 0.044)):   # two leather straps
            pts = [V(x + math.cos(t) * wide * s, y * s, 0.02 + math.sin(t) * (0.04 if y < -0.05 else 0.07) * s) for t in np.linspace(0, math.pi, 12)]
            sweep(part, pts, rrect(0.004, 0.012, n=8), shoe, up=V(0, 0, 1))
        return
    sole_hex = look.get("sole", shade(look["shoe"], 0.6))
    high = 0.17 if kind == "boots" else 0.112
    panel_hex = look.get("stripe_col", shade(look["shoe"], 0.68))

    def paint(co, base):
        if co.z < 0.036 * s:
            return sole_hex
        if co.z < 0.046 * s:
            return shade(sole_hex, 0.7)
        if kind == "sneakers":
            if co.y < -0.13 * s and co.z < 0.07 * s:
                return shade(base, 1.18)                                   # toe cap
            side_on = abs(co.x - x) > 0.034 * s
            if side_on and abs(co.z - (0.072 + co.y * 0.22) * s) < 0.012 * s and -0.12 * s < co.y < 0.04 * s:
                return panel_hex                                           # side stripe
            if co.y > 0.025 * s and co.z > 0.07 * s:
                return panel_hex                                           # heel counter
        return base
    name = "shoe%d" % side
    boot = P.garment(name, w_rigid("LeftFoot" if side > 0 else "RightFoot"), 0.0031, 2800, None, 3, "body", paint)
    g = 1.1

    def soft(profile, z0):
        rows = []
        for y, hw, h in catmull(profile, 4):
            pts = []
            for i in range(24):
                cs, sn = se(TAU * i / 24, 2.5)
                pts.append(V(x + hw * s * g * cs, y * s * g, z0 + h * s / 2 + h * s / 2 * sn))
            rows.append(pts)
        loft(boot, rows, shoe)
    soft([(0.062, 0.03, 0.032), (0.034, 0.054, 0.042), (-0.05, 0.057, 0.04), (-0.14, 0.055, 0.042), (-0.172, 0.034, 0.03)], 0.0)
    soft([(0.058, 0.03, high * 0.72), (0.03, 0.05, high), (-0.02, 0.054, high * 0.9), (-0.08, 0.054, 0.072), (-0.14, 0.052, 0.054),
          (-0.17, 0.028, 0.03)], 0.016)
    if kind == "boots":
        loft(boot, path_rings([V(x, a.y, 0.08), V(x, a.y, 0.19)], [0.045 * s, 0.05 * s], 20), shoe)
    else:
        lace = M("#ece7dd")
        dark = M(panel_hex)
        for i in range(4):
            y = -0.036 - i * 0.021
            z = 0.1 - i * 0.0095
            tube(part, (x - 0.021 * s, y * s * g, z * s), (x + 0.021 * s, y * s * g, z * s), 0.0038, lace, sides=6)
        collar = [V(x + math.cos(q) * 0.043 * s, 0.016 * s + math.sin(q) * 0.044 * s, 0.121 * s) for q in np.linspace(0, TAU, 24)]
        sweep(part, collar, circle(0.0095 * s, 8), dark, caps=False)


# =======================================================================================
# Head and face
# =======================================================================================

HEAD = [   # (height from center, half width, front depth, back depth, forward shift)
    (0.126, 0.012, 0.014, 0.016, 0.0), (0.115, 0.060, 0.058, 0.068, 0.0), (0.092, 0.092, 0.087, 0.102, 0.0),
    (0.055, 0.107, 0.101, 0.114, 0.0), (0.015, 0.108, 0.103, 0.112, 0.0), (-0.025, 0.103, 0.101, 0.100, 0.0),
    (-0.060, 0.092, 0.098, 0.082, -0.002), (-0.088, 0.072, 0.092, 0.058, -0.006), (-0.108, 0.048, 0.082, 0.036, -0.010),
    (-0.121, 0.022, 0.064, 0.016, -0.012),
]


def head_dims(dz):
    if dz >= HEAD[0][0]:
        return HEAD[0][1:]
    for a, b in zip(HEAD, HEAD[1:]):
        if b[0] <= dz <= a[0]:
            t = (a[0] - dz) / (a[0] - b[0])
            return [u + (v - u) * t for u, v in zip(a[1:], b[1:])]
    return HEAD[-1][1:]


def on_head(body, angle, dz, grow=1.0, lift=0.0):
    """A point on the skull: angle 0 = front, positive toward +X (the character's left)."""
    c, k = body.head_c, body.head_k
    w, f, b, sh = head_dims(dz)
    co, sn = math.cos(angle), math.sin(angle)
    cs = math.copysign(abs(sn) ** (2 / 2.15), sn)
    cc = math.copysign(abs(co) ** (2 / 2.15), co)
    p = V(cs * w * k * grow, c.y + sh - (f if co > 0 else b) * cc * grow, c.z + dz * k)
    if lift:
        p += V(sn * lift, -co * lift, 0)
    return p


def jaw(body, dz):
    """Narrower chin for women, a squarer jaw for men."""
    t = smooth((-dz - 0.03) / 0.08)
    return 1.0 - 0.17 * t if body.female else 1.0 + 0.01 * t


def build_head(P, body, look):
    part = P.new("head", w_head(body))
    c, k = body.head_c, body.head_k
    skin = M(look["skin"])
    rows = catmull(HEAD, 5)
    rings_ = []
    male = not body.female
    for dz, w, f, b, sh in rows:
        pts = hring(c.z + dz * k, 0, c.y + sh, w * k * jaw(body, dz), f, b, 72, 2.15)
        for p in pts:   # sculpt the face: brow, eye sockets, nose, cheeks, lips, chin
            if p.y < c.y - 0.03:
                x, z = p.x / k, (p.z - c.z) / k
                ax = abs(x)
                out = (0.003 if male else 0.0018) * gauss(ax - 0.037, 0.028) * gauss(z - 0.03, 0.012)    # brow ridge
                out -= 0.006 * gauss(ax - 0.038, 0.019) * gauss(z - 0.004, 0.015)                         # eye sockets
                out += 0.0045 * gauss(ax - 0.038, 0.014) * gauss(z - 0.002, 0.010)                         # eyeballs
                out += 0.0072 * gauss(x, 0.0072) * gauss(z + 0.011, 0.022)                                 # bridge
                out += (0.0145 if male else 0.012) * gauss(x, 0.009) * gauss(z + 0.032, 0.0095)           # tip
                out += 0.004 * gauss(ax - 0.0105, 0.005) * gauss(z + 0.036, 0.0065)                      # nostrils
                out += 0.003 * gauss(ax - 0.062, 0.022) * gauss(z + 0.022, 0.022)                          # cheekbones
                out += 0.003 * gauss(x, 0.015) * gauss(z + 0.0615, 0.0042)                                # upper lip
                out -= 0.0028 * gauss(x, 0.018) * gauss(z + 0.0668, 0.0020)                                # mouth line
                out += 0.0032 * gauss(x, 0.013) * gauss(z + 0.0724, 0.0048)                                # lower lip
                out -= 0.0025 * gauss(x, 0.018) * gauss(z + 0.083, 0.005)                                  # under the lip
                out += (0.0065 if male else 0.0048) * gauss(x, 0.022) * gauss(z + 0.103, 0.012)           # chin
                p.y -= out * k
        rings_.append(pts)
    loft(part, rings_, skin)
    for side in (-1, 1):   # ears
        e = V(side * 0.106 * k, c.y + 0.014, c.z - 0.012)
        blob(part, e, 0.012, 0.022, 0.032, skin, 6, 10)
        blob(part, e + V(side * 0.008, -0.002, 0.0), 0.006, 0.012, 0.019, M(shade(look["skin"], 0.84)), 4, 8)
    t = body.top
    loft(part, [hring(z, 0, 0.008, r, r * 0.96, r, 20, 2.0) for z, r in
                ((t - 0.04, 0.058), (t + 0.01, 0.047 if body.female else 0.056), (c.z - 0.07, 0.044 if body.female else 0.052))], skin)
    return part


# --- the painted face ------------------------------------------------------------------

FACE_W, FACE_H = 0.24, 0.27   # meters covered by the texture
TEX = 1024


def paint_face(look, female):
    """Brows, big warm-brown eyes, a hint of nose, a small mouth, soft blush."""
    def rgb(h):
        h = h.lstrip("#")
        return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)])
    skin = rgb(look["skin"])
    img = np.empty((TEX, TEX, 4), dtype=np.float32)
    img[:, :, :3] = skin
    img[:, :, 3] = 1.0
    xs = (np.arange(TEX) + 0.5) / TEX * FACE_W - FACE_W / 2
    zs = FACE_H / 2 - (np.arange(TEX) + 0.5) / TEX * FACE_H
    X, Z = np.meshgrid(xs, zs)
    px = FACE_W / TEX

    def put(cov, color, alpha=1.0):
        a = (np.clip(cov, 0, 1) * alpha)[:, :, None]
        img[:, :, :3] = img[:, :, :3] * (1 - a) + color * a

    def ellipse(cx, cz, rx, rz, soft=1.0):
        d = np.sqrt(((X - cx) / rx) ** 2 + ((Z - cz) / rz) ** 2)
        return np.clip(0.5 - (d - 1.0) * min(rx, rz) / (px * soft), 0, 1)

    def curve(points, widths):
        """A tapered brush stroke through (x, z) points."""
        pts = catmull([(x, z, w) for (x, z), w in zip(points, widths)], 12)
        d = np.full(X.shape, 1.0)
        for (x0, z0, w0), (x1, z1, w1) in zip(pts, pts[1:]):
            vx, vz = x1 - x0, z1 - z0
            t = np.clip(((X - x0) * vx + (Z - z0) * vz) / max(vx * vx + vz * vz, 1e-12), 0, 1)
            d = np.minimum(d, np.sqrt((X - x0 - t * vx) ** 2 + (Z - z0 - t * vz) ** 2) - (w0 + (w1 - w0) * t))
        return np.clip(0.5 - d / px, 0, 1)

    shadow = skin * np.array([0.78, 0.64, 0.6])
    light = np.minimum(skin * 1.16 + 0.02, 1.0)
    lash = rgb("#1e100d")
    mature = look.get("mature", False)
    # soft painted light and shade
    put(np.exp(-((X / 0.03) ** 2) - ((Z - 0.055) / 0.025) ** 2), light, 0.35)           # forehead
    for side in (-1, 1):
        put(np.exp(-(((X - side * 0.056) / 0.022) ** 2) - ((Z + 0.034) / 0.016) ** 2), rgb("#cf5f4a"), 0.17)   # blush
        put(np.exp(-(((X - side * 0.05) / 0.02) ** 2) - ((Z + 0.018) / 0.01) ** 2), light, 0.3)                # cheek light
        put(np.exp(-(((X - side * 0.085) / 0.022) ** 2) - ((Z + 0.04) / 0.045) ** 2), shadow, 0.35)            # face sides
    for side in (-1, 1):
        ex, ez = side * 0.0385, 0.0025
        rx = 0.0188 if female else 0.0174
        rz = (0.0136 if female else 0.0116) * (0.9 if mature else 1.0)
        u = (X - ex) / rx
        tilt = side * u * 0.0014   # outer corner lifted
        top_z = ez + tilt + rz * np.clip(1.0 - np.abs(u) ** 2.2, 0, 1) * 0.98      # almond: high upper lid,
        bot_z = ez + tilt - rz * np.clip(1.0 - np.abs(u) ** 2.0, 0, 1) * 0.74      # flatter lower one
        eye = np.clip(0.5 + (top_z - Z) / px, 0, 1) * np.clip(0.5 + (Z - bot_z) / px, 0, 1) * (np.abs(u) < 1.0)
        put(np.exp(-(((X - ex) / (rx * 1.15)) ** 2) - ((Z - ez - 0.008) / 0.01) ** 2), shadow, 0.55)    # socket
        put(eye, rgb("#e9dbd3"))
        put(eye * np.clip((Z - (top_z - 0.0062)) / 0.0062, 0, 1), rgb("#9c7f78"), 0.75)                 # lid shadow
        ix, iz = ex - side * 0.0012, ez + 0.0002
        ir = 0.0108 if female else 0.0096
        put(ellipse(ix, iz, ir, ir * 1.06) * eye, rgb("#26100a"))
        grad = np.clip((iz + 0.002 - Z) / (ir * 0.9), 0, 1)[:, :, None]
        iris_m = (ellipse(ix, iz, ir * 0.86, ir * 0.92) * eye)[:, :, None]
        iris_col = rgb("#2a1008") * (1 - grad) + rgb("#7a4122") * grad
        img[:, :, :3] = img[:, :, :3] * (1 - iris_m) + iris_col * iris_m
        put(ellipse(ix, iz + 0.0004, ir * 0.45, ir * 0.5) * eye, rgb("#0f0604"))
        put(ellipse(ix - 0.0036, iz + 0.0042, 0.0029, 0.0029) * eye, rgb("#ffffff"))
        put(ellipse(ix + 0.0036, iz - 0.0045, 0.0014, 0.0014) * eye, rgb("#ffffff"), 0.85)
        top = ez + rz * 0.98
        inner, outer = ex - side * rx, ex + side * rx
        flick = 0.0036 if female else 0.0012
        put(curve([(inner, ez - 0.0016), (ex - side * rx * 0.55, top - rz * 0.2), (ex + side * rx * 0.1, top + 0.0004),
                   (ex + side * rx * 0.7, top - rz * 0.3 + 0.0006), (outer + side * 0.0022, ez + 0.0012 + flick)],
                  [0.0009, 0.0024, 0.0032 if female else 0.0028, 0.003 if female else 0.0025, 0.0005]), lash)
        put(curve([(ex - side * rx * 0.75, top + 0.0042), (ex, top + 0.0072), (ex + side * rx * 0.9, top + 0.0044)],
                  [0.0003, 0.0009, 0.0003]), shadow * 0.85, 0.85)                                        # lid crease
        put(curve([(ex - side * rx * 0.55, ez - rz * 0.6), (ex, ez - rz * 0.76), (ex + side * rx * 0.88, ez - rz * 0.26)],
                  [0.0002, 0.0006, 0.0009]), rgb("#4a251c"), 0.8)                                        # lower lash
        put(curve([(ex - side * rx * 0.5, ez - rz * 1.22), (ex + side * rx * 0.55, ez - rz * 1.12)], [0.0004, 0.0004]), light, 0.6)
        bz = 0.0305 if female else 0.0258
        thick = 0.0022 if female else 0.0037
        brow = [(side * 0.0162, bz - 0.0016), (side * 0.034, bz + 0.0038), (side * 0.05, bz + 0.0044), (side * 0.0645, bz - 0.0006)]
        put(curve(brow, [thick * 0.9, thick, thick * 0.75, 0.0004]), rgb(look.get("haircol", "#2b1a13")) * 0.9, 0.92)
        for i in range(9):   # a few brow hairs
            f_ = i / 8
            hx = side * (0.018 + 0.042 * f_)
            hz = bz + 0.0042 * math.sin(f_ * 2.4) - 0.001
            put(curve([(hx, hz - thick * 0.7), (hx + side * 0.0045, hz + thick * 0.9)], [0.0004, 0.0001]), rgb("#241510"), 0.55)
        if mature:
            put(curve([(side * 0.022, -0.04), (side * 0.032, -0.056), (side * 0.0325, -0.068)], [0.0002, 0.0006, 0.0002]), shadow, 0.38)
            put(curve([(side * 0.027, -0.0135), (side * 0.047, -0.0155)], [0.0002, 0.0004]), shadow, 0.35)
    # nose: bridge shade, wings, nostrils and a highlight on the tip
    for side in (-1, 1):
        put(curve([(side * 0.0105, 0.012), (side * 0.0082, -0.012), (side * 0.0098, -0.028)], [0.0004, 0.0021, 0.0008]), shadow, 0.32)
        put(curve([(side * 0.0138, -0.03), (side * 0.0158, -0.0365), (side * 0.0105, -0.0405)], [0.0003, 0.001, 0.0004]), shadow * 0.9, 0.75)
        put(ellipse(side * 0.0068, -0.0405, 0.0034, 0.0017, 2.0), shadow * 0.72, 0.9)
    put(curve([(-0.0052, -0.0425), (0.0, -0.0442), (0.0052, -0.0425)], [0.0003, 0.0011, 0.0003]), shadow, 0.8)
    put(np.exp(-((X / 0.0042) ** 2) - ((Z + 0.0295) / 0.0045) ** 2), light, 0.45)
    put(np.exp(-((X / 0.0022) ** 2) - ((Z + 0.01) / 0.016) ** 2), light, 0.4)
    # mouth: shaped upper and lower lips with a soft smile
    lip = rgb("#a24b45") if female else skin * np.array([0.8, 0.55, 0.54])
    mz = -0.0668
    wide = 0.0188 if female else 0.0196
    xx = X / wide
    inside = np.abs(xx) < 1.0
    line = mz + 0.0026 * np.abs(xx) ** 2.4 - 0.0006 * np.exp(-(X / 0.004) ** 2)
    bow = line + (0.0052 if female else 0.0038) * np.clip(1 - np.abs(xx) ** 1.7, 0, 1) - 0.0011 * np.exp(-(X / 0.0032) ** 2)
    low = line - (0.0078 if female else 0.0058) * np.clip(1 - np.abs(xx) ** 2.0, 0, 1)
    upper_lip = np.clip(0.5 + (bow - Z) / px, 0, 1) * np.clip(0.5 + (Z - line) / px, 0, 1) * inside
    lower_lip = np.clip(0.5 + (line - Z) / px, 0, 1) * np.clip(0.5 + (Z - low) / px, 0, 1) * inside
    if look.get("grin"):
        gw = 0.0235
        gx = X / gw
        g_top = mz + 0.0036 * np.abs(gx) ** 2.2 + 0.0006
        g_bot = g_top - 0.0098 * np.clip(1 - np.abs(gx) ** 2.0, 0, 1)
        mouth = np.clip(0.5 + (g_top - Z) / px, 0, 1) * np.clip(0.5 + (Z - g_bot) / px, 0, 1) * (np.abs(gx) < 1.0)
        put(mouth, rgb("#5a201c"))
        put(mouth * np.clip(0.5 + (Z - (g_top - 0.0064)) / px, 0, 1), rgb("#f7f0e8"))
        put(curve([(-gw, mz + 0.0048), (-gw * 0.5, mz + 0.0014), (0.0, mz + 0.0006), (gw * 0.5, mz + 0.0014), (gw, mz + 0.0048)],
                  [0.0003, 0.0011, 0.0012, 0.0011, 0.0003]), lip * 0.8, 0.85)
        put(curve([(-gw * 0.92, mz + 0.0026), (-gw * 0.5, mz - 0.0072), (0.0, mz - 0.0098), (gw * 0.5, mz - 0.0072), (gw * 0.92, mz + 0.0026)],
                  [0.0004, 0.0017, 0.0022, 0.0017, 0.0004]), lip, 0.8)
        for side in (-1, 1):
            put(curve([(side * 0.022, -0.043), (side * 0.0295, -0.054), (side * 0.029, -0.066)], [0.0002, 0.0007, 0.0002]), shadow, 0.4)
        upper_lip, lower_lip = upper_lip * 0, lower_lip * 0
    if look.get("mole"):
        put(ellipse(0.047, -0.05, 0.0019, 0.0019, 1.5), rgb("#3a211a"), 0.95)
    put(upper_lip, lip * 0.82, 0.92 if female else 0.65)
    put(lower_lip, lip, 0.9 if female else 0.55)
    put(np.exp(-((X / 0.0062) ** 2) - ((Z - mz + 0.004) / 0.0018) ** 2) * lower_lip, np.minimum(lip * 1.45, 1.0), 0.65)
    if not look.get("grin"):
        put(curve([(-wide * 1.04, mz + 0.0034), (-wide * 0.5, mz + 0.0002), (0.0, mz - 0.0004), (wide * 0.5, mz + 0.0002),
                   (wide * 1.04, mz + 0.0034)], [0.0002, 0.0009, 0.0007, 0.0009, 0.0002]), skin * np.array([0.45, 0.26, 0.25]))
    put(ellipse(0.0, mz - 0.0135, 0.012, 0.0035, 12.0), shadow, 0.4)
    put(curve([(-0.002, -0.0465), (-0.0028, -0.058)], [0.0003, 0.0008]), shadow, 0.25)   # philtrum
    put(curve([(0.002, -0.0465), (0.0028, -0.058)], [0.0003, 0.0008]), light, 0.35)
    put(np.exp(-((X / 0.016) ** 2) - ((Z + 0.1) / 0.01) ** 2), light, 0.3)               # chin
    put(np.clip((-Z - 0.108) / 0.02, 0, 1), shadow, 0.35)
    edge = np.clip((np.abs(X) - FACE_W * 0.42) / 0.012, 0, 1)                            # fade into plain skin
    put(np.maximum(edge, np.clip((np.abs(Z) - FACE_H * 0.43) / 0.012, 0, 1)), skin)
    image = bpy.data.images.new("face", TEX, TEX, alpha=True)
    image.pixels.foreach_set(np.flipud(img).astype(np.float32).ravel())
    image.pack()
    return image


# =======================================================================================
# Hair and headwear
# =======================================================================================

def hair_cap(part, body, mat, front, side_z, back, grow=1.07, count=56, rows=12, part_at=None):
    """The scalp: a solid cap down to a hairline."""
    c, k = body.head_c, body.head_k
    rings_ = []
    for i in range(rows):
        t = i / (rows - 1)
        pts = []
        for j in range(count):
            a = TAU * j / count - math.pi
            fr = max(0.0, math.cos(a))
            bk = max(0.0, -math.cos(a))
            low = side_z + (front - side_z) * fr ** 2.2 + (back - side_z) * bk ** 1.5
            if part_at is not None:   # a middle parting: the hairline rises in a soft peak
                low += 0.022 * math.exp(-((a - part_at) / 0.28) ** 2)
            dz = 0.127 + (low - 0.127) * t
            g = grow if i else 0.35
            w, f, b, sh = head_dims(min(dz, 0.121))
            co, sn = math.cos(a), math.sin(a)
            cs = math.copysign(abs(sn) ** (2 / 2.15), sn)
            cc = math.copysign(abs(co) ** (2 / 2.15), co)
            comb = 1.0 + 0.016 * math.sin(a * 17 + t * 3) * smooth(t * 1.5)   # strands
            pts.append(V(cs * w * k * g * comb, c.y + sh - (f if co > 0 else b) * cc * g * comb, c.z + dz * k + 0.006))
        rings_.append(pts)
    loft(part, rings_, mat, cap0=True, cap1=part.name.startswith("hair"))


def lock(part, points, width, mat, flat=0.42, taper=(0.75, 1.0, 0.8, 0.06)):
    """One chunky lock of hair along a path: flat in cross-section, pointed at the end."""
    hairy = part.name.startswith("hair")
    if hairy:
        width, flat = width * 1.18, min(0.8, flat * 1.35)
        taper = (0.8, 1.0, 0.82, 0.2)
    dense = catmull([tuple(p) for p in points], 8)
    n = len(dense)
    scales = []
    for i in range(n):
        t = i / (n - 1) * (len(taper) - 1)
        j = min(int(t), len(taper) - 2)
        scales.append(taper[j] + (taper[j + 1] - taper[j]) * (t - j))
    path = [Vector(p) for p in dense]
    mid = path[n // 2]
    out = V(mid.x, mid.y, 0)
    up = out.normalized() if out.length > 0.01 else V(0, -1, 0)
    sweep(part, path, [(width * flat * math.cos(TAU * i / 12), width * math.sin(TAU * i / 12)) for i in range(12)], mat,
          scales=scales, up=up)


def hair_paint(body):
    """Painted hair: fine streaks and a soft ring of light around the crown."""
    c = body.head_c

    def f(co, base):
        a = math.atan2(co.x - c.x, -(co.y - c.y))
        streak = 0.1 * math.sin(a * 17 + noise.noise(co * 14) * 2.5) + 0.04 * noise.noise(co * 40)
        ring_ = 0.55 * gauss(co.z - c.z - 0.088 - 0.008 * math.sin(a * 9), 0.014)
        return shade(base, max(0.72, 1.0 + streak + ring_ * (0.7 + streak * 2)))
    return f


def build_hair(P, body, look):
    style = look["hair"]
    hat = look.get("hat", "")
    helmet = "worn_helmet" in look["extras"]
    col = look.get("haircol", HAIR)
    # locks are melted into solid sculpted hair, then painted (all of it hides under a helmet)
    low = P.garment("hair_low", w_head(body), 0.0034, 6200, None, 3, "helmet_hide", hair_paint(body))
    high = P.garment("hair_high", w_head(body), 0.0034, 4200, None, 3, "helmet_hide", hair_paint(body))
    hair = M(col)
    hi = hair
    c = body.head_c

    def H(a, dz, lift=0.0, grow=1.07):
        return on_head(body, a, dz, grow, lift) + V(0, 0, 0.006)

    def sweepback(angles, end_a, end_dz, width, start_dz=0.088, lift=0.006):
        for i, a in enumerate(angles):
            mid_a = (a + end_a) / 2 if abs(a - end_a) < math.pi else a + (end_a - a) / 2
            lock(low, [H(a, start_dz - 0.01, 0.0, 1.03), H(a * 1.15, start_dz + 0.012, lift), H(mid_a, end_dz + 0.07, lift * 0.8),
                       H(end_a, end_dz, 0.004)], width, hi if i % 3 == 1 else hair, 0.3)

    if style == "crop":
        hair_cap(low, body, hair, 0.074, 0.012, -0.055, 1.055)
        for side in (-1, 1):
            lock(low, [H(side * 1.35, 0.045), H(side * 1.45, 0.0), H(side * 1.4, -0.035)], 0.014, hair)
    elif style == "fringe":   # thick, textured top falling over the forehead
        hair_cap(low, body, hair, 0.078, 0.012, -0.072, 1.08)
        for i, (a, end_a, drop) in enumerate(((1.0, 1.35, 0.034), (0.7, 0.62, 0.052), (0.5, 0.22, 0.046), (0.35, -0.15, 0.044),
                                              (0.15, -0.5, 0.05), (-0.15, -0.85, 0.048), (-0.5, -1.2, 0.034))):
            lock(high, [H(a * 0.5 + 2.6, 0.112, 0.0, 1.02), H(a, 0.128, 0.012), H((a + end_a) / 2, 0.092, 0.03), H(end_a, drop, 0.016)],
                 0.03, hi if i % 3 == 0 else hair, 0.48)
        for i, a in enumerate((1.5, 2.0, 2.5, math.pi, -2.5, -2.0, -1.5)):
            lock(low, [H(a * 0.9, 0.11, 0.0), H(a, 0.08, 0.022), H(a + 0.1, 0.01, 0.014), H(a + 0.18, -0.05 - 0.01 * (i % 2), 0.006)],
                 0.034, hi if i % 3 == 1 else hair, 0.45)
        for a, dz in ((0.9, 0.12), (-0.4, 0.132), (2.2, 0.128), (-1.8, 0.12), (0.1, 0.136)):   # loose spiky tips
            lock(high, [H(a, dz - 0.018, 0.004), H(a - 0.2, dz, 0.022), H(a - 0.45, dz - 0.006, 0.038)], 0.015, hair, 0.5)
        for side in (-1, 1):
            lock(low, [H(side * 1.15, 0.085, 0.008), H(side * 1.3, 0.035, 0.012), H(side * 1.2, -0.025, 0.004)], 0.02, hair, 0.35)
    elif style == "messy":
        hair_cap(low, body, hair, 0.078, 0.01, -0.075, 1.075)
        # a thick tousled top: locks from the crown, swept up and over
        crown = [(-0.9, 0.1, -1.5, 0.035), (-0.45, 0.11, -1.05, 0.052), (0.0, 0.118, -0.62, 0.058), (0.42, 0.112, -0.1, 0.06),
                 (0.85, 0.1, 0.45, 0.05), (1.35, 0.095, 1.05, 0.032), (-1.6, 0.095, -2.0, 0.022), (1.9, 0.095, 1.6, 0.025)]
        for i, (a, dz, end_a, droop) in enumerate(crown):
            lock(high, [H(a + 0.7, 0.108, 0.0, 1.02), H(a + 0.15, dz + 0.035, 0.012), H((a + end_a) / 2, dz + 0.008, 0.026),
                        H(end_a, dz - droop, 0.016)], 0.032, hi if i % 3 == 0 else hair, 0.5)
        for i, a in enumerate((1.9, 2.35, 2.8, math.pi, -2.8, -2.35, -1.9)):
            lock(low, [H(a * 0.9, 0.11, 0.0), H(a, 0.075, 0.022), H(a + 0.12, 0.0, 0.016), H(a + 0.2, -0.062 - 0.012 * (i % 2), 0.008)],
                 0.036, hi if i % 3 == 1 else hair, 0.45)
        for side in (-1, 1):
            lock(low, [H(side * 1.2, 0.085, 0.006), H(side * 1.3, 0.03, 0.012), H(side * 1.18, -0.032, 0.004)], 0.02, hair, 0.35)
    elif style in ("rider_bun", "low_bun", "tied_bob"):
        hair_cap(low, body, hair, 0.088, -0.004, -0.07, 1.13, part_at=0.28)
        if not hat:
            sweepback((0.42, 0.9), 2.55, -0.02, 0.027, 0.078, 0.003)
            sweepback((0.16, -0.38, -0.95), -2.55, -0.02, 0.03, 0.08, 0.003)
        for side in (-1, 1):   # loose strands framing the face
            long = 0.1 if style != "low_bun" else 0.062
            lock(low, [H(side * (0.9 if hat else 0.4), 0.055 if hat else 0.098, 0.004), H(side * 0.98, 0.04, 0.015), H(side * 1.1, -0.012, 0.017),
                       H(side * 0.98, -long, 0.012)], 0.015, hair, 0.35)
        if not hat:   # side-swept bangs across the forehead
            for a0, a1, drop in ((0.45, -0.25, 0.058), (0.4, -0.75, 0.048), (0.2, -1.05, 0.032), (0.5, 0.95, 0.04)):
                lock(low, [H(a0, 0.1, 0.0), H((a0 + a1) / 2, 0.09, 0.012), H(a1, drop, 0.012)], 0.022, hair, 0.34)
        if style == "low_bun":
            at = V(0, c.y + 0.125, c.z - 0.048)
            blob(low, at, 0.062, 0.048, 0.052, hair, 9, 18)
        elif style == "rider_bun":
            at = V(0, c.y + 0.085, c.z + 0.108)
            blob(high, at, 0.062, 0.056, 0.058, hair, 9, 18)
        else:
            at = V(0, c.y + 0.112, c.z - 0.05)
            blob(low, at, 0.052, 0.04, 0.042, hair, 8, 16)
            for side in (-1, 1):   # shoulder-length ends
                for a, drop in ((1.55, 0.12), (2.0, 0.14), (2.5, 0.13)):
                    lock(low, [H(side * a, 0.03, 0.006), H(side * a, -0.05, 0.022), H(side * (a + 0.05), -drop, 0.012),
                               H(side * (a - 0.2), -drop - 0.025, -0.004)], 0.033, hair, 0.4)
        bun_part = high if style == "rider_bun" else low
        r = 0.052 if style != "tied_bob" else 0.044
        for i in range(5):   # coils wound around the bun
            a0 = TAU * i / 5
            coil = [at + V(math.cos(a0 + t) * r * (1 - t * 0.12), 0.012 + t * 0.012, math.sin(a0 + t) * r * 0.9 * (1 - t * 0.12))
                    for t in (0.0, 0.8, 1.6, 2.4)]
            lock(bun_part, coil, 0.016, hi if i % 2 else hair, 0.7)
        if style == "rider_bun":
            for a, dz in ((2.4, -0.1), (-2.5, -0.09), (3.0, -0.11)):
                lock(low, [at + V(0, -0.012, -0.012), H(a, -0.05, 0.024), H(a * 0.98, dz, 0.018)], 0.012, hair)
    elif style == "short_bob":   # worn under a helmet: only the ends show below it
        hair_cap(low, body, hair, 0.08, -0.02, -0.08, 1.04, part_at=0.25)
        for side in (-1, 1):
            for a, drop in ((1.35, 0.12), (1.85, 0.125), (2.4, 0.12)):
                lock(low, [H(side * a, -0.045, -0.004), H(side * a, -0.085, 0.008), H(side * (a - 0.12), -drop - 0.012, 0.0)],
                     0.026, hair, 0.4)

    # headwear
    if hat == "cap":
        col, dark = M(look["hatcol"]), M(shade(look["hatcol"], 0.78))
        cap = P.new("cap", w_head(body), "helmet_hide")
        hair_cap(cap, body, col, 0.064, 0.036, 0.018, 1.15, rows=10)
        blob(cap, (0, c.y + 0.004, c.z + 0.153), 0.011, 0.011, 0.007, col, 4, 10)
        rows_top, rows_bot = [], []
        for i in range(15):
            a = -1.02 + 2.04 * i / 14
            base = H(a, 0.064, 0.0, 1.145)
            reach = 0.078 * math.cos(a * 1.25)
            tip = base + V(math.sin(a) * reach * 0.35, -reach, -0.012)
            rows_top.append((cap.v(base), cap.v(tip)))
            rows_bot.append((cap.v(base - V(0, 0, 0.01)), cap.v(tip - V(0, 0, 0.007))))
        for i in range(14):
            (a0, a1), (b0, b1) = rows_top[i], rows_top[i + 1]
            (c0, c1), (d0, d1) = rows_bot[i], rows_bot[i + 1]
            cap.f((a0, b0, b1, a1), col, False)
            cap.f((c0, c1, d1, d0), dark, False)
            cap.f((a1, b1, d1, c1), dark, False)
        for (a0, a1), (c0, c1) in ((rows_top[0], rows_bot[0]), (rows_top[-1], rows_bot[-1])):
            cap.f((a0, a1, c1, c0), col, False)
        front = H(0.0, 0.1, 0.0, 1.17)
        gold = M("#c9a24a" if "badge" in look["extras"] else "#c98f5a")
        blob(cap, front + V(0, 0.001, 0), 0.016, 0.006, 0.018, gold, 5, 12)
    elif hat == "kerchief":
        col = M(look["hatcol"])
        cloth = P.new("kerchief", w_head(body), "helmet_hide")
        hair_cap(cloth, body, col, 0.088, 0.04, -0.02, 1.15, rows=10)
        blob(cloth, (0, c.y + 0.132, c.z - 0.004), 0.025, 0.018, 0.019, col, 5, 12)
        for s in (-1, 1):
            strip(cloth, [(s * 0.012, c.y + 0.136, c.z - 0.01), (s * 0.036, c.y + 0.15, c.z - 0.045), (s * 0.052, c.y + 0.15, c.z - 0.09)],
                  0.016, col, up=V(0, 1, 0), scales=None)
    if hat == "straw":
        straw, tape = M(look["hatcol"]), M("#6b4630")
        sh = P.new("straw", w_head(body), "helmet_hide")
        c_ = body.head_c
        for rows_, cap0 in (((0.168, 0.05), (0.158, 0.105), (0.12, 0.128), (0.066, 0.136)), True), (((0.072, 0.134), (0.058, 0.215), (0.048, 0.213), (0.06, 0.134)), False):
            loft(sh, [hring(c_.z + dz, 0, c_.y + 0.004, r, r, r * 1.05, 36, 2.0) for dz, r in rows_], straw, cap0=cap0, cap1=False)
        loft(sh, [hring(c_.z + dz, 0, c_.y + 0.004, r, r, r * 1.05, 36, 2.0) for dz, r in ((0.1, 0.139), (0.076, 0.141))], tape, cap0=False, cap1=False)
    if helmet:
        worn = P.new("worn_helmet", w_head(body), "helmet_hide")
        helmet_shape(worn, V(0, c.y + 0.004, c.z + 0.018), 1.0)
    return hair


def helmet_shape(part, c, s):
    """An open-face motorcycle helmet centered on c."""
    shell, trim, pad = M("#8b8c90"), M("#34343a"), M("#232226")
    rows = []
    for i in range(14):
        t = i / 13
        pts = []
        for j in range(48):
            a = TAU * j / 48 - math.pi
            fr = max(0.0, math.cos(a))
            low_deg = 124 - 62 * smooth((fr - 0.45) / 0.35)   # open over the face
            th = math.radians(2 + (low_deg - 2) * t)
            pts.append(c + V(math.sin(th) * math.sin(a) * 0.14 * s, -math.sin(th) * math.cos(a) * 0.15 * s, math.cos(th) * 0.148 * s))
        rows.append(pts)
    loft(part, rows, shell, cap0=True, cap1=False)
    sweep(part, rows[-1] + [rows[-1][0]], circle(0.009 * s, 8), trim, caps=False)
    for side in (-1, 1):
        blob(part, c + V(side * 0.134 * s, 0.0, 0.002), 0.012 * s, 0.026 * s, 0.026 * s, trim, 5, 12)
        strip(part, [tuple(c + V(side * 0.12 * s, -0.01, -0.07 * s)), tuple(c + V(side * 0.085 * s, -0.055 * s, -0.125 * s)),
                     tuple(c + V(0, -0.085 * s, -0.142 * s))], 0.007, pad, up=V(side, 0, 0))
    visor = [c + V(math.sin(a) * 0.134 * s, -math.cos(a) * 0.146 * s, 0.075 * s) for a in np.linspace(-0.9, 0.9, 20)]
    sweep(part, visor, rrect(0.006 * s, 0.014 * s, n=8), trim, up=V(0, -1, 0))


# =======================================================================================
# Clothes details and things they carry
# =======================================================================================

def build_extras(P, body, look):
    ex = look["extras"]
    t, hips = body.top, body.hips_z
    female = body.female
    trim, top = M(look["trim"]), M(look["top_col"])
    dark, metal, gold, white = M("#252428"), M("#b8b2a6"), M("#c9a24a"), M("#ece7dd")
    chest = P.new("chest", w_torso(body))
    waist = P.new("waist", lambda co: spine_weights(body, co.z))

    if "collar" in ex:
        col = M(shade(look["top_col"], 1.1))
        for side in (-1, 1):
            quad = [(0.006, t - 0.004), (0.072, t - 0.006), (0.056, t - 0.068), (0.008, t - 0.036)]
            front = [chest.v((side * x, body.front(x, z) - 0.012, z)) for x, z in quad]
            back = [chest.v((side * x, body.front(x, z) - 0.002, z)) for x, z in quad]
            chest.f(front if side < 0 else front[::-1], col, False)
            for i in range(4):
                j = (i + 1) % 4
                chest.f((front[i], front[j], back[j], back[i]), col, False)
        front_strip(chest, body, [(0.0, t - 0.04), (0.0, hips + 0.07)], 0.012, trim, 0.003)
        for i in range(4):
            z = t - 0.07 - i * 0.082
            blob(chest, (0, body.front(0, z) - 0.008, z), 0.005, 0.004, 0.005, M("#33343c"), 3, 8)
    if "pockets" in ex:
        z = t - (0.15 if female else 0.165)
        for side in (-1, 1):
            x = side * (0.07 if female else 0.088)
            y = body.front(x, z) - 0.004
            rbox(chest, (x, y, z - 0.012), (0.066, 0.012, 0.062), trim if female else top, bevel=0.005, segs=1)
            rbox(chest, (x, y - 0.006, z + 0.024), (0.07, 0.01, 0.022), trim, bevel=0.004, segs=1)
    if "badge" in ex:
        z = t - (0.1 if female else 0.11)
        blob(chest, (0.075, body.front(0.075, z) - 0.012, z), 0.017, 0.006, 0.02, gold, 5, 10)
        z2 = z + 0.003
        rbox(chest, (-0.075, body.front(0.075, z2) - 0.009, z2), (0.05, 0.007, 0.014), white, bevel=0.002, segs=1)
    if "stripe" in ex or "rider" in ex:
        z = body.shoulder.z - (0.1 if "rider" in ex else 0.125)
        band(chest, body, z, 0.034 if "rider" in ex else 0.022, white if "rider" in ex else M("#9aa0aa"), 0.012)
    if "rider" in ex:
        z = body.shoulder.z - 0.045
        x = 0.07
        for dx, dz, r in ((-0.012, 0.0, 0.011), (0.012, 0.0, 0.011), (0.0, 0.01, 0.007)):   # the little logo
            blob(chest, (x + dx, body.front(x + dx, z + dz) - 0.012, z + dz), r, 0.004, r, white, 4, 10)
        for side in (-1, 1):   # slanted hand pockets
            front_strip(waist, body, [(side * 0.055, hips + 0.2), (side * 0.105, hips + 0.11)], 0.006, trim, 0.016)
    if "hand_zip" in ex:
        for side in (-1, 1):
            front_strip(waist, body, [(side * 0.05, hips + 0.2), (side * 0.11, hips + 0.1)], 0.006, trim, 0.012)
            front_strip(chest, body, [(side * 0.028, t - 0.03), (side * 0.032, t - 0.16)], 0.004, white, 0.017)   # drawstrings
    if "hood" in ex or look["top"] == "hoodie":
        hood = P.new("hood", w_torso(body))
        rows = []
        for z, w, f, b, cy in ((t + 0.04, 0.05, 0.016, 0.026, 0.07), (t + 0.018, 0.098, 0.03, 0.062, 0.076),
                               (t - 0.035, 0.128, 0.042, 0.084, 0.078), (t - 0.095, 0.11, 0.036, 0.066, 0.074),
                               (t - 0.14, 0.055, 0.018, 0.03, 0.07)):
            rows.append(hring(z, 0, cy + (0.008 if female else 0.012), w * (0.92 if female else 1.04), f, b, 28))
        loft(hood, rows, top)
        for side in (-1, 1):   # folds of the hood coming around the neck
            lock(hood, [(side * 0.045, 0.075, t + 0.026), (side * 0.085, 0.01, t + 0.008), (side * 0.055, -0.062, t - 0.028),
                        (side * 0.022, body.front(0.022, t - 0.07) - 0.008, t - 0.07)], 0.022, top, 0.55, (0.9, 1.0, 0.75, 0.35))
    if "flag" in ex or "patch" in ex:
        # on the right sleeve, facing out
        s, e, _w = body.arm(-1)
        d = (e - s).normalized()
        out = V(-math.cos(ARM_OUT), 0, -math.sin(ARM_OUT))
        out = (out + V(0, -0.75, 0)).normalized()
        patch = P.new("patch", w_arm(body, -1))
        mid = s + d * 0.115 + out * (body.arm_r * 1.19)
        along = out.cross(d).normalized()
        if along.y > 0:
            along = -along

        def pt(u, v, lift=0.0):
            return mid + along * u + d * v + out * lift

        def quad(pts_, mat, lift):
            vs = [patch.v(pt(u, v, lift)) for u, v in pts_]
            face = patch.f(vs, mat, False)
            face.normal_update()
            if face.normal.dot(out) < 0:
                face.normal_flip()
        if "flag" in ex:
            quad([(-0.033, -0.03), (0.033, -0.03), (0.033, 0.0), (-0.033, 0.0)], M("#1747a8"), 0.004)
            quad([(-0.033, 0.0), (0.033, 0.0), (0.033, 0.03), (-0.033, 0.03)], M("#cc2530"), 0.004)
            quad([(-0.033, -0.03), (0.004, 0.0), (-0.033, 0.03)], white, 0.006)
            quad([(-0.026, -0.004), (-0.021, -0.008), (-0.016, 0.0), (-0.021, 0.008)], gold, 0.008)
        else:
            quad([(-0.026, -0.028), (0.026, -0.028), (0.0, 0.032)], M("#7a4f9a"), 0.004)
    if "patches" in ex:
        for side in (-1, 1):
            s, e, _w = body.arm(side)
            d = (e - s).normalized()
            out = V(side * math.cos(ARM_OUT), 0, -math.sin(-ARM_OUT))
            patch = P.new("patch", w_arm(body, side))
            at = s + d * 0.075 + out * (body.arm_r * 1.12)
            blob(patch, at, 0.008, 0.027, 0.03, M("#2c3552"), 6, 14)
            blob(patch, at + out * 0.006, 0.004, 0.015, 0.017, gold, 5, 10)
    if "glasses" in ex:
        c, k = body.head_c, body.head_k
        frame = M("#76706a")
        glasses = P.new("glasses", w_rigid("Head"))
        y = c.y - 0.117 * k
        for side in (-1, 1):
            mid = V(side * 0.043 * k, y, c.z + 0.002)
            rim = [mid + V(math.cos(q) * 0.031 * k, 0.007 * k * max(0.0, math.cos(q) * side), math.sin(q) * 0.027 * k)
                   for q in np.linspace(0, TAU, 33)]
            sweep(glasses, rim, circle(0.0017, 6), frame, caps=False, up=V(0, -1, 0))
            sweep(glasses, [mid + V(side * 0.03 * k, 0.006, 0.008), V(side * 0.108 * k, c.y - 0.06 * k, c.z + 0.008),
                            V(side * 0.116 * k, c.y + 0.012, c.z + 0.002), V(side * 0.112 * k, c.y + 0.035, c.z - 0.02)],
                  circle(0.0017, 6), frame, up=V(0, 0, 1))
        sweep(glasses, [V(-0.013 * k, y, c.z + 0.008), V(0, y - 0.006, c.z + 0.015), V(0.013 * k, y, c.z + 0.008)],
              circle(0.0016, 6), frame, up=V(0, -1, 0))
    if "lanyard" in ex:
        cord = M("#31508f")
        for side in (-1, 1):
            front_strip(chest, body, [(side * 0.05, t - 0.012), (side * 0.028, t - 0.13), (0.004 * side, t - 0.235)], 0.006, cord, 0.017)
        z = t - 0.275
        rbox(chest, (0, body.front(0, z) - 0.02, z), (0.056, 0.008, 0.074), white, bevel=0.004, segs=1)
        rbox(chest, (0, body.front(0, z) - 0.025, z + 0.012), (0.03, 0.004, 0.028), cord, bevel=0.001, segs=1)
    if "watch" in ex:
        _s, e, w = body.arm(-1)
        d = (w - e).normalized()
        watch = P.new("watch", w_arm(body, -1))
        loft(watch, path_rings([w - d * 0.038, w - d * 0.018], [body.arm_r * 0.5, body.arm_r * 0.49], 14), M("#2e2628"), cap0=False, cap1=False)
    if "belt" in ex:
        band(waist, body, hips + 0.045, 0.034, M("#4a3a30"), 0.007)
        rbox(waist, (0, body.front(0, hips + 0.045) - 0.012, hips + 0.045), (0.036, 0.01, 0.028), metal, bevel=0.004, segs=1)
    if "duty_belt" in ex:
        band(waist, body, hips + 0.048, 0.055, dark, 0.012)
        rbox(waist, (0, body.front(0, hips + 0.048) - 0.019, hips + 0.048), (0.052, 0.012, 0.042), metal, bevel=0.006, segs=1)
        w = body.at(hips + 0.03)[0]
        for x, y, sz in ((-w * 0.99, -0.035, (0.045, 0.07, 0.1)), (w * 0.99, -0.035, (0.045, 0.06, 0.085)),
                         (w * 0.6, None, (0.055, 0.036, 0.08)), (-w * 0.62, None, (0.045, 0.034, 0.075))):
            yy = y if y is not None else body.front(x, hips + 0.03) - 0.022
            rbox(waist, (x, yy, hips + 0.022), sz, dark, bevel=0.012, segs=2)
            rbox(waist, (x, yy - sz[1] * 0.5, hips + 0.022 + sz[2] * 0.22), (sz[0] * 0.9, 0.008, sz[2] * 0.3), M("#35343a"), bevel=0.003, segs=1)
    if "apron" in ex:
        col = M(look["apron"])
        edge = M(shade(look["apron"], 0.78))
        apron = P.new("apron", w_skirt(body))
        bib, hem, waist_z = body.shoulder.z - 0.085, 0.47, body.torso[2][0]
        grid_f, grid_b = [], []
        for i in range(22):
            z = bib - (bib - hem) * i / 21
            half = (0.085 if female else 0.095) + 0.02 * smooth((bib - z) / (bib - waist_z))
            if z <= waist_z:
                half = min(0.178, 0.135 + (waist_z - z) * 0.2)
            row_f, row_b = [], []
            for j in range(13):
                x = -half + 2 * half * j / 12
                if z > hips:
                    y = body.front(x, z) - 0.014
                else:
                    y = -(body.at(hips)[1] + 0.03) + 0.05 * (x / half) ** 2 - 0.006 * math.sin(x * 95) * smooth((hips - z) / 0.2)
                row_f.append(apron.v((x, y, z)))
                row_b.append(apron.v((x, y + 0.009, z)))
            grid_f.append(row_f)
            grid_b.append(row_b)
        for i in range(21):
            for j in range(12):
                apron.f((grid_f[i][j], grid_f[i][j + 1], grid_f[i + 1][j + 1], grid_f[i + 1][j]), col)
                apron.f((grid_b[i][j + 1], grid_b[i][j], grid_b[i + 1][j], grid_b[i + 1][j + 1]), edge)
        for i in range(21):
            apron.f((grid_f[i][0], grid_f[i + 1][0], grid_b[i + 1][0], grid_b[i][0]), edge, False)
            apron.f((grid_f[i + 1][12], grid_f[i][12], grid_b[i][12], grid_b[i + 1][12]), edge, False)
        for j in range(12):
            apron.f((grid_f[0][j + 1], grid_f[0][j], grid_b[0][j], grid_b[0][j + 1]), edge, False)
            apron.f((grid_f[21][j], grid_f[21][j + 1], grid_b[21][j + 1], grid_b[21][j]), edge, False)
        for side in (-1, 1):   # neck straps
            front_strip(apron, body, [(side * 0.075, bib), (side * 0.055, t - 0.012)], 0.011, edge, 0.014)
        band(apron, body, waist_z, 0.026, edge, 0.016)
    if "straps" in ex and "backpack" not in ex:
        for side in (-1, 1):
            x = side * body.shoulder.x * 0.58
            strip(chest, [(x * 0.9, body.back(x, t - 0.09) + 0.008, t - 0.09), (x, 0.012, body.shoulder.z + 0.05),
                          (x, body.front(x, t - 0.09) - 0.014, t - 0.09), (x, body.front(x, hips + 0.1) - 0.012, hips + 0.1)], 0.014, dark)

    if "backpack" in ex:
        col, edge = M(look["bag"]), M(shade(look["bag"], 0.72))
        pack = P.new("pack", lambda co: spine_weights(body, max(co.z, body.hips_z + 0.14)))
        big = "rider" in ex
        zc = body.shoulder.z - 0.19
        depth = 0.15 if big else 0.118
        y = body.back(0, zc) + depth * 0.5 - 0.004
        wide = (0.27 if big else 0.245) * (0.9 if female else 1.04)
        rbox(pack, (0, y, zc), (wide, depth, 0.36 if big else 0.32), col, bevel=0.056, segs=4)
        rbox(pack, (0, y + depth * 0.5, zc - 0.062), (wide * 0.78, 0.042, 0.15), edge, bevel=0.019, segs=3)
        rbox(pack, (0, y, zc + (0.17 if big else 0.15)), (wide * 0.7, depth * 0.8, 0.05), col, bevel=0.022, segs=3)
        for side in (-1, 1):
            if big:
                rbox(pack, (side * wide * 0.53, y, zc - 0.05), (0.04, 0.1, 0.17), edge, bevel=0.018, segs=2)
            x = side * body.shoulder.x * 0.6
            strip(pack, [(x * 0.9, y - depth * 0.45, zc + 0.12), (x, 0.03, body.shoulder.z + 0.058),
                         (x, body.front(x, t - 0.075) - 0.022, t - 0.075), (x * 1.06, body.front(x, t - 0.18) - 0.022, t - 0.18),
                         (x * 1.28, body.front(x * 1.28, zc - 0.08) - 0.016, zc - 0.08),
                         (x * 1.3, 0.0, zc - 0.13), (x * 0.9, y - depth * 0.45, zc - 0.13)], 0.019, edge, thick=0.006)
            rbox(pack, (x * 1.05, body.front(x, t - 0.19) - 0.031, t - 0.19), (0.032, 0.012, 0.024), dark, bevel=0.003, segs=1)

    if "shoulder_bag" in ex or "tote" in ex or "sling_bag" in ex:
        col, edge = M(look["bag"]), M(shade(look["bag"], 0.75))
        bag = P.new("bag", lambda co: {"Hips": 1.0} if co.z < hips + 0.14 else spine_weights(body, co.z))
        w = body.at(hips + 0.1)[0]
        if "sling_bag" in ex:   # across the chest, resting on the right hip
            bx, bz = -(w + 0.045), hips + 0.035
            rbox(bag, (bx, 0.01, bz), (0.08, 0.2, 0.185), col, bevel=0.034, segs=3)
            rbox(bag, (bx - 0.032, 0.01, bz + 0.035), (0.03, 0.205, 0.095), edge, bevel=0.012, segs=2)
            ox = body.shoulder.x * 0.6
            strip(bag, [(bx, -0.055, bz + 0.085), (-w * 0.6, body.front(w * 0.6, hips + 0.17) - 0.016, hips + 0.17),
                        (0.0, body.front(0, t - 0.17) - 0.018, t - 0.17), (ox, body.front(ox, t - 0.065) - 0.018, t - 0.065),
                        (ox, 0.02, body.shoulder.z + 0.052), (ox * 0.5, body.back(ox * 0.5, t - 0.13) + 0.012, t - 0.13),
                        (-w * 0.6, body.back(w * 0.6, hips + 0.17) + 0.012, hips + 0.17), (bx, 0.07, bz + 0.085)], 0.017, edge)
        else:
            tote = "tote" in ex
            side = 1
            bz = hips + (0.01 if tote else 0.095)
            bx = side * (w + 0.058)
            sx = side * body.shoulder.x * 0.8
            if tote:
                rows = [hring(bz + dz, bx + 0.004, 0.0, hw, d, d, 24, 4.5) for dz, hw, d in
                        ((-0.15, 0.036, 0.112), (-0.12, 0.05, 0.128), (0.06, 0.044, 0.118), (0.135, 0.024, 0.108))]
                loft(bag, rows, col)
            else:
                rows = [hring(bz + dz, bx, 0.012, hw, d, d, 24, 3.0) for dz, hw, d in
                        ((-0.12, 0.025, 0.08), (-0.095, 0.05, 0.12), (-0.01, 0.055, 0.122), (0.08, 0.038, 0.095), (0.11, 0.018, 0.06))]
                loft(bag, rows, col)
                rbox(bag, (bx + 0.03, 0.012, bz + 0.025), (0.034, 0.19, 0.085), edge, bevel=0.014, segs=2)
            for dy in ((-0.0, ) if not tote else (-0.008, 0.012)):
                strip(bag, [(bx, -0.072 + dy, bz + 0.085), (sx, body.front(sx, t - 0.12) - 0.022 + dy, t - 0.12),
                            (sx, 0.004 + dy, body.shoulder.z + 0.056), (sx, body.back(sx, t - 0.12) + 0.018 + dy, t - 0.12),
                            (bx, 0.08 + dy, bz + 0.085)], 0.01 if tote else 0.014, edge if not tote else col)
    if "held_helmet" in ex:
        # hangs from the right hand by its chin strap, so it swings with the arm
        _s, e, w = body.arm(-1)
        d = (w - e).normalized()
        grip = w + d * 0.075
        held = P.new("held_helmet", w_rigid("RightHand"), "helmet_hide")
        center = grip + V(-0.045, 0.0, -0.165)
        helmet_shape(held, center, 0.96)
        strip(held, [tuple(grip + V(0, -0.03, 0)), tuple(center + V(0.0, -0.075, 0.12))], 0.007, dark, up=V(1, 0, 0))


# =======================================================================================
# Assembly, vertex colors, rig, export
# =======================================================================================

def make_materials(face_image):
    def principled(name):
        m = bpy.data.materials.new(name)
        try:
            m.use_nodes = True
        except Exception:
            pass
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Roughness"].default_value = 0.82
        b.inputs["Metallic"].default_value = 0.0
        return m, b
    body, b = principled("Body")
    node = body.node_tree.nodes.new("ShaderNodeVertexColor")
    node.layer_name = "Col"
    body.node_tree.links.new(node.outputs["Color"], b.inputs["Base Color"])
    face, fb = principled("Face")
    tex = face.node_tree.nodes.new("ShaderNodeTexImage")
    tex.image = face_image
    tex.extension = "EXTEND"
    face.node_tree.links.new(tex.outputs["Color"], fb.inputs["Base Color"])
    return body, face


def to_object(part, rule, body, mats, spec):
    """Build one part, give it UVs, vertex colors and bone weights."""
    obj = part.build(sharp_deg=55.0)
    names = [m.name for m in obj.data.materials]
    vcol = None
    if spec:   # melted garments are one color each
        melt(obj, spec)
        me = obj.data
        me.materials.clear()
        me.materials.append(bpy.data.materials[names[0]])
        paint = spec["paint"]
        base = names[0]
        top_z = body.top
        cache = {}

        def hexed(h):
            if h not in cache:
                cache[h] = srgb_to_linear(h)
            return cache[h]
        if paint:
            vcol = [hexed(paint(v.co, base)) for v in me.vertices]
        else:   # a gentle top-to-bottom gradient, like a painted figure
            vcol = [hexed(shade(base, 0.9 + 0.17 * clamp01(v.co.z / top_z))) for v in me.vertices]
        colors = [None] * len(me.polygons)
    else:
        me = obj.data
        colors = [srgb_to_linear(names[poly.material_index]) for poly in me.polygons]
    attr = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
    if not me.uv_layers:
        me.uv_layers.new(name="UVMap")
    attr = me.color_attributes["Col"]   # (adding layers moves the data: look it up again)
    uv = me.uv_layers["UVMap"].data
    c, k = body.head_c, body.head_k
    is_head = part.name == "head"
    skin_name = None
    on_face = []
    if is_head:
        skin_name = names[0]
    for poly in me.polygons:
        mid = poly.center
        face = (is_head and names[poly.material_index] == skin_name and mid.y < c.y - 0.035
                and abs(mid.x) < 0.095 * k and -0.118 < (mid.z - c.z) / k < 0.075)
        on_face.append(face)
        for li in poly.loop_indices:
            co = me.vertices[me.loops[li].vertex_index].co
            attr.data[li].color = (1.0, 1.0, 1.0, 1.0) if face else (vcol[me.loops[li].vertex_index] if vcol else colors[poly.index])
            if face:
                uv[li].uv = (0.5 + co.x / k / FACE_W, 0.5 + (co.z - c.z) / k / FACE_H)
            else:
                uv[li].uv = (0.01, 0.01)
    me.materials.clear()
    me.materials.append(mats[0])
    me.materials.append(mats[1])
    for poly in me.polygons:
        poly.material_index = 1 if on_face[poly.index] else 0
    groups = {}
    for v in me.vertices:
        for name, w in rule(v.co).items():
            if w > 0.01:
                if name not in groups:
                    groups[name] = obj.vertex_groups.new(name=name)
                groups[name].add([v.index], w, "REPLACE")
    return obj


def join(objs, name):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()
    out = objs[0]
    out.name = name
    out.data.name = name
    return out


def bake_shading(meshes):
    """Paint soft shadows into the vertex colors (under the chin, in folds, below hems, between
    layers) plus a gentle top light, so flat colors read as rounded, detailed forms."""
    verts, polys = [], []
    for obj in meshes:
        base = len(verts)
        verts += [v.co.copy() for v in obj.data.vertices]
        polys += [[base + i for i in p.vertices] for p in obj.data.polygons]
    tree = BVHTree.FromPolygons(verts, polys)
    rays = []
    for i in range(26):   # an even fan over a hemisphere around +Z
        z = 1.0 - (i + 0.5) / 26 * 0.92
        a = i * 2.39996
        rays.append(Vector((math.cos(a) * math.sqrt(1 - z * z), math.sin(a) * math.sqrt(1 - z * z), z)))
    for obj in meshes:
        me = obj.data
        light = []
        for v in me.vertices:
            n = v.normal.copy()
            turn = Vector((0, 0, 1)).rotation_difference(n)
            start = v.co + n * 0.0025
            hit = 0.0
            for r in rays:
                loc, _nrm, _i, dist = tree.ray_cast(start, turn @ r, 0.11)
                if loc is not None:
                    hit += 1.0 - 0.6 * dist / 0.11
            occ = hit / len(rays)
            light.append((1.0 - 0.6 * min(occ, 0.85)) * (0.9 + 0.1 * n.z))
        near = [[] for _ in me.vertices]
        for edge in me.edges:
            a, b = edge.vertices
            near[a].append(b)
            near[b].append(a)
        soft = [(light[i] * 2 + sum(light[j] for j in around) / len(around)) / 3 if around else light[i]
                for i, around in enumerate(near)]
        attr = me.color_attributes["Col"]
        for poly in me.polygons:
            for li in poly.loop_indices:
                k = soft[me.loops[li].vertex_index]
                c = attr.data[li].color
                # shadows lean warm, like the painted references
                attr.data[li].color = (c[0] * min(1.0, k * 1.06), c[1] * k, c[2] * k * 0.98, 1.0)


def make_armature(bones):
    data = bpy.data.armatures.new("Armature")
    arm = bpy.data.objects.new("Armature", data)
    bpy.context.collection.objects.link(arm)
    bpy.ops.object.select_all(action="DESELECT")
    arm.select_set(True)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    for name, (head, tail, _parent) in bones.items():
        eb = data.edit_bones.new(name)
        eb.head, eb.tail = head, tail
    for name, (_head, _tail, parent) in bones.items():
        if parent:
            data.edit_bones[name].parent = data.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    return arm


def out_path(name):
    if name.startswith("rider_"):
        return os.path.join(CHAR_DIR, name + ".glb")
    return os.path.join(CHAR_DIR, "npc", name + ".glb")


def build(name):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    look = LOOKS[name]
    female = name.endswith("_f") or name in ("nanay", "rider_female")
    body = Body(female, look)
    P = Pieces()
    build_torso(P, body, look)
    for side in (1, -1):
        build_arm(P, body, look, side)
        if look["legs"] != "long_skirt":
            build_leg(P, body, look, side)
        else:
            build_leg(P, body, look, side)
        build_foot(P, body, look, side)
    if look["legs"] in ("long_skirt", "skirt"):
        build_long_skirt(P, body, look)
    build_head(P, body, look)
    build_hair(P, body, look)
    build_extras(P, body, look)

    mats = make_materials(paint_face(look, female))
    groups = {"body": [], "helmet_hide": []}
    for part, rule, group, spec in P.list:
        if not part.bm.faces:
            part.bm.free()
            continue
        groups[group].append(to_object(part, rule, body, mats, spec))
    meshes = [join(groups["body"], name)]
    if groups["helmet_hide"]:
        meshes.append(join(groups["helmet_hide"], "HideWithHelmet"))
    bake_shading(meshes)
    arm = make_armature(body.bones())
    for mesh in meshes:
        mesh.parent = arm
        mesh.modifiers.new("Armature", "ARMATURE").object = arm
    path = out_path(name)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_animations=False)
    tris = sum(len(p.vertices) - 2 for m in meshes for p in m.data.polygons)
    print("BUILT %s: %d triangles -> %s" % (name, tris, path))


def main():
    names = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else list(LOOKS)
    for name in names:
        build(name)


main()
