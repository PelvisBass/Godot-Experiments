"""Models the props of the bus stop and writes bus_stop_props.glb.

    blender -b --factory-startup --python make_props.py

Everything is given in Godot's axes: x right, y up, z towards the road. UVs are metres, so the scene sets how many
metres one texture covers. Material names say what the scene should dress a part with.
"""
import math
from pathlib import Path

import bmesh
import bpy

OUT = Path(__file__).resolve().parent.parent / "bus_stop_props.glb"
bpy.ops.wm.read_factory_settings(use_empty=True)
parts = []


def to_blender(p):
    return (p[0], -p[2], p[1])


def material(name):
    return bpy.data.materials.get(name) or bpy.data.materials.new(name)


def finish(mesh, name, mat, at=(0, 0, 0), bevel=0.0, segments=2, smooth=False, grain="x", turn=(0, 0, 0)):
    """Bevels, unwraps in metres and collects the part. grain: the axis along which the texture runs."""
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    if bevel > 0.0:
        modifier = obj.modifiers.new("bevel", "BEVEL")
        modifier.width = bevel
        modifier.segments = segments
        modifier.limit_method = "ANGLE"
        modifier.angle_limit = math.radians(35)
        applied = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
        obj.modifiers.clear()
        obj.data = applied
    mesh = obj.data
    uv = mesh.uv_layers.new(name="UVMap") if not mesh.uv_layers else mesh.uv_layers[0]
    for poly in mesh.polygons:
        n = poly.normal
        flat = max(range(3), key=lambda i: abs(n[i]))
        for loop in poly.loop_indices:
            c = mesh.vertices[mesh.loops[loop].vertex_index].co
            u, v = ((c.y, c.z), (c.x, c.z), (c.x, c.y))[flat]
            if (grain == "y" and flat != 2) or (grain == "z" and flat == 2):
                u, v = v, u
            if mat in ("board", "machine_sign", "plate"):  # pictures, centred on the part
                uv.data[loop].uv = (-u if flat == 1 and n.y > 0.0 else u, v)
            else:
                uv.data[loop].uv = (u + at[0] * 0.37, v + at[2] * 0.37)
        poly.use_smooth = smooth or bevel > 0.0
    mesh.materials.clear()
    mesh.materials.append(material(mat))
    if bevel > 0.0 or smooth:
        mesh.set_sharp_from_angle(angle=math.radians(40 if smooth else 60))
    obj.location = to_blender(at)
    obj.rotation_euler = (math.radians(turn[0]), math.radians(-turn[2]), math.radians(turn[1]))
    parts.append(obj)
    return obj


def box(size, at, mat, bevel=0.006, grain="x", turn=(0, 0, 0)):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = (v.co.x * size[0], v.co.y * size[2], v.co.z * size[1])
    mesh = bpy.data.meshes.new("box")
    bm.to_mesh(mesh)
    return finish(mesh, "box", mat, at, min(bevel, min(size) * 0.45), 2, grain=grain, turn=turn)


def tube(low, high, height, at, mat, sides=20, bevel=0.0, turn=(0, 0, 0)):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=sides, radius1=low, radius2=high, depth=height)
    mesh = bpy.data.meshes.new("tube")
    bm.to_mesh(mesh)
    return finish(mesh, "tube", mat, at, bevel, 2, smooth=True, grain="y", turn=turn)


def sweep(points, radius, mat, sides=10):
    curve = bpy.data.curves.new("sweep", "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = radius
    curve.bevel_resolution = sides // 4
    curve.use_fill_caps = True
    line = curve.splines.new("POLY")
    line.points.add(len(points) - 1)
    for i, p in enumerate(points):
        line.points[i].co = (*to_blender(p), 1.0)
    obj = bpy.data.objects.new("sweep", curve)
    bpy.context.collection.objects.link(obj)
    mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bpy.data.objects.remove(obj)
    return finish(mesh, "sweep", mat, smooth=True)


def profile(outline, width, mat, bevel, at=(0, 0, 0), taper=1.0, segments=4):
    """A side view (z, y) drawn as an outline and pulled across x. taper narrows the top."""
    bm = bmesh.new()
    top = max(p[1] for p in outline)
    low = min(p[1] for p in outline)
    sides = []
    for s in (-0.5, 0.5):
        ring = []
        for z, y in outline:
            half = width * (1.0 - (1.0 - taper) * (y - low) / (top - low))
            ring.append(bm.verts.new((s * half, -z, y)))
        sides.append(ring)
    count = len(outline)
    bm.faces.new(sides[0])
    bm.faces.new(reversed(sides[1]))
    for i in range(count):
        bm.faces.new((sides[0][(i + 1) % count], sides[0][i], sides[1][i], sides[1][(i + 1) % count]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("profile")
    bm.to_mesh(mesh)
    return finish(mesh, "profile", mat, at, bevel, segments)


def join(name):
    global parts
    bpy.ops.object.select_all(action="DESELECT")
    for obj in parts:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    bpy.ops.object.join()
    done = bpy.context.view_layer.objects.active
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    done.name = name
    done.data.name = name
    parts = []


# --- Shelter: 3.6 m wide, open towards the road --------------------------------------------------------------------
W, D = 1.8, 1.5
for x in (-W, W):
    for z, h in ((-D, 2.34), (0.0, 2.52)):
        box((0.09, h, 0.09), (x, h / 2, z), "frame", 0.012, "y")
    box((0.07, 0.09, D), (x, 0.92, -D / 2), "frame")
    box((0.07, 0.09, D), (x, 2.18, -D / 2), "frame")
    box((0.045, 0.74, D - 0.09), (x, 0.51, -D / 2), "planks", 0.004, "z")
    box((0.07, 0.08, D), (x, 0.10, -D / 2), "frame")
for x in (-0.6, 0.6):
    box((0.06, 2.2, 0.06), (x, 1.1, -D), "frame", 0.01, "y")
for y in (0.10, 0.92, 2.18):
    box((2 * W, 0.09, 0.07), (0, y, -D), "frame")
box((2 * W - 0.09, 0.74, 0.045), (0, 0.51, -D), "planks", 0.004)
box((2 * W + 0.1, 0.13, 0.08), (0, 2.47, 0.0), "frame", 0.012)
for x in (-W, -0.6, 0.6, W):
    box((0.07, 0.09, D + 0.75), (x, 2.45, -D / 2), "frame", 0.01, "z", (-6.9, 0, 0))
# Corrugated roof with real waves.
bm = bmesh.new()
RW, RD, STEPS = 4.5, 2.5, 220
rows = []
for j in range(9):
    d = (j / 8 - 0.5) * RD
    rows.append([bm.verts.new(((i / STEPS - 0.5) * RW, -d, 0.014 * math.sin(i / STEPS * RW / 0.076 * math.tau) + d * 0.121)) for i in range(STEPS + 1)])
for a, b in zip(rows, rows[1:]):
    for i in range(STEPS):
        bm.faces.new((a[i + 1], a[i], b[i], b[i + 1]))
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
if sum(f.normal.z for f in bm.faces) < 0:
    bmesh.ops.reverse_faces(bm, faces=bm.faces)
mesh = bpy.data.meshes.new("roof")
bm.to_mesh(mesh)
finish(mesh, "roof", "roof", (0, 2.545, -D / 2), smooth=True)
box((RW - 0.04, 0.025, RD - 0.06), (0, 2.515, -D / 2), "ceiling", 0.004, "x", (-6.9, 0, 0))
box((RW, 0.11, 0.035), (0, 2.69, -D / 2 + RD / 2), "frame", 0.008)
box((1.2, 0.045, 0.09), (0, 2.38, -0.75), "white", 0.012)
tube(0.017, 0.017, 1.1, (0, 2.35, -0.75), "lamp", 12, turn=(0, 0, 90))
# Bench.
for i in range(4):
    box((2.7, 0.035, 0.095), (-0.25, 0.44, -1.22 + i * 0.11), "bench", 0.008)
for i in range(2):
    box((2.7, 0.10, 0.03), (-0.25, 0.68 + i * 0.14, -1.36 - i * 0.02), "bench", 0.008)
for x in (-1.35, -0.25, 0.85):
    box((0.045, 0.42, 0.045), (x, 0.21, -0.92), "iron", 0.006, "y")
    box((0.045, 0.92, 0.045), (x, 0.46, -1.31), "iron", 0.006, "y")
    box((0.045, 0.045, 0.42), (x, 0.40, -1.1), "iron", 0.006, "z")
# Notice board.
box((0.95, 0.62, 0.03), (1.15, 1.55, -1.44), "frame", 0.008)
box((0.87, 0.54, 0.012), (1.15, 1.55, -1.42), "board", 0.0)
join("Shelter")

# --- Drinks machine, front towards +z ------------------------------------------------------------------------------
for x in (-0.49, 0.49):
    box((0.04, 1.80, 0.72), (x, 0.94, 0), "machine", 0.012, "y")
box((1.02, 0.06, 0.72), (0, 1.86, 0), "machine", 0.015)
box((0.96, 1.80, 0.05), (0, 0.94, -0.33), "machine", 0.0)
box((0.96, 0.70, 0.66), (0, 0.42, 0.0), "machine", 0.012)
box((0.96, 0.20, 0.10), (0, 1.73, 0.29), "machine_sign", 0.012)
box((0.94, 0.86, 0.03), (0, 1.20, 0.05), "glow", 0.0)
for y in (0.80, 1.10, 1.38):
    box((0.94, 0.02, 0.26), (0, y, 0.19), "white", 0.004)
    box((0.94, 0.045, 0.02), (0, y - 0.005, 0.325), "white", 0.005)
    for i in range(9):
        x = -0.40 + i * 0.10
        box((0.05, 0.018, 0.012), (x, y - 0.005, 0.338), "button", 0.004)
        kind = "drink_%d" % ((i * 3 + int(y * 10)) % 5)
        if y < 1.0:
            tube(0.033, 0.033, 0.12, (x, y + 0.075, 0.21), kind, 16, 0.006)
            tube(0.026, 0.026, 0.006, (x, y + 0.138, 0.21), "iron", 16)
        else:
            tube(0.031, 0.031, 0.14, (x, y + 0.085, 0.21), kind, 16, 0.004)
            tube(0.031, 0.012, 0.045, (x, y + 0.177, 0.21), kind, 16)
            tube(0.014, 0.014, 0.018, (x, y + 0.206, 0.21), "white", 12)
box((0.62, 0.17, 0.02), (-0.08, 0.22, 0.335), "iron", 0.01)
box((0.54, 0.10, 0.02), (-0.08, 0.22, 0.345), "black", 0.006)
box((0.14, 0.26, 0.02), (0.36, 0.58, 0.337), "iron", 0.008)
box((0.05, 0.007, 0.006), (0.36, 0.65, 0.35), "black", 0.0)
box((0.07, 0.03, 0.006), (0.36, 0.60, 0.35), "button", 0.002)
box((0.10, 0.05, 0.03), (0.36, 0.50, 0.345), "black", 0.004)
box((1.0, 0.07, 0.68), (0, 0.035, 0), "black", 0.0)
join("DrinksMachine")

# --- Bus sign ------------------------------------------------------------------------------------------------------
tube(0.24, 0.20, 0.16, (0, 0.08, 0), "concrete", 32, 0.02)
tube(0.024, 0.024, 2.55, (0, 1.36, 0), "white", 20)
tube(0.262, 0.262, 0.022, (0, 2.42, 0), "white", 48, 0.004, (90, 0, 0))
box((0.42, 0.60, 0.022), (0, 1.62, 0), "white", 0.006)
join("BusSign")

# --- Utility pole --------------------------------------------------------------------------------------------------
tube(0.17, 0.11, 9.2, (0, 4.6, 0), "concrete", 24)
for y in (8.55, 7.75):
    box((0.08, 0.08, 1.9), (0, y, 0), "iron", 0.008, "z")
    for z in (-0.85, -0.35, 0.35, 0.85):
        tube(0.035, 0.05, 0.10, (0, y + 0.09, z), "white", 14, 0.012)
        tube(0.05, 0.03, 0.05, (0, y + 0.165, z), "white", 14, 0.01)
tube(0.24, 0.24, 0.62, (0, 6.8, 0.38), "machine_grey", 28, 0.03)
tube(0.06, 0.06, 0.10, (0.0, 7.15, 0.30), "white", 12, 0.01)
tube(0.06, 0.06, 0.10, (0.0, 7.15, 0.46), "white", 12, 0.01)
box((0.10, 0.06, 0.40), (0, 6.6, 0.18), "iron", 0.006, "z")
for i in range(12):
    s = 1 if i % 2 else -1
    tube(0.009, 0.009, 0.22, (0.15 * s, 1.9 + i * 0.38, 0), "iron", 8, turn=(0, 0, 90))
tube(0.178, 0.170, 1.3, (0, 1.35, 0), "hazard", 24)
join("UtilityPole")

# --- Road mirror ---------------------------------------------------------------------------------------------------
tube(0.038, 0.038, 2.9, (0, 1.45, 0), "orange", 20)
tube(0.36, 0.42, 0.10, (0, 2.62, 0.09), "orange", 48, 0.02, (90, 0, 0))
bm = bmesh.new()
bmesh.ops.create_uvsphere(bm, u_segments=48, v_segments=96, radius=1.0)
bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < math.cos(0.385)], context="VERTS")
for v in bm.verts:
    v.co = (v.co.x, -(v.co.z - 0.925), v.co.y)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
mesh = bpy.data.meshes.new("mirror")
bm.to_mesh(mesh)
if sum(p.normal.y for p in mesh.polygons) > 0:
    mesh.flip_normals()
finish(mesh, "mirror", "mirror", (0, 2.62, 0.12), smooth=True)
box((0.95, 0.02, 0.24), (0, 3.06, 0.14), "orange", 0.008, turn=(8, 0, 0))
join("RoadMirror")

# --- Small car, front towards -z ------------------------------------------------------------------------------------
body = [(-1.62, 0.30), (-1.68, 0.48), (-1.64, 0.74), (-1.50, 0.86), (-0.95, 0.98), (1.52, 1.00), (1.64, 0.88), (1.68, 0.46), (1.60, 0.28)]
profile(body, 1.48, "car", 0.07)
cabin = [(-1.06, 0.95), (-0.52, 1.50), (0.0, 1.60), (1.22, 1.58), (1.56, 0.97)]
profile(cabin, 1.38, "car_glass", 0.05, taper=0.86)
roof = [(-0.55, 1.50), (-0.02, 1.625), (1.22, 1.605), (1.30, 1.50), (-0.02, 1.52)]
profile(roof, 1.25, "car", 0.03)
for x in (-0.665, 0.665):
    for z, tilt in ((-0.78, 44), (0.28, 0), (1.38, -30)):
        box((0.045, 0.80 if tilt > 0 else 0.62, 0.06), (x * 0.985, 1.24, z), "car", 0.012, "y", (-tilt, 0, x * 11))
    for z in (-1.08, 1.08):
        tube(0.29, 0.29, 0.17, (x, 0.29, z), "black", 32, 0.03, (0, 0, 90))
        tube(0.18, 0.18, 0.19, (x * 1.005, 0.29, z), "iron", 24, 0.02, (0, 0, 90))
        tube(0.345, 0.345, 0.10, (x * 0.99, 0.31, z), "black", 32, 0.0, (0, 0, 90))
    tube(0.125, 0.125, 0.10, (x * 0.80, 0.70, -1.62), "headlight", 28, 0.02, (90, 0, 0))
    tube(0.142, 0.142, 0.07, (x * 0.80, 0.70, -1.615), "iron", 28, 0.01, (90, 0, 0))
    box((0.11, 0.26, 0.05), (x * 0.93, 0.76, 1.66), "taillight", 0.02)
    box((0.15, 0.10, 0.07), (x * 1.24, 1.08, -0.62), "car", 0.03)
    box((0.02, 0.025, 0.14), (x * 1.115, 0.86, 0.12), "iron", 0.008)
box((1.30, 0.10, 0.10), (0, 0.40, -1.67), "iron", 0.04)
box((1.30, 0.10, 0.10), (0, 0.40, 1.67), "iron", 0.04)
box((0.50, 0.10, 0.04), (0, 0.66, -1.67), "black", 0.02)
box((0.33, 0.165, 0.015), (0, 0.46, -1.73), "plate", 0.004)
box((0.33, 0.165, 0.015), (0, 0.58, 1.69), "plate", 0.004)
join("Car")

# --- Clear umbrella, held at the origin, pole along y ----------------------------------------------------------------
RIBS, RINGS, R = 8, 10, 0.56
bm = bmesh.new()
rows = []
for j in range(RINGS + 1):
    t = j / RINGS
    ring = []
    for i in range(RIBS * 6):
        a = i / (RIBS * 6) * math.tau
        between = abs(math.sin(a * RIBS / 2)) # 0 on a rib, 1 in the middle of a panel
        r = R * math.sin(t * 1.12) / math.sin(1.12) * (1 - 0.075 * between * t * t)
        y = 0.25 * (math.cos(t * 1.12) - math.cos(1.12)) / (1 - math.cos(1.12)) - 0.012 * between * t
        ring.append(bm.verts.new((r * math.cos(a), r * math.sin(a), y)))
    rows.append(ring)
n = RIBS * 6
for a, b in zip(rows, rows[1:]):
    for i in range(n):
        bm.faces.new((a[i], b[i], b[(i + 1) % n], a[(i + 1) % n]))
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
mesh = bpy.data.meshes.new("canopy")
bm.to_mesh(mesh)
TOP = 0.62
finish(mesh, "canopy", "vinyl", (0, TOP - 0.25, 0), smooth=True)
for i in range(RIBS):
    a = i / RIBS * math.tau
    points = []
    for j in range(RINGS + 1):
        t = j / RINGS
        r = R * math.sin(t * 1.12) / math.sin(1.12)
        y = TOP - 0.25 + 0.25 * (math.cos(t * 1.12) - math.cos(1.12)) / (1 - math.cos(1.12))
        points.append((r * math.cos(a), y - 0.004, r * math.sin(a)))
    sweep(points, 0.0022, "white", 6)
    middle = points[5]
    sweep([(0, TOP - 0.20, 0), middle], 0.0018, "white", 6)
tube(0.0065, 0.0065, 0.74, (0, TOP - 0.32, 0), "white", 12)
tube(0.012, 0.004, 0.05, (0, TOP + 0.02, 0), "white", 12)
tube(0.012, 0.012, 0.05, (0, TOP - 0.21, 0), "white", 12)
hook = [(0, 0.06, 0), (0, -0.09, 0)] + [(0, -0.09 - 0.045 * math.sin(k / 10 * math.pi), 0.045 - 0.045 * math.cos(k / 10 * math.pi)) for k in range(1, 11)]
sweep(hook, 0.011, "handle", 12)
join("Umbrella")

for obj in bpy.data.objects:
    print(obj.name, len(obj.data.polygons), [round(d, 2) for d in obj.dimensions], [m.name for m in obj.data.materials])
bpy.ops.export_scene.gltf(filepath=str(OUT), export_format="GLB", export_tangents=False, export_animations=False, export_yup=True)
