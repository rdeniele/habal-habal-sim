"""Habal-Habal Simulator - the player's motorcycles, flat low-poly with painted light and teal
shadows (same look as the low-poly riders). Five shapes, all original designs:

    scooter    step-through scooter (Lakbay Pitik, Lakbay Munti)
    sport      sharp sporty scooter (Lakbay Liksi, Bughaw Sigla)
    maxi       big maxi-scooter with a windscreen (Bughaw Alon)
    underbone  skinny "underbone" with a low tank (Sikad Kidlat)
    classic    old-school bike: round light, teardrop tank, spoked wheels (Bayani, Kuwago)

Run (no window):
    blender -b -P tools/blender/make_bikes_lowpoly.py              (all five)
    blender -b -P tools/blender/make_bikes_lowpoly.py -- sport     (just one)

Writes assets/vehicles/<name>.glb.

Rules the game depends on (scenes/player/motorcycle.gd):
  - Blender Z is up, the bike faces +Y (Godot -Z). Ground z = 0. Rear axle y = -0.62, front axle
    y = +0.65, both at z = 0.27. Steering axis tilts back 18 degrees.
  - Nodes: Body, RearWheel (origin = axle), SteerPivot/Fork, Fork/FrontBody, Fork/FrontWheel,
    Fork/MirrorL + MirrorR (mirror glass spots), Fork/HeadlightMount.
  - The grips, mirrors, phone holder and dashboard spots are the same on every bike. Scooter-type
    bikes have a flat dashboard (game puts the screen at y 0.377, z 1.0815, tilted 32 degrees);
    the classic has a round speedometer (y 0.4687, z 1.099).
  - Materials: "Paint" (vertex color = how lit it is; the game adds the bike's color),
    "Body" (vertex colors are the real colors), "HeadLight", "TailLight", "Signal" (glow).
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

V = Vector
TAU = math.tau
OUT_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "vehicles"))

RW = V((0.0, -0.62, 0.27))
FW = V((0.0, 0.65, 0.27))
RAKE = math.radians(18.0)
AXIS = V((0.0, -math.sin(RAKE), math.cos(RAKE)))
SUN = V((-0.65, 0.30, 0.70)).normalized()   # light from above and the rider's left, like the riders

# palette (sRGB hex)
TIRE, RIM, ALLOY, METAL, DARK = "#2b2c31", "#35383f", "#b8bdc5", "#8e949c", "#3b3f47"
TRIM, SEAT, CHROME, PLATE, RUBBER = "#30333a", "#262529", "#d6dbe2", "#eeede4", "#232428"
SPRING, BROWN, GLASS, STRIPE = "#d63b3b", "#6b4630", "#2a3a44", "#f4f1e6"
PAINT = "paint"


def steer_pt(t, x=0.0):
    """A point on the steering axis, t meters up from the front axle."""
    return V((x, FW.y + AXIS.y * t, FW.z + AXIS.z * t))


H = steer_pt(0.77)   # handlebar clamp (y 0.412, z 1.0)


def mirror_frame(side):
    return V((side * 0.315, H.y + 0.012, 1.205)), Matrix.Rotation(side * 0.25, 3, "Z")


# ------------------------------------------------------------------------------------------
# Building blocks. Every face remembers its color: a hex, "paint", or a light material name.
# ------------------------------------------------------------------------------------------

class Part:
    def __init__(self, name):
        self.name = name
        self.bm = bmesh.new()
        self.tag = self.bm.faces.layers.int.new("tag")
        self.wheel = False

    def poly(self, pts, color):
        vs = [self.bm.verts.new(V(p)) for p in pts]
        f = self.bm.faces.new(vs)
        f[self.tag] = tag_of(color)
        return f

    def grid(self, rings, color, cap0=True, cap1=True, closed=True):
        """Join rings (lists of points, same count) with quads; color may be fn(center, normal)."""
        rows = [[self.bm.verts.new(V(p)) for p in r] for r in rings]
        n = len(rows[0])
        faces = []
        for a, b in zip(rows, rows[1:]):
            for i in range(n if closed else n - 1):
                j = (i + 1) % n
                faces.append(self.bm.faces.new((a[i], a[j], b[j], b[i])))
        if cap0:
            faces.append(self.bm.faces.new(list(reversed(rows[0]))))
        if cap1:
            faces.append(self.bm.faces.new(rows[-1]))
        for f in faces:
            c = color
            if callable(color):
                f.normal_update()
                c = color(f.calc_center_median(), f.normal)
            f[self.tag] = tag_of(c)
        return faces


TAGS = []


def tag_of(color):
    if color not in TAGS:
        TAGS.append(color)
    return TAGS.index(color)


def rot_m(deg):
    return (Matrix.Rotation(math.radians(deg[2]), 3, "Z") @ Matrix.Rotation(math.radians(deg[1]), 3, "Y")
            @ Matrix.Rotation(math.radians(deg[0]), 3, "X"))


def box(p, c, size, color, rot=(0, 0, 0), chamfer=0.0, taper=(1.0, 1.0)):
    """A box; chamfer cuts the 4 long edges (along Y) for a faceted look. taper scales the top (x, y)."""
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    k = min(chamfer, hx * 0.9, hz * 0.9)
    if k > 0:
        sec = [(-hx + k, -hz), (hx - k, -hz), (hx, -hz + k), (hx, hz - k), (hx - k, hz), (-hx + k, hz), (-hx, hz - k), (-hx, -hz + k)]
    else:
        sec = [(-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz)]
    m = rot_m(rot)
    c = V(c)
    rings = []
    for y in (-hy, hy):
        rings.append([c + m @ V((x * (taper[0] if z > 0 else 1.0), y * (taper[1] if z > 0 else 1.0), z)) for x, z in sec])
    return p.grid(rings, color)


def cyl(p, a, b, r, color, sides=8, r2=None, caps=True, phase=0.5):
    a, b = V(a), V(b)
    d = (b - a).normalized()
    u = d.orthogonal().normalized()
    w = d.cross(u)
    r2 = r if r2 is None else r2
    rings = []
    for at, rr in ((a, r), (b, r2)):
        rings.append([at + (u * math.cos(TAU * (i + phase) / sides) + w * math.sin(TAU * (i + phase) / sides)) * rr
                      for i in range(sides)])
    return p.grid(rings, color, caps, caps)


def sweep(p, path, r, color, sides=6, up=V((0, 0, 1)), shape=None):
    """A tube along a path. shape: list of (x, y) in the tube's cross-section (default: round)."""
    path = [V(q) for q in path]
    sec = shape or [(math.cos(TAU * (i + 0.5) / sides) * r, math.sin(TAU * (i + 0.5) / sides) * r) for i in range(sides)]
    rings = []
    for i, q in enumerate(path):
        d = (path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]).normalized()
        side = d.cross(up)
        if side.length < 1e-4:
            side = d.orthogonal()
        side.normalize()
        top = side.cross(d).normalized()
        rings.append([q + side * x + top * y for x, y in sec])
    return p.grid(rings, color)


def arc(center, radius, a0, a1, steps, x=0.0):
    return [V((x, center.y + radius * math.cos(math.radians(a0 + (a1 - a0) * i / steps)),
               center.z + radius * math.sin(math.radians(a0 + (a1 - a0) * i / steps)))) for i in range(steps + 1)]


def ring_y(y, cx, cz, hw, ht, hb, n=2.5, count=10):
    """A rounded-rectangle ring across the bike (in the XZ plane) at y."""
    out = []
    for i in range(count):
        a = TAU * (i + 0.5) / count
        ca, sa = math.cos(a), math.sin(a)
        x = math.copysign(abs(ca) ** (2 / n), ca) * hw
        z = math.copysign(abs(sa) ** (2 / n), sa) * (ht if sa > 0 else hb)
        out.append(V((cx + x, y, cz + z)))
    return out


def ring_z(z, cy, hw, df, db, n=2.2, count=10):
    """A ring lying flat (XY plane) at height z: hw wide, df to the front, db to the back."""
    out = []
    for i in range(count):
        a = TAU * (i + 0.5) / count
        ca, sa = math.cos(a), math.sin(a)
        x = math.copysign(abs(ca) ** (2 / n), ca) * hw
        y = math.copysign(abs(sa) ** (2 / n), sa) * (df if sa > 0 else db)
        out.append(V((x, cy + y, z)))
    return out


def loft_y(p, sections, color, n=2.5, count=10, cx=0.0):
    """sections: (y, center z, half width, top, bottom)."""
    return p.grid([ring_y(y, cx, cz, hw, ht, hb, n, count) for y, cz, hw, ht, hb in sections], color)


def revolve(p, prof, color, count):
    """Spin a profile [(radius, x)] around the X axis (for wheels)."""
    rings = []
    for r, x in prof:
        rings.append([V((x, r * math.cos(TAU * (i + 0.5) / count), r * math.sin(TAU * (i + 0.5) / count))) for i in range(count)])
    return p.grid(rings, color, False, False)


def lower_trim(top_color, under=TRIM, cut=-0.55):
    """Paint on top and sides, dark plastic underneath."""
    return lambda c, nrm: under if nrm.z < cut else top_color


# ------------------------------------------------------------------------------------------
# Shared pieces
# ------------------------------------------------------------------------------------------

def wheel(name, width, style):
    p = Part(name)
    p.wheel = True
    w = width / 2
    n = 14
    revolve(p, [(0.195, -0.75 * w), (0.235, -w), (0.268, -0.55 * w), (0.268, 0.55 * w), (0.235, w), (0.195, 0.75 * w)], TIRE, n)
    if style == "spoke":
        revolve(p, [(0.2, -0.55 * w), (0.212, -0.7 * w), (0.212, 0.7 * w), (0.2, 0.55 * w)], CHROME, n)
        revolve(p, [(0.02, -0.06), (0.055, -0.05), (0.055, 0.05), (0.02, 0.06)], METAL, 8)
        for k in range(12):
            a = TAU * k / 12
            b = a + (0.5 if k % 2 else -0.5)
            x = 0.04 if k % 2 else -0.04
            cyl(p, (x, 0.05 * math.cos(a), 0.05 * math.sin(a)), (x * 0.2, 0.2 * math.cos(b), 0.2 * math.sin(b)), 0.004, CHROME, 3, caps=False)
    else:
        rim = ALLOY if style == "alloy" else RIM
        revolve(p, [(0.17, -0.6 * w), (0.198, -0.72 * w), (0.198, 0.72 * w), (0.17, 0.6 * w)], rim, n)
        revolve(p, [(0.02, -0.55 * w), (0.055, -0.55 * w), (0.055, 0.55 * w), (0.02, 0.55 * w)], rim, 8)
        spokes = 5 if style == "alloy" else 6
        for k in range(spokes):
            a = TAU * k / spokes + 0.3
            d = V((0, math.cos(a), math.sin(a)))
            e = V((0, math.cos(a + 0.35), math.sin(a + 0.35)))
            box(p, (d * 0.115), (0.03, 0.03, 0.13), rim, rot=(math.degrees(math.atan2(d.z, d.y)) - 90, 0, 0))
            if style == "sport":   # split spokes
                box(p, (e * 0.13), (0.022, 0.022, 0.1), rim, rot=(math.degrees(math.atan2(e.z, e.y)) - 90, 0, 0))
    if name == "FrontWheel" and style != "spoke":
        revolve(p, [(0.06, -0.06), (0.115, -0.06), (0.115, -0.052), (0.06, -0.052)], METAL, 12)   # brake disc
    return p


def rear_drum(p):
    """Left side drum/case cover on the rear wheel hub (part of the body)."""
    cyl(p, (-0.07, RW.y, RW.z), (-0.1, RW.y, RW.z), 0.085, DARK, 8)


def fork_tubes(p, top=0.56, chrome=True, spread=0.072, r=0.022):
    for side in (-1, 1):
        x = side * spread
        cyl(p, steer_pt(-0.04, x), steer_pt(0.22, x), r + 0.005, DARK, 6)
        cyl(p, steer_pt(0.22, x), steer_pt(top, x), r, CHROME if chrome else METAL, 6)
    cyl(p, (-0.1, FW.y, FW.z), (0.1, FW.y, FW.z), 0.012, METAL, 6)


def front_fender(p, a0=20, a1=140, color=PAINT, width=0.13, r=0.305):
    pts = arc(FW, r, a0, a1, 6)
    sweep(p, pts, 0, color, shape=[(-width / 2, -0.004), (width / 2, -0.004), (width / 2 - 0.012, 0.012), (-width / 2 + 0.012, 0.012)],
          up=V((1, 0, 0)))


def caliper(p):
    at = FW + V((-0.06, 0.1 * math.cos(math.radians(118)), 0.1 * math.sin(math.radians(118))))
    box(p, at, (0.035, 0.06, 0.08), SPRING, rot=(-28, 0, 0), chamfer=0.01)


def handlebar(p, cover_mat=None, bare_bar=False):
    """Bars, grips, levers. Grips sit where the game puts the rider's hands (x 0.25..0.355)."""
    for side in (-1, 1):
        if bare_bar:
            sweep(p, [(side * 0.03, 0.455, 1.0), (side * 0.12, 0.44, 1.05), (side * 0.2, H.y - 0.022, 1.023), (side * 0.36, H.y - 0.03, 1.025)],
                  0.012, CHROME, 6)
        else:
            cyl(p, (side * 0.15, H.y - 0.005, 1.02), (side * 0.36, H.y - 0.03, 1.025), 0.011, METAL, 6)
        cyl(p, (side * 0.25, H.y - 0.02, 1.024), (side * 0.355, H.y - 0.03, 1.025), 0.019, RUBBER, 8)
        cyl(p, (side * 0.355, H.y - 0.03, 1.025), (side * 0.375, H.y - 0.031, 1.025), 0.021, CHROME, 8)
        box(p, (side * 0.228, H.y - 0.015, 1.024), (0.04, 0.05, 0.045), TRIM, chamfer=0.008)
        sweep(p, [(side * 0.235, H.y + 0.045, 1.032), (side * 0.3, H.y + 0.062, 1.026), (side * 0.36, H.y + 0.05, 1.02)], 0,
              METAL, shape=[(-0.009, -0.004), (0.009, -0.004), (0.009, 0.004), (-0.009, 0.004)])


def mirrors(p, color=TRIM, stalk=TRIM):
    """Stalks and housings. The game puts the live mirror picture on the back of each housing."""
    for side in (-1, 1):
        sweep(p, [(side * 0.15, H.y, 1.06), (side * 0.215, H.y, 1.105), (side * 0.29, H.y + 0.01, 1.165)], 0.008, stalk, 5)
        center, rot = mirror_frame(side)
        shell = [(-0.022, 0.076, 0.05), (0.005, 0.072, 0.046), (0.025, 0.05, 0.03), (0.034, 0.024, 0.015)]
        p.grid([[center + rot @ q for q in ring_y(ly, 0, 0, hw, hh, hh, n=2.4, count=12)] for ly, hw, hh in shell], color)


def flat_dash(p):
    """The dark panel under the game's lit dashboard screen (scooter-type bikes)."""
    box(p, (0, 0.385, 1.068), (0.17, 0.092, 0.016), TRIM, rot=(32, 0, 0), chamfer=0.006)


def tail(p, y, z, width=0.17, light=True):
    if light:
        box(p, (0, y, z), (width, 0.035, 0.05), "TailLight", chamfer=0.01)
    for side in (-1, 1):
        box(p, (side * (width / 2 + 0.04), y + 0.03, z - 0.045), (0.05, 0.03, 0.026), "Signal", chamfer=0.006)


def plate(p, y, z, tilt=-12):
    box(p, (0, y + 0.004, z), (0.21, 0.008, 0.13), TRIM, rot=(tilt, 0, 0))
    box(p, (0, y - 0.001, z), (0.19, 0.006, 0.11), PLATE, rot=(tilt, 0, 0))
    box(p, (0, y - 0.004, z + 0.03 * math.cos(math.radians(tilt))), (0.17, 0.004, 0.018), "#2e7d4f", rot=(tilt, 0, 0))   # PH green band


def rear_shock(p, x, top_y=-0.52, top_z=0.62):
    a, b = V((x, RW.y, RW.z + 0.06)), V((x, top_y, top_z))
    cyl(p, a, b, 0.012, DARK, 6)
    d = (b - a)
    for i in range(5):   # chunky coil rings
        cyl(p, a + d * (0.22 + i * 0.12), a + d * (0.22 + i * 0.12 + 0.05), 0.026, SPRING, 6)


def scooter_exhaust(p, sporty=False):
    sweep(p, [(0.03, 0.12, 0.2), (0.1, 0.0, 0.2), (0.15, -0.16, 0.26), (0.165, -0.24, 0.29)], 0.018, DARK, 6)
    m0, m1 = V((0.165, -0.24, 0.29)), V((0.18, -0.8, 0.42 if not sporty else 0.47))
    cyl(p, m0, m0.lerp(m1, 0.15), 0.03, DARK, 7, r2=0.055)
    cyl(p, m0.lerp(m1, 0.15), m1, 0.055, DARK if not sporty else METAL, 7, r2=0.05 if not sporty else 0.042)
    shield = m0.lerp(m1, 0.5) + V((0.035, 0, 0.01))
    box(p, shield, (0.025, 0.3, 0.08), METAL if not sporty else DARK, rot=(-math.degrees(math.atan2(m1.z - m0.z, m0.y - m1.y)), 0, 0), chamfer=0.01)
    cyl(p, m1, m1 + (m1 - m0).normalized() * 0.04, 0.024, CHROME, 7)


def cvt_case(p):
    loft_y(p, [(0.06, 0.3, 0.035, 0.05, 0.05), (-0.05, 0.31, 0.05, 0.09, 0.085), (-0.35, 0.3, 0.05, 0.08, 0.07),
               (-0.62, 0.275, 0.045, 0.055, 0.055), (-0.7, 0.27, 0.03, 0.035, 0.035)], METAL, n=3.0, count=10, cx=-0.13)
    box(p, (-0.12, -0.32, 0.44), (0.09, 0.32, 0.08), TRIM, chamfer=0.02)   # air box
    cyl(p, (0.085, -0.3, 0.3), (0.085, RW.y, RW.z), 0.02, DARK, 6)          # right swing arm


def stand_and_pegs(p, pegs_y=-0.33, pegs_z=0.42):
    sweep(p, [(-0.1, 0.02, 0.24), (-0.15, -0.1, 0.21), (-0.19, -0.22, 0.19)], 0.011, DARK, 5)
    for side in (-1, 1):
        box(p, (side * 0.2, pegs_y, pegs_z), (0.07, 0.04, 0.025), RUBBER, chamfer=0.006)


# ------------------------------------------------------------------------------------------
# The five bikes. Each returns (body Part, front Part, wheel style, headlight spot).
# ------------------------------------------------------------------------------------------

def scooter_seat(p, front_y=0.12, back_y=-0.745, top=0.872, sporty=False):
    seat = [(back_y, 0.81, 0.08, 0.025, 0.03), (back_y + 0.06, 0.82, 0.14, 0.04, 0.035), (-0.46, 0.82, 0.155, 0.052, 0.04),
            (-0.3, 0.81, 0.16, 0.035, 0.035), (-0.1, 0.805, 0.17, 0.035, 0.035), (0.02, 0.795, 0.16, 0.035, 0.035),
            (front_y - 0.03, 0.76, 0.12, 0.035, 0.035), (front_y, 0.74, 0.06, 0.015, 0.02)]
    if sporty:   # stepped: passenger part higher
        seat = [(back_y, 0.85, 0.07, 0.025, 0.03), (back_y + 0.05, 0.86, 0.13, 0.04, 0.04), (-0.42, 0.85, 0.15, 0.04, 0.04),
                (-0.34, 0.815, 0.16, 0.03, 0.035), (-0.1, 0.805, 0.17, 0.035, 0.035), (0.02, 0.795, 0.16, 0.035, 0.035),
                (front_y - 0.03, 0.76, 0.12, 0.035, 0.035), (front_y, 0.74, 0.06, 0.015, 0.02)]
    loft_y(p, seat, SEAT, n=3.2, count=10)


APRON = [(0.32, 0.305, 0.17, 0.04, 0.03), (0.52, 0.355, 0.21, 0.085, 0.03), (0.66, 0.41, 0.21, 0.13, 0.035),
         (0.82, 0.41, 0.17, 0.11, 0.035), (0.95, 0.39, 0.10, 0.06, 0.03), (0.975, 0.385, 0.05, 0.03, 0.02)]


def apron(p, rows=APRON, sharp=False):
    def mat(c, nrm):
        return TRIM if nrm.y < -0.55 else PAINT
    p.grid([ring_z(z, cy, hw, df, db, n=1.6 if sharp else 2.2, count=10) for z, cy, hw, df, db in rows], mat)


def front_cover(p, sharp=False, width=0.19):
    """The handlebar cover (scooter-type), with the headlight in its nose."""
    secs = [(-width, 0.05, 0.04, 0.026, 0.026), (-width + 0.03, 0.1, 0.075, 0.05, 0.048), (-0.09, 0.12, 0.085, 0.06, 0.055),
            (0.09, 0.12, 0.085, 0.06, 0.055), (width - 0.03, 0.1, 0.075, 0.05, 0.048), (width, 0.05, 0.04, 0.026, 0.026)]
    rings = []
    for x, df, db, ht, hb in secs:
        ring = []
        cnt = 10
        for i in range(cnt):
            a = TAU * (i + 0.5) / cnt
            ca, sa = math.cos(a), math.sin(a)
            nn = 1.7 if sharp else 2.4
            y = math.copysign(abs(ca) ** (2 / nn), ca) * (df if ca > 0 else db)
            z = math.copysign(abs(sa) ** (2 / nn), sa) * (ht if sa > 0 else hb)
            ring.append(V((x, 0.432 + y, 1.02 + z)))
        rings.append(ring)

    def mat(c, nrm):
        if nrm.z < -0.5 or (nrm.y < -0.55 and c.z > 1.0):
            return TRIM
        return PAINT
    p.grid(rings, mat)


def build_scooter():
    b, f = Part("Body"), Part("FrontBody")
    cowl = [(-0.925, 0.74, 0.1, 0.05, 0.05), (-0.86, 0.71, 0.15, 0.095, 0.09), (-0.7, 0.66, 0.18, 0.145, 0.13),
            (-0.45, 0.62, 0.19, 0.18, 0.16), (-0.2, 0.6, 0.19, 0.2, 0.17), (-0.02, 0.57, 0.17, 0.17, 0.2),
            (0.1, 0.48, 0.14, 0.14, 0.14), (0.15, 0.43, 0.1, 0.09, 0.09)]
    loft_y(b, cowl, lower_trim(PAINT), n=2.6, count=10)
    scooter_seat(b)
    apron(b)
    box(b, (0, 0.2, 0.335), (0.36, 0.3, 0.05), TRIM, chamfer=0.015)                # floorboard
    for k in range(4):
        box(b, (0, 0.1 + k * 0.06, 0.362), (0.29, 0.014, 0.008), RUBBER)
    box(b, (0, -0.08, 0.275), (0.22, 0.5, 0.09), TRIM, chamfer=0.02)
    for side in (-1, 1):   # side stripe decal + chrome emblem
        box(b, (side * 0.192, -0.4, 0.66), (0.006, 0.36, 0.03), STRIPE, rot=(0, 0, 0))
        box(b, (side * 0.19, -0.18, 0.6), (0.006, 0.08, 0.03), CHROME)
    box(b, (0, 0.395 + 0.135, 0.86), (0.07, 0.012, 0.024), CHROME)                   # front badge
    for side in (-1, 1):
        box(b, (side * 0.125, 0.53, 0.8), (0.07, 0.03, 0.026), "Signal", rot=(0, 0, side * -25), chamfer=0.006)
    sweep(b, [(-0.16, -0.4, 0.8), (-0.172, -0.6, 0.812), (-0.13, -0.8, 0.83), (0, -0.866, 0.837),
              (0.13, -0.8, 0.83), (0.172, -0.6, 0.812), (0.16, -0.4, 0.8)], 0.015, TRIM, 5)   # grab rail
    tail(b, -0.93, 0.745)
    plate(b, -1.03, 0.53)
    sweep(b, arc(RW, 0.3, 60, 160, 5), 0, TRIM, shape=[(-0.035, 0), (0.035, 0), (0.03, 0.008), (-0.03, 0.008)], up=V((1, 0, 0)))
    cvt_case(b)
    rear_shock(b, -0.125)
    scooter_exhaust(b)
    stand_and_pegs(b)
    rear_drum(b)

    fork_tubes(f)
    cyl(f, steer_pt(0.55), steer_pt(0.76), 0.022, DARK, 6)
    front_fender(f)
    caliper(f)
    front_cover(f)
    # headlight: chrome bezel + lens in the cover's nose
    cyl(f, (0, 0.53, 1.005), (0, 0.553, 1.005), 0.06, CHROME, 8)
    box(f, (0, 0.555, 1.005), (0.17, 0.02, 0.07), "HeadLight", chamfer=0.025)
    flat_dash(f)
    handlebar(f)
    mirrors(f)
    return b, f, "alloy", (0, 0.57, 1.005)


def build_sport():
    b, f = Part("Body"), Part("FrontBody")
    cowl = [(-0.95, 0.8, 0.07, 0.03, 0.03), (-0.88, 0.76, 0.14, 0.08, 0.07), (-0.7, 0.68, 0.18, 0.15, 0.14),
            (-0.45, 0.63, 0.19, 0.18, 0.17), (-0.2, 0.6, 0.19, 0.2, 0.17), (-0.02, 0.57, 0.17, 0.17, 0.2),
            (0.1, 0.48, 0.14, 0.14, 0.14), (0.15, 0.43, 0.1, 0.09, 0.09)]
    loft_y(b, cowl, lower_trim(PAINT), n=1.8, count=10)
    scooter_seat(b, sporty=True)
    apron(b, [(0.32, 0.305, 0.17, 0.05, 0.03), (0.52, 0.36, 0.22, 0.1, 0.03), (0.66, 0.42, 0.22, 0.15, 0.035),
              (0.82, 0.42, 0.18, 0.13, 0.035), (0.95, 0.39, 0.1, 0.06, 0.03), (0.975, 0.385, 0.05, 0.03, 0.02)], sharp=True)
    # V-shaped LED "eyes" on the apron (front signals)
    for side in (-1, 1):
        box(b, (side * 0.1, 0.565, 0.74), (0.13, 0.02, 0.022), "Signal", rot=(0, 0, side * -28), chamfer=0.005)
        box(b, (side * 0.193, -0.35, 0.64), (0.008, 0.46, 0.05), DARK, rot=(-8, 0, 0))   # dark side panel
        box(b, (side * 0.196, -0.35, 0.66), (0.006, 0.42, 0.012), STRIPE, rot=(-8, 0, 0))
        box(b, (side * 0.17, 0.05, 0.5), (0.03, 0.12, 0.06), TRIM, rot=(0, 0, side * 10))   # side vents
    box(b, (0, 0.2, 0.335), (0.36, 0.3, 0.05), TRIM, chamfer=0.015)
    box(b, (0, -0.08, 0.275), (0.22, 0.5, 0.09), TRIM, chamfer=0.02)
    # split grab handles and an upswept tail
    for side in (-1, 1):
        sweep(b, [(side * 0.17, -0.45, 0.82), (side * 0.175, -0.65, 0.86), (side * 0.12, -0.82, 0.88)], 0.016, DARK, 5)
    box(b, (0, -0.955, 0.79), (0.2, 0.04, 0.04), "TailLight", rot=(-20, 0, 0), chamfer=0.01, taper=(0.6, 1))
    for side in (-1, 1):
        box(b, (side * 0.15, -0.93, 0.72), (0.05, 0.03, 0.026), "Signal", chamfer=0.006)
    sweep(b, [(0, -0.92, 0.72), (0, -1.0, 0.62), (0, -1.03, 0.56)], 0, TRIM, shape=[(-0.05, -0.006), (0.05, -0.006), (0.05, 0.006), (-0.05, 0.006)],
          up=V((1, 0, 0)))
    plate(b, -1.05, 0.52)
    sweep(b, arc(RW, 0.3, 60, 160, 5), 0, TRIM, shape=[(-0.035, 0), (0.035, 0), (0.03, 0.008), (-0.03, 0.008)], up=V((1, 0, 0)))
    cvt_case(b)
    rear_shock(b, -0.125)
    scooter_exhaust(b, sporty=True)
    stand_and_pegs(b)
    rear_drum(b)

    fork_tubes(f, chrome=False)
    cyl(f, steer_pt(0.55), steer_pt(0.76), 0.022, DARK, 6)
    front_fender(f, a0=30, a1=130, width=0.12)
    caliper(f)
    front_cover(f, sharp=True, width=0.2)
    # twin angled headlights + a little visor fin
    for side in (-1, 1):
        box(f, (side * 0.05, 0.553, 1.0), (0.085, 0.02, 0.045), "HeadLight", rot=(0, 0, side * 12), chamfer=0.01)
    box(f, (0, 0.5, 1.09), (0.2, 0.09, 0.012), PAINT, rot=(22, 0, 0), taper=(0.6, 1))
    flat_dash(f)
    handlebar(f)
    mirrors(f)
    return b, f, "sport", (0, 0.57, 1.0)


def build_maxi():
    b, f = Part("Body"), Part("FrontBody")
    cowl = [(-0.97, 0.78, 0.09, 0.05, 0.05), (-0.88, 0.74, 0.17, 0.11, 0.1), (-0.7, 0.66, 0.205, 0.17, 0.16),
            (-0.45, 0.62, 0.215, 0.2, 0.18), (-0.2, 0.6, 0.21, 0.2, 0.18), (-0.02, 0.57, 0.19, 0.17, 0.2),
            (0.1, 0.48, 0.15, 0.14, 0.14), (0.15, 0.43, 0.11, 0.09, 0.09)]
    loft_y(b, cowl, lower_trim(PAINT), n=2.0, count=10)
    # long seat with a rider backrest step
    seat = [(-0.8, 0.86, 0.09, 0.03, 0.03), (-0.74, 0.87, 0.16, 0.045, 0.04), (-0.5, 0.86, 0.175, 0.045, 0.04),
            (-0.36, 0.86, 0.18, 0.05, 0.04), (-0.3, 0.82, 0.18, 0.035, 0.035), (-0.1, 0.805, 0.185, 0.035, 0.035),
            (0.02, 0.795, 0.17, 0.035, 0.035), (0.09, 0.76, 0.12, 0.035, 0.035), (0.12, 0.74, 0.06, 0.015, 0.02)]
    loft_y(b, seat, SEAT, n=3.2, count=10)
    # wide apron and a center tunnel between the feet
    apron(b, [(0.32, 0.305, 0.2, 0.05, 0.03), (0.52, 0.37, 0.24, 0.11, 0.03), (0.66, 0.43, 0.24, 0.16, 0.035),
              (0.82, 0.43, 0.2, 0.14, 0.035), (0.95, 0.4, 0.12, 0.07, 0.03), (0.975, 0.39, 0.06, 0.03, 0.02)], sharp=True)
    loft_y(b, [(0.36, 0.38, 0.05, 0.06, 0.02), (0.1, 0.4, 0.08, 0.09, 0.03), (-0.05, 0.45, 0.09, 0.1, 0.03)], PAINT, n=2.2, count=8)
    for side in (-1, 1):
        box(b, (side * 0.15, 0.2, 0.335), (0.14, 0.32, 0.05), TRIM, chamfer=0.012)       # split floorboards
        box(b, (side * 0.213, -0.4, 0.62), (0.008, 0.5, 0.07), DARK)
        box(b, (side * 0.216, -0.4, 0.64), (0.006, 0.46, 0.014), "#e0b43a")             # gold pinstripe
        box(b, (side * 0.12, 0.58, 0.68), (0.11, 0.02, 0.03), "Signal", rot=(0, 0, side * -20), chamfer=0.006)
    box(b, (0, -0.08, 0.275), (0.24, 0.5, 0.09), TRIM, chamfer=0.02)
    box(b, (0, -0.975, 0.76), (0.26, 0.035, 0.05), "TailLight", chamfer=0.012)
    for side in (-1, 1):
        box(b, (side * 0.16, -0.95, 0.7), (0.05, 0.03, 0.026), "Signal", chamfer=0.006)
        sweep(b, [(side * 0.19, -0.5, 0.8), (side * 0.2, -0.7, 0.83), (side * 0.15, -0.88, 0.85)], 0.016, CHROME, 5)
    plate(b, -1.05, 0.53)
    sweep(b, arc(RW, 0.3, 60, 160, 5), 0, TRIM, shape=[(-0.035, 0), (0.035, 0), (0.03, 0.008), (-0.03, 0.008)], up=V((1, 0, 0)))
    cvt_case(b)
    rear_shock(b, -0.125)
    rear_shock(b, 0.11)
    scooter_exhaust(b, sporty=True)
    stand_and_pegs(b)
    rear_drum(b)

    fork_tubes(f, chrome=False, spread=0.08, r=0.026)
    cyl(f, steer_pt(0.55), steer_pt(0.76), 0.024, DARK, 6)
    front_fender(f, a0=25, a1=135, width=0.14)
    caliper(f)
    front_cover(f, sharp=True, width=0.21)
    for side in (-1, 1):
        box(f, (side * 0.07, 0.552, 1.0), (0.11, 0.02, 0.05), "HeadLight", rot=(0, 0, side * 8), chamfer=0.012)
    # tinted windscreen above the cover (kept low enough to see the mirrors)
    box(f, (0, 0.5, 1.135), (0.3, 0.008, 0.14), GLASS, rot=(-35, 0, 0), taper=(0.75, 1))
    flat_dash(f)
    handlebar(f)
    mirrors(f)
    return b, f, "sport", (0, 0.57, 1.0)


def build_underbone():
    b, f = Part("Body"), Part("FrontBody")
    # backbone: from the steering head down and back under the seat
    sweep(b, [(0, 0.43, 0.86), (0, 0.3, 0.62), (0, 0.12, 0.5), (0, -0.15, 0.55), (0, -0.4, 0.66), (0, -0.75, 0.7)], 0.035, DARK, 6)
    # painted cover over the backbone, from the steering head down and up to the seat
    loft_y(b, [(0.44, 0.82, 0.05, 0.04, 0.06), (0.36, 0.74, 0.12, 0.08, 0.13), (0.22, 0.65, 0.13, 0.07, 0.13),
               (0.06, 0.64, 0.12, 0.07, 0.11), (-0.05, 0.7, 0.1, 0.06, 0.07), (-0.11, 0.74, 0.06, 0.03, 0.04)],
           lower_trim(PAINT), n=1.9, count=10)
    for side in (-1, 1):   # side shrouds by the head, with a stripe decal
        box(b, (side * 0.128, 0.33, 0.7), (0.02, 0.2, 0.2), PAINT, rot=(-35, 0, 0), chamfer=0.02, taper=(1, 0.6))
        box(b, (side * 0.135, 0.15, 0.66), (0.006, 0.24, 0.025), STRIPE, rot=(10, 0, 0))
    # side covers under the seat, with racing number plates
    loft_y(b, [(-0.12, 0.66, 0.12, 0.06, 0.07), (-0.3, 0.66, 0.15, 0.08, 0.1), (-0.55, 0.68, 0.14, 0.07, 0.08),
               (-0.85, 0.74, 0.08, 0.04, 0.04), (-0.93, 0.76, 0.05, 0.02, 0.02)], lower_trim(PAINT), n=2.4, count=10)
    for side in (-1, 1):
        box(b, (side * 0.152, -0.35, 0.66), (0.006, 0.2, 0.08), STRIPE, chamfer=0.01)
    # flat, high seat
    loft_y(b, [(-0.8, 0.79, 0.07, 0.02, 0.02), (-0.75, 0.8, 0.13, 0.04, 0.03), (-0.4, 0.8, 0.15, 0.045, 0.035),
               (-0.1, 0.795, 0.16, 0.045, 0.035), (0.04, 0.78, 0.13, 0.035, 0.03), (0.1, 0.76, 0.06, 0.015, 0.02)], SEAT, n=3.2, count=10)
    # engine (horizontal cylinder under the backbone) + crankcase
    cyl(b, (0, 0.2, 0.36), (0, 0.36, 0.34), 0.06, DARK, 8)
    for i in range(4):
        cyl(b, (0, 0.215 + i * 0.035, 0.36), (0, 0.23 + i * 0.035, 0.358), 0.085, METAL, 8)
    box(b, (0, 0.04, 0.3), (0.2, 0.26, 0.2), METAL, chamfer=0.04)
    cyl(b, (-0.1, 0.02, 0.3), (-0.13, 0.02, 0.3), 0.08, CHROME, 8)
    # chain guard, swing arm, twin shocks
    for side in (-1, 1):
        cyl(b, (side * 0.085, -0.1, 0.3), (side * 0.085, RW.y, RW.z), 0.02, DARK, 6)
        rear_shock(b, side * 0.11, top_y=-0.55, top_z=0.68)
    box(b, (-0.12, -0.33, 0.3), (0.025, 0.5, 0.07), TRIM, rot=(-3, 0, 0), chamfer=0.01)
    # low exhaust on the right
    sweep(b, [(0.03, 0.36, 0.3), (0.1, 0.32, 0.2), (0.15, 0.1, 0.18), (0.17, -0.25, 0.24)], 0.022, CHROME, 6)
    cyl(b, (0.17, -0.25, 0.24), (0.18, -0.75, 0.36), 0.05, DARK, 7, r2=0.042)
    cyl(b, (0.18, -0.75, 0.36), (0.182, -0.79, 0.37), 0.024, CHROME, 7)
    # rear fender, tail, plate, grab bar
    sweep(b, arc(RW, 0.31, 40, 165, 6), 0, PAINT, shape=[(-0.04, 0), (0.04, 0), (0.035, 0.01), (-0.035, 0.01)], up=V((1, 0, 0)))
    tail(b, -0.92, 0.74, width=0.12)
    plate(b, -0.98, 0.56)
    sweep(b, [(0.14, -0.55, 0.78), (0.15, -0.8, 0.8), (0, -0.86, 0.81), (-0.15, -0.8, 0.8), (-0.14, -0.55, 0.78)], 0.012, CHROME, 5)
    for side in (-1, 1):
        cyl(b, (side * 0.07, 0.1, 0.27), (side * 0.2, 0.1, 0.27), 0.016, RUBBER, 6)     # rider pegs
        cyl(b, (side * 0.08, -0.35, 0.33), (side * 0.19, -0.35, 0.34), 0.012, RUBBER, 6)
    sweep(b, [(-0.08, -0.05, 0.25), (-0.15, -0.15, 0.18), (-0.19, -0.27, 0.12)], 0.011, DARK, 5)

    fork_tubes(f, top=0.6)
    front_fender(f, a0=30, a1=140, width=0.11)
    caliper(f)
    front_cover(f, width=0.185)
    cyl(f, (0, 0.53, 1.005), (0, 0.553, 1.005), 0.055, CHROME, 8)
    box(f, (0, 0.555, 1.005), (0.14, 0.02, 0.065), "HeadLight", chamfer=0.022)
    for side in (-1, 1):
        box(f, (side * 0.15, 0.53, 0.99), (0.05, 0.035, 0.03), "Signal", chamfer=0.008)
    flat_dash(f)
    handlebar(f)
    mirrors(f)
    return b, f, "spoke_alloy", (0, 0.57, 1.005)


def build_classic():
    b, f = Part("Body"), Part("FrontBody")
    head = (0, 0.43, 0.83)
    sweep(b, [head, (0, 0.2, 0.76), (0, -0.25, 0.7), (0, -0.72, 0.68)], 0.024, DARK, 6)
    sweep(b, [head, (0, 0.27, 0.5), (0, 0.18, 0.28)], 0.024, DARK, 6)
    sweep(b, [(0, 0.18, 0.28), (0, -0.18, 0.3), (0, -0.25, 0.7)], 0.024, DARK, 6)
    for side in (-1, 1):
        cyl(b, (side * 0.085, -0.17, 0.33), (side * 0.085, RW.y, RW.z), 0.022, DARK, 6)
        a, c = V((side * 0.11, RW.y + 0.02, RW.z + 0.03)), V((side * 0.11, -0.56, 0.68))
        cyl(b, a, c, 0.012, CHROME, 6)
        for i in range(5):
            cyl(b, a.lerp(c, 0.2 + i * 0.13), a.lerp(c, 0.25 + i * 0.13), 0.026, CHROME, 6)
    # teardrop tank with a chrome cap, a white stripe and knee pads
    tank = [(0.43, 0.83, 0.04, 0.03, 0.03), (0.37, 0.855, 0.12, 0.085, 0.07), (0.27, 0.862, 0.155, 0.105, 0.085),
            (0.13, 0.848, 0.14, 0.092, 0.075), (0.02, 0.82, 0.1, 0.06, 0.05), (-0.04, 0.805, 0.06, 0.035, 0.03)]
    loft_y(b, tank, PAINT, n=2.2, count=12)
    cyl(b, (0, 0.26, 0.955), (0, 0.26, 0.98), 0.034, CHROME, 8)
    for side in (-1, 1):
        box(b, (side * 0.158, 0.25, 0.875), (0.006, 0.2, 0.03), STRIPE, rot=(0, side * -25, 0))
        box(b, (side * 0.13, 0.1, 0.83), (0.02, 0.1, 0.06), RUBBER, chamfer=0.008)
    # long flat brown seat
    loft_y(b, [(0.0, 0.795, 0.05, 0.02, 0.02), (-0.06, 0.805, 0.11, 0.032, 0.03), (-0.25, 0.795, 0.13, 0.038, 0.035),
               (-0.5, 0.8, 0.13, 0.038, 0.035), (-0.72, 0.81, 0.115, 0.034, 0.03), (-0.79, 0.81, 0.07, 0.02, 0.02)], BROWN, n=3.0, count=10)
    for side in (-1, 1):   # side covers
        loft_y(b, [(-0.06, 0.66, 0.02, 0.07, 0.07), (-0.14, 0.65, 0.028, 0.1, 0.1), (-0.32, 0.67, 0.028, 0.085, 0.085),
                   (-0.44, 0.7, 0.014, 0.04, 0.04)], PAINT, n=2.6, count=8, cx=side * 0.1)
        box(b, (side * 0.132, -0.22, 0.66), (0.006, 0.12, 0.022), CHROME)
    # engine: crankcase, finned cylinder, chrome side covers
    cyl(b, (-0.11, 0.04, 0.34), (0.11, 0.04, 0.34), 0.11, METAL, 10)
    base, top = V((0, 0.13, 0.42)), V((0, 0.235, 0.57))
    cyl(b, base, top, 0.05, DARK, 8)
    for i in range(5):
        at = base.lerp(top, (i + 0.5) / 5)
        cyl(b, at - (top - base).normalized() * 0.006, at + (top - base).normalized() * 0.006, 0.08 - 0.004 * i, METAL, 8)
    cyl(b, top, top + (top - base).normalized() * 0.045, 0.045, CHROME, 8)
    for side in (-1, 1):
        cyl(b, (side * 0.1, 0.04, 0.34), (side * 0.135, 0.04, 0.34), 0.08, CHROME, 10)
    box(b, (0, 0.07, 0.49), (0.08, 0.06, 0.05), METAL, chamfer=0.012)
    # chrome exhaust with a long muffler (right)
    sweep(b, [(0.05, 0.22, 0.55), (0.12, 0.3, 0.46), (0.13, 0.24, 0.27), (0.14, -0.05, 0.23), (0.15, -0.28, 0.26)], 0.022, CHROME, 6)
    cyl(b, (0.15, -0.28, 0.26), (0.155, -0.4, 0.272), 0.025, CHROME, 8, r2=0.045)
    cyl(b, (0.155, -0.4, 0.272), (0.167, -0.88, 0.318), 0.045, CHROME, 8, r2=0.04)
    cyl(b, (0.167, -0.88, 0.318), (0.168, -0.9, 0.32), 0.02, TRIM, 8)
    for dz in (0.055, -0.055):   # chain guard
        cyl(b, (-0.1, -0.12, 0.31 + dz), (-0.1, RW.y, RW.z + dz * 0.8), 0.016, DARK, 6)
    sweep(b, arc(RW, 0.315, 35, 170, 7), 0, PAINT, shape=[(-0.04, 0), (0.04, 0), (0.035, 0.01), (-0.035, 0.01)], up=V((1, 0, 0)))
    box(b, (0, -0.89, 0.62), (0.08, 0.035, 0.055), "TailLight", chamfer=0.012)
    plate(b, -0.935, 0.5, tilt=0)
    for side in (-1, 1):
        cyl(b, (side * 0.04, -0.85, 0.65), (side * 0.13, -0.87, 0.66), 0.008, DARK, 5)
        cyl(b, (side * 0.13, -0.855, 0.66), (side * 0.13, -0.9, 0.66), 0.026, "Signal", 8)
    sweep(b, [(0.13, -0.58, 0.77), (0.14, -0.8, 0.82), (0.0, -0.87, 0.83), (-0.14, -0.8, 0.82), (-0.13, -0.58, 0.77)], 0.011, CHROME, 5)
    for side in (-1, 1):
        cyl(b, (side * 0.08, 0.1, 0.27), (side * 0.2, 0.1, 0.27), 0.017, RUBBER, 6)
        cyl(b, (side * 0.05, -0.1, 0.27), (side * 0.11, -0.22, 0.12), 0.012, DARK, 5)

    for side in (-1, 1):
        x = side * 0.085
        cyl(f, steer_pt(-0.03, x), steer_pt(0.2, x), 0.028, METAL, 7)
        cyl(f, steer_pt(0.2, x), steer_pt(0.66, x), 0.019, CHROME, 7)
        cyl(f, steer_pt(0.3, x), steer_pt(0.47, x), 0.027, RUBBER, 7)
    for t in (0.5, 0.66):
        cyl(f, steer_pt(t, -0.11), steer_pt(t, 0.11), 0.022, DARK, 6)
    cyl(f, (-0.1, FW.y, FW.z), (0.1, FW.y, FW.z), 0.012, METAL, 6)
    front_fender(f, a0=40, a1=150, width=0.12, r=0.31)
    # round headlight bucket (painted) with a chrome ring
    cyl(f, (0, 0.455, 0.945), (0, 0.545, 0.945), 0.06, PAINT, 10, r2=0.095)
    cyl(f, (0, 0.545, 0.945), (0, 0.562, 0.945), 0.101, CHROME, 10, r2=0.099)
    cyl(f, (0, 0.56, 0.945), (0, 0.58, 0.945), 0.088, "HeadLight", 10, r2=0.06)
    # round speedometer: the game puts its lit face on top (y 0.4687, z 1.099)
    cyl(f, (0, 0.452, 1.055), (0, 0.466, 1.092), 0.046, CHROME, 10)
    for side in (-1, 1):
        cyl(f, (side * 0.09, 0.47, 0.93), (side * 0.15, 0.5, 0.93), 0.007, CHROME, 5)
        cyl(f, (side * 0.15, 0.475, 0.93), (side * 0.15, 0.525, 0.93), 0.027, "Signal", 8)
    handlebar(f, bare_bar=True)
    mirrors(f, color=CHROME, stalk=CHROME)
    return b, f, "spoke", (0, 0.595, 0.945)


BIKES = {"scooter": build_scooter, "sport": build_sport, "maxi": build_maxi, "underbone": build_underbone,
         "classic": build_classic}


# ------------------------------------------------------------------------------------------
# Light baking and export
# ------------------------------------------------------------------------------------------

def hex_rgb(h):
    return [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]


def to_object(part, world=Matrix.Identity(4), sun=SUN):
    """Make the Blender object: flat faces, materials, and baked light/teal-shadow colors."""
    me = bpy.data.meshes.new(part.name)
    bm = part.bm
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.0002)
    bm.normal_update()
    tags = [f[part.tag] for f in bm.faces]
    # average face normals with their neighbors a little, so shadows make big shapes
    normals = {f.index: f.normal.copy() for f in bm.faces}
    bm.faces.ensure_lookup_table()
    for _ in range(2):
        new = {}
        for f in bm.faces:
            acc = f.normal * 2.0
            for e in f.edges:
                for g in e.link_faces:
                    if g is not f:
                        acc += normals[g.index]
            new[f.index] = acc.normalized()
        normals = new
    facing = [normals[f.index].dot(sun) for f in bm.faces]
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(part.name, me)
    bpy.context.collection.objects.link(obj)
    obj.matrix_basis = world

    used = []
    for poly, tag in zip(me.polygons, tags):
        kind = TAGS[tag]
        mat_name = "Paint" if kind == PAINT else ("Body" if kind.startswith("#") else kind)
        if mat_name not in used:
            used.append(mat_name)
            me.materials.append(material(mat_name))
        poly.material_index = used.index(mat_name)
        poly.use_smooth = False
    attr = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
    for poly, tag, lit in zip(me.polygons, tags, facing):
        kind = TAGS[tag]
        if kind == PAINT:
            # how lit the paint is; the game's paint shader turns it into light / normal / teal shadow
            c = [1.0] * 3 if lit > 0.62 else ([0.0] * 3 if lit < 0.12 else [0.6] * 3)
        elif kind.startswith("#"):
            c = hex_rgb(kind)
            if lit > 0.62:
                k = min(.07, max(c) * .12)
                c = [c[0] * 1.2 + k, c[1] * 1.22 + k, c[2] * 1.04]
            elif lit < 0.12:
                c = shadow(c)
        else:
            c = [1.0] * 3
        for li in poly.loop_indices:
            attr.data[li].color_srgb = (*[min(1.0, v) for v in c], 1.0)
    tris = sum(len(q.vertices) - 2 for q in me.polygons)
    return obj, tris


def shadow(c):
    """The teal shadow color (softer than on the riders, so the bike's own color still shows).
    The game's paint shader uses the same numbers (Motorcycle.PAINT_SHADER)."""
    return [c[0] * .5 + .03, c[1] * .5 + .12, c[2] * .5 + .14]


MATS = {}


def material(name):
    if name in MATS:
        return MATS[name]
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Roughness"].default_value = 0.85
    col = nodes.new("ShaderNodeVertexColor")
    col.layer_name = "Col"
    if name in ("Body", "Paint"):
        mat.node_tree.links.new(col.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        bsdf.inputs["Base Color"].default_value = {"HeadLight": (1, .95, .8, 1), "TailLight": (.9, .05, .05, 1),
                                                    "Signal": (1, .5, .05, 1)}.get(name, (1, 1, 1, 1))
    MATS[name] = mat
    return mat


def empty(name, world, parent=None, parent_world=None):
    e = bpy.data.objects.new(name, None)
    e.empty_display_size = 0.05
    bpy.context.collection.objects.link(e)
    if parent is not None:
        e.parent = parent
        e.matrix_parent_inverse = Matrix.Identity(4)
        e.matrix_basis = parent_world.inverted() @ world
    else:
        e.matrix_basis = world
    return e


def child(obj, parent, parent_world, world):
    obj.parent = parent
    obj.matrix_parent_inverse = Matrix.Identity(4)
    obj.matrix_basis = parent_world.inverted() @ world


def build(name):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MATS.clear()
    TAGS.clear()
    body, front, wheel_style, light_at = BIKES[name]()
    total = 0
    _, t = to_object(body)
    total += t
    rear_style = "alloy" if wheel_style == "spoke_alloy" else wheel_style
    front_style = "spoke" if wheel_style == "spoke_alloy" else wheel_style
    if name == "underbone":
        front_style = rear_style = "sport"
    rear, t = to_object(wheel("RearWheel", 0.1 if name != "classic" else 0.095, rear_style), Matrix.Translation(RW), V((-1, 0, 0)))
    total += t
    pivot_world = Matrix.Translation(FW) @ Matrix.Rotation(RAKE, 4, "X")
    pivot = empty("SteerPivot", pivot_world)
    fork = empty("Fork", pivot_world, pivot, pivot_world)
    fb, t = to_object(front)
    total += t
    child(fb, fork, pivot_world, Matrix.Identity(4))
    fw, t = to_object(wheel("FrontWheel", 0.09 if name != "maxi" else 0.1, front_style), Matrix.Identity(4), V((-1, 0, 0)))
    total += t
    child(fw, fork, pivot_world, Matrix.Translation(FW))
    for side, mname in ((-1, "MirrorL"), (1, "MirrorR")):
        center, rot = mirror_frame(side)
        glass = center + rot @ V((0, -0.025, 0))
        empty(mname, Matrix.Translation(glass) @ rot.to_4x4(), fork, pivot_world)
    empty("HeadlightMount", Matrix.Translation(V(light_at)), fork, pivot_world)
    path = os.path.join(OUT_DIR, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB")
    print("BUILT %s: %d triangles -> %s" % (name, total, path))


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in (args or list(BIKES)):
        build(name)


if __name__ == "__main__":
    main()
