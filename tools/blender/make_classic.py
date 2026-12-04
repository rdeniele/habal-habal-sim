"""Habal-Habal Simulator - the classic motorcycle (original design, built by code): round
headlight, teardrop tank, long flat seat, spoked wheels, finned engine, chrome exhaust.

    blender -b -P tools/blender/make_classic.py        -> assets/vehicles/classic.glb

Same part names, axle positions, grips and mirrors as the scooter (make_scooter.py), so the
game's steering, spinning wheels, hands and live mirrors work unchanged.
"""
import bpy
import math
import os
import sys
from mathutils import Vector, Matrix

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shapes import Part, loft, sweep, catmull, circle, rrect, rbox, tube, ring_y, revolve, make_materials, TAU   # noqa: E402
import make_scooter as S   # noqa: E402

RW, FW, RAKE, H_Y = S.RW, S.FW, S.RAKE, 0.418


def wheel(name, width, front):
    p = Part(name)
    w = width / 2
    prof = [(0.222, -0.7 * w), (0.235, -w), (0.255, -0.92 * w), (0.268, -0.6 * w), (0.272, 0.0),
            (0.268, 0.6 * w), (0.255, 0.92 * w), (0.235, w), (0.222, 0.7 * w)]
    revolve(p, prof, "Rubber", 56, bump=lambda i, k: -0.004 if k == 4 and i % 2 == 0 else 0.0)
    revolve(p, [(0.2, -0.55 * w), (0.224, -0.75 * w), (0.224, 0.75 * w), (0.2, 0.55 * w)], "Chrome", 48)
    revolve(p, [(0.012, -0.05), (0.052, -0.045), (0.058, -0.02), (0.058, 0.02), (0.052, 0.045), (0.012, 0.05)], "Metal", 24)
    for k in range(24):   # laced spokes: they leave the hub at an angle and cross
        a = TAU * k / 24
        b = a + (0.55 if k % 2 else -0.55)
        side = 0.035 if k % 4 < 2 else -0.035
        tube(p, (side, 0.05 * math.cos(a), 0.05 * math.sin(a)), (side * 0.2, 0.203 * math.cos(b), 0.203 * math.sin(b)),
             0.0032, "Chrome", sides=5, caps=False)
    return p.build()


def body():
    p = Part("Body")
    # frame: steering head to under the seat, down tube and swingarm
    head = Vector((0, 0.43, 0.83))
    for pts in ([head, (0, 0.2, 0.76), (0, -0.25, 0.7), (0, -0.72, 0.68)], [head, (0, 0.27, 0.5), (0, 0.18, 0.28)],
                [(0, 0.18, 0.28), (0, -0.18, 0.3), (0, -0.25, 0.7)]):
        sweep(p, catmull([tuple(v) for v in pts], 5), circle(0.024, 10), "DarkMetal")
    for side in (-1, 1):
        tube(p, (side * 0.085, -0.17, 0.33), (side * 0.085, RW.y, RW.z), 0.022, "DarkMetal", sides=10)   # swingarm
        # twin rear shocks with coil springs
        a, b = Vector((side * 0.11, RW.y + 0.02, RW.z + 0.03)), Vector((side * 0.11, -0.56, 0.68))
        tube(p, a, b, 0.012, "Chrome", sides=8)
        coil = []
        for i in range(121):
            t = i / 120
            at = a.lerp(b, 0.18 + 0.66 * t)
            coil.append(at + Vector((0.026 * math.cos(t * TAU * 9), 0.026 * math.sin(t * TAU * 9), 0)))
        sweep(p, coil, circle(0.006, 6), "Chrome")
    # teardrop fuel tank with a knee dent and a chrome cap
    tank = [(0.42, 0.83, 0.04, 0.03), (0.37, 0.855, 0.12, 0.085), (0.27, 0.862, 0.155, 0.105), (0.15, 0.848, 0.14, 0.092),
            (0.04, 0.825, 0.105, 0.064), (-0.04, 0.805, 0.06, 0.035)]
    loft(p, [ring_y(y, 0, z, hw, hh, hh * 0.8, n=2.3, count=36) for y, z, hw, hh in catmull(tank, 4)], "Paint")
    tube(p, (0, 0.26, 0.955), (0, 0.26, 0.985), 0.034, "Chrome", sides=18)
    for side in (-1, 1):   # chrome tank trim and rubber knee pads
        sweep(p, catmull([(side * 0.135, 0.36, 0.875), (side * 0.162, 0.26, 0.87), (side * 0.13, 0.1, 0.85)], 5), circle(0.006, 6), "Chrome")
        rbox(p, (side * 0.132, 0.12, 0.825), (0.02, 0.11, 0.06), "Rubber", bevel=0.01)
    # long flat seat for two, with piping
    seat = [(0.0, 0.795, 0.05, 0.02), (-0.06, 0.805, 0.11, 0.032), (-0.25, 0.795, 0.13, 0.038), (-0.5, 0.8, 0.13, 0.038),
            (-0.72, 0.81, 0.115, 0.034), (-0.79, 0.81, 0.07, 0.02)]
    loft(p, [ring_y(y, 0, z, hw, hh, hh, n=3.0, count=28) for y, z, hw, hh in catmull(seat, 3)], "Seat")
    for side in (-1, 1):
        sweep(p, catmull([(side * 0.108, -0.06, 0.81), (side * 0.133, -0.3, 0.8), (side * 0.132, -0.55, 0.805), (side * 0.11, -0.72, 0.818)], 5),
              circle(0.005, 6), "Chrome")
    # side covers
    for side in (-1, 1):
        cover = [(-0.06, 0.66, 0.02, 0.07), (-0.14, 0.65, 0.028, 0.1), (-0.32, 0.67, 0.028, 0.085), (-0.44, 0.7, 0.014, 0.04)]
        loft(p, [ring_y(y, side * 0.1, z, hw, hh, hh, n=2.8, count=22) for y, z, hw, hh in catmull(cover, 3)], "Paint")
        rbox(p, (side * 0.132, -0.22, 0.66), (0.006, 0.12, 0.022), "Chrome", bevel=0.002, segs=1)
    # engine: crankcase, finned cylinder and head, side covers, carburettor
    revolve_at = [(0.02, -0.11), (0.1, -0.1), (0.112, -0.07), (0.112, 0.07), (0.1, 0.1), (0.02, 0.11)]
    case = Part("case")
    revolve(case, revolve_at, "Metal", 28)
    for v in case.bm.verts:
        v.co += Vector((0, 0.04, 0.34))
    p.merge(case.bm, "Metal")
    base, top = Vector((0, 0.13, 0.42)), Vector((0, 0.235, 0.57))
    tube(p, base, top, 0.052, "DarkMetal", sides=16)
    for i in range(8):
        at = base.lerp(top, (i + 0.5) / 8)
        d = (top - base).normalized()
        sweep(p, [at - d * 0.004, at + d * 0.004], rrect(0.078 - 0.0025 * i, 0.088 - 0.002 * i, n=24, e=3.5), "Metal", up=Vector((1, 0, 0)))
    tube(p, top, top + (top - base).normalized() * 0.045, 0.045, "Chrome", sides=14)
    for side in (-1, 1):
        tube(p, (side * 0.1, 0.04, 0.34), (side * 0.135, 0.04, 0.34), 0.082, "Chrome", sides=24)
    rbox(p, (0.0, 0.07, 0.49), (0.08, 0.06, 0.05), "Metal", bevel=0.012)
    # chrome exhaust on the right, ending in a long muffler
    pipe = [(0.05, 0.22, 0.55), (0.12, 0.3, 0.46), (0.13, 0.24, 0.27), (0.14, -0.05, 0.23), (0.15, -0.28, 0.26)]
    sweep(p, catmull(pipe, 6), circle(0.022, 12), "Chrome")
    sweep(p, [Vector((0.15, -0.28, 0.26)), Vector((0.155, -0.4, 0.272)), Vector((0.165, -0.86, 0.315)), Vector((0.167, -0.9, 0.318))],
          circle(0.045, 16), "Chrome", scales=[0.55, 1.0, 1.1, 0.7])
    tube(p, (0.167, -0.9, 0.318), (0.168, -0.915, 0.319), 0.02, "Trim", sides=10)
    # chain guard on the left
    for dz in (0.055, -0.055):
        tube(p, (-0.1, -0.12, 0.31 + dz), (-0.1, RW.y, RW.z + dz * 0.8), 0.016, "DarkMetal", sides=8)
    # rear fender, tail light, signals, plate, grab rail
    arc = [(0, RW.y + 0.315 * math.cos(math.radians(a)), RW.z + 0.315 * math.sin(math.radians(a))) for a in range(35, 172, 6)]
    sweep(p, arc, rrect(0.008, 0.075, n=16, e=4.0), "Paint")
    rbox(p, (0, -0.89, 0.62), (0.08, 0.03, 0.055), "TailLight", bevel=0.012)
    rbox(p, (0, -0.935, 0.5), (0.17, 0.008, 0.11), "Plate", bevel=0.003, segs=1)
    tube(p, (0, -0.89, 0.6), (0, -0.93, 0.54), 0.01, "DarkMetal", sides=8)
    for side in (-1, 1):
        tube(p, (side * 0.04, -0.85, 0.65), (side * 0.13, -0.87, 0.66), 0.008, "DarkMetal", sides=8)
        tube(p, (side * 0.13, -0.855, 0.66), (side * 0.13, -0.9, 0.66), 0.027, "Signal", sides=14)
    sweep(p, catmull([(0.13, -0.58, 0.77), (0.14, -0.8, 0.82), (0.0, -0.87, 0.83), (-0.14, -0.8, 0.82), (-0.13, -0.58, 0.77)], 6),
          circle(0.011, 8), "Chrome")
    # foot pegs and centre stand
    for side in (-1, 1):
        tube(p, (side * 0.08, 0.1, 0.27), (side * 0.2, 0.1, 0.27), 0.017, "Rubber", sides=10)
        tube(p, (side * 0.08, -0.2, 0.3), (side * 0.17, -0.45, 0.33), 0.012, "DarkMetal", sides=8)
        tube(p, (side * 0.05, -0.1, 0.27), (side * 0.11, -0.22, 0.12), 0.012, "DarkMetal", sides=8)
    return p.build()


def front_body():
    p = Part("FrontBody")
    for side in (-1, 1):
        x = side * 0.085
        tube(p, S.steer_pt(-0.03, x), S.steer_pt(0.2, x), 0.028, "Metal", sides=14)
        tube(p, S.steer_pt(0.2, x), S.steer_pt(0.66, x), 0.019, "Chrome", sides=14)
        tube(p, S.steer_pt(0.3, x), S.steer_pt(0.47, x), 0.027, "Rubber", sides=12)   # fork gaiter
    for t in (0.5, 0.66):   # the two clamps
        sweep(p, [S.steer_pt(t, -0.1), S.steer_pt(t, 0.1)], rrect(0.028, 0.018, n=14), "DarkMetal")
    tube(p, (-0.1, FW.y, FW.z), (0.1, FW.y, FW.z), 0.012, "Metal", sides=8)
    arc = [(0, FW.y + 0.31 * math.cos(math.radians(a)), FW.z + 0.31 * math.sin(math.radians(a))) for a in range(40, 150, 6)]
    sweep(p, arc, rrect(0.007, 0.065, n=16, e=4.0), "Paint")
    # round headlight in a painted bucket with a chrome ring
    at_z = 0.945
    shell = [(0.455, 0.02), (0.47, 0.062), (0.5, 0.086), (0.545, 0.095)]
    loft(p, [ring_y(y, 0, at_z, r, r, r, n=2.0, count=32) for y, r in shell], "Paint", cap1=False)
    loft(p, [ring_y(y, 0, at_z, r, r, r, n=2.0, count=32) for y, r in ((0.545, 0.101), (0.562, 0.099), (0.565, 0.087))], "Chrome", cap0=False, cap1=False)
    loft(p, [ring_y(y, 0, at_z, r, r, r, n=2.0, count=32) for y, r in ((0.558, 0.088), (0.576, 0.07), (0.585, 0.04))], "HeadLight")
    tube(p, (0, 0.452, 1.055), (0, 0.466, 1.092), 0.042, "Chrome", sides=18)   # speedometer
    tube(p, (0, 0.466, 1.092), (0, 0.468, 1.097), 0.036, "Glass", sides=18)
    for side in (-1, 1):
        tube(p, (side * 0.09, 0.47, 0.93), (side * 0.15, 0.5, 0.93), 0.007, "Chrome", sides=8)
        tube(p, (side * 0.15, 0.475, 0.93), (side * 0.15, 0.525, 0.93), 0.027, "Signal", sides=14)
        # handlebar rising from the top clamp to the same grip spots as the scooter
        bar = [(side * 0.03, 0.455, 1.0), (side * 0.1, 0.445, 1.05), (side * 0.19, H_Y - 0.02, 1.02), (side * 0.36, H_Y - 0.03, 1.025)]
        sweep(p, catmull(bar, 6), circle(0.012, 10), "Chrome")
        g0, g1 = Vector((side * 0.25, H_Y - 0.027, 1.023)), Vector((side * 0.355, H_Y - 0.03, 1.025))
        sweep(p, [g0 + (g1 - g0) * (i / 6) for i in range(7)], circle(0.019, 12), "Rubber", scales=[1.2, 1.0, 1.04, 1.0, 1.04, 1.0, 1.0])
        lever = [(side * 0.235, H_Y + 0.03, 1.03), (side * 0.29, H_Y + 0.05, 1.026), (side * 0.355, H_Y + 0.04, 1.02)]
        sweep(p, catmull(lever, 3), rrect(0.005, 0.009, n=8), "Chrome")
        stalk = [(side * 0.15, H_Y, 1.045), (side * 0.21, H_Y, 1.10), (side * 0.29, H_Y + 0.01, 1.165)]
        sweep(p, catmull(stalk, 3), circle(0.007, 8), "Chrome")
        center, rot = S.mirror_frame(side)
        housing = [(-0.022, 0.074, 0.048), (-0.012, 0.077, 0.051), (0.01, 0.07, 0.044), (0.026, 0.048, 0.03), (0.033, 0.026, 0.017)]
        loft(p, [[center + rot @ v for v in ring_y(ly, 0, 0, hw, hh, hh, n=2.2, count=20)] for ly, hw, hh in housing], "Chrome")
    return p.build()


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    make_materials()
    S.WORLD.clear()
    body()
    rear = wheel("RearWheel", 0.095, False)
    rear.matrix_basis = Matrix.Translation(RW)
    pivot_world = Matrix.Translation(FW) @ Matrix.Rotation(RAKE, 4, "X")
    pivot = S.empty("SteerPivot", pivot_world)
    S.WORLD["SteerPivot"] = pivot_world
    fork = S.empty("Fork", pivot_world, pivot)
    S.set_parent(front_body(), fork, Matrix.Identity(4))
    S.set_parent(wheel("FrontWheel", 0.075, True), fork, Matrix.Translation(FW))
    for side, name in ((-1, "MirrorL"), (1, "MirrorR")):
        center, rot = S.mirror_frame(side)
        glass = center + rot @ Vector((0, -0.025, 0))
        S.empty(name, Matrix.Translation(glass) @ rot.to_4x4(), fork)
    S.empty("HeadlightMount", Matrix.Translation(Vector((0, 0.595, 0.945))), fork)
    tris = sum(sum(len(q.vertices) - 2 for q in o.data.polygons) for o in bpy.data.objects if o.type == "MESH")
    path = os.path.join(S.OUT_DIR, "classic.glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB")
    print("BUILT classic: %d triangles -> %s" % (tris, path))


main()
