# Winged horse model and texture layers.
#
#   blender -b -P build.py -- <pegasus.glb> <moddir> [<previewdir>]
#
# <pegasus.glb>: `assimp export pegasus_pegasus.b3d pegasus.glb` (MIT, Scottii).
# Only its skeleton and its ground animations (stand, walk, run) are kept: the
# body is rebuilt from bevelled boxes, the wings and flight animations added.
# Writes <moddir>/models/winged_horse.glb and <moddir>/textures/*.png. With
# <previewdir>: composited coats there, and RENDER="name,frame,coat,azimuth,
# elevation,flag;..." renders views of them (flag: 1 player box, c head, w
# wing, t tail).
import bpy, bmesh, sys, os, math, struct, zlib
import numpy as np
from mathutils import Vector, Matrix, Quaternion

ARGS = sys.argv[sys.argv.index("--") + 1:]
SRC_GLB, OUT = ARGS[:2]
PREVIEW = ARGS[2] if len(ARGS) > 2 else None
if PREVIEW:
    os.makedirs(PREVIEW, exist_ok=True)
PX = 16                      # texels per model unit
W, H = 128, 256
FPS = 24
X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))
O = Vector((0, 0, 0))

# ---------------------------------------------------------------- skeleton
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC_GLB)
for o in list(bpy.data.objects):
    if o.type == "MESH":
        bpy.data.objects.remove(o)
arm = bpy.data.objects["cube"]
arm.name = "Armature"
scene = bpy.context.scene
scene.render.fps = FPS

# Pose of the stand animation: base of the flight poses.
scene.frame_set(0, subframe=0.4)
STAND = {pb.name: (pb.location.copy(), pb.rotation_quaternion.copy()) for pb in arm.pose.bones}

# Longer stride: leg swing of the pegasus gaits (b3d frames, 60/s) amplified.
STRIDE = {(70, 89): 1.3, (101, 119): 1.4}    # walk +-20 -> 26 deg, run +-25 -> 35 deg
LEGS = ["Arm.R", "Arm.L", "Leg.R", "Leg.L"]
keys = []
for (a, b), k in STRIDE.items():
    for f in range(a, b + 1):
        fr = f * 24 / 60
        scene.frame_set(int(fr), subframe=fr - int(fr))
        for name in LEGS:
            rel = STAND[name][1].inverted() @ arm.pose.bones[name].rotation_quaternion
            axis, angle = rel.to_axis_angle()
            keys.append((fr, name, STAND[name][1] @ Quaternion(axis, angle * k)))

# Discreet breathing: rise of body and legs in the stand cycle (0.1) scaled
# down; tail, neck and head swing kept.
BREATH = 0.4
locs = []
for f in range(0, 61):
    fr = f * 24 / 60
    scene.frame_set(int(fr), subframe=fr - int(fr))
    for name in ["Torso"] + LEGS:
        loc = STAND[name][0] + (arm.pose.bones[name].location - STAND[name][0]) * BREATH
        locs.append((fr, name, loc))
for fr, name, q in keys:
    pb = arm.pose.bones[name]
    pb.rotation_quaternion = q
    pb.keyframe_insert("rotation_quaternion", frame=fr)
for fr, name, loc in locs:
    pb = arm.pose.bones[name]
    pb.location = loc
    pb.keyframe_insert("location", frame=fr)

WING_ROOT = Vector((0.44, 0.42, 1.64))
SEG = [0.5, 0.7, 0.5]        # humerus, forearm, hand
OVERLAP = 0.125              # a segment runs this far under the previous one


def wing_bones(side):
    """Chain Wing1-3.<side>, spread along x at rest, Z axis up."""
    sx = 1 if side == "R" else -1
    eb = arm.data.edit_bones
    parent = eb["Torso"]
    head = Vector((sx * WING_ROOT.x, WING_ROOT.y, WING_ROOT.z))
    for i, length in enumerate(SEG, 1):
        b = eb.new("Wing%d.%s" % (i, side))
        b.head, b.tail = head, head + Vector((sx * length, 0, 0))
        b.align_roll(Z)
        b.parent, b.use_connect = parent, i > 1
        parent, head = b, b.tail.copy()


bpy.context.view_layer.objects.active = arm
bpy.ops.object.mode_set(mode="EDIT")
wing_bones("R")
wing_bones("L")
bpy.ops.object.mode_set(mode="OBJECT")

body = bpy.data.objects.new("WingedHorse", bpy.data.meshes.new("WingedHorse"))
scene.collection.objects.link(body)
body.parent = arm
body.modifiers.new("Armature", "ARMATURE").object = arm
for b in arm.data.bones:
    body.vertex_groups.new(name=b.name)
GIDX = {g.name: g.index for g in body.vertex_groups}

# ---------------------------------------------------------------- geometry
bm = bmesh.new()
dl = bm.verts.layers.deform.verify()
boxl = bm.verts.layers.int.new("box")
BOXES = []   # per box: group, part, frame, along, fid, mirror key


def add_box(group, part, ext, origin=O, ex=X, ey=Y, ez=Z, bevel=0.0, along=None, fid=0, key=None):
    """Box [x0,x1]x[y0,y1]x[z0,z1] in the frame (origin, ex, ey, ez), edges bevelled.

    along: local axis (0-2) of the texture parameter t; key: shared-UV key (wings).
    """
    x0, x1, y0, y1, z0, z1 = ext
    bid = len(BOXES)
    vs = []
    for (x, y, z) in [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                      (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]:
        v = bm.verts.new(origin + ex * x + ey * y + ez * z)
        v[dl][GIDX[group]] = 1.0
        v[boxl] = bid
        vs.append(v)
    faces = [bm.faces.new([vs[i] for i in q]) for q in
             [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]]
    bmesh.ops.recalc_face_normals(bm, faces=faces)
    if bevel > 0:
        edges = list({e for f in faces for e in f.edges})
        bmesh.ops.bevel(bm, geom=edges + vs, offset=min(bevel, 0.45 * min(x1 - x0, y1 - y0, z1 - z0)),
                        offset_type="OFFSET", segments=1, profile=0.5, affect="EDGES", clamp_overlap=True)
    BOXES.append(dict(group=group, part=part, origin=origin.copy(), axes=(ex.copy(), ey.copy(), ez.copy()),
                      ext=ext, along=along, fid=fid, key=key))


# Torso: barrel, chest, croup and withers.
add_box("Torso", "coat", (-0.36, 0.36, -0.70, 0.72, 0.84, 1.66), bevel=0.075)
add_box("Torso", "coat", (-0.31, 0.31, 0.50, 0.93, 0.95, 1.62), bevel=0.065)
add_box("Torso", "coat", (-0.34, 0.34, -0.93, -0.45, 0.92, 1.72), bevel=0.075)
add_box("Torso", "coat", (-0.20, 0.20, 0.28, 0.75, 1.50, 1.75), bevel=0.04)

# Legs: forearm or gaskin, cannon, hoof; pivots of the pegasus bones.
for side, sx in (("R", 1), ("L", -1)):
    x = 0.22 * sx
    add_box("Arm." + side, "coat", (x - 0.12, x + 0.12, 0.57, 0.85, 0.45, 1.02), bevel=0.03)
    add_box("Arm." + side, "coat", (x - 0.075, x + 0.075, 0.63, 0.80, 0.10, 0.52), bevel=0.015)
    add_box("Arm." + side, "coat", (x - 0.10, x + 0.10, 0.61, 0.84, 0.0, 0.15), bevel=0.015)
    add_box("Leg." + side, "coat", (x - 0.13, x + 0.13, -0.90, -0.54, 0.55, 1.08), bevel=0.035)
    add_box("Leg." + side, "coat", (x - 0.09, x + 0.09, -0.88, -0.66, 0.38, 0.60), bevel=0.02)
    add_box("Leg." + side, "coat", (x - 0.075, x + 0.075, -0.83, -0.66, 0.10, 0.45), bevel=0.015)
    add_box("Leg." + side, "coat", (x - 0.10, x + 0.10, -0.86, -0.63, 0.0, 0.15), bevel=0.015)

# Neck, in the neck bone frame: y up the neck, z out of its crest.
NP, NA, NN = Vector((0, 0.559, 1.492)), Vector((0, 0.766, 0.643)), Vector((0, -0.643, 0.766))
add_box("Neck", "coat", (-0.19, 0.19, -0.30, 0.45, -0.44, 0.10), NP, X, NA, NN, bevel=0.06)
add_box("Neck", "coat", (-0.15, 0.15, 0.35, 0.88, -0.32, 0.08), NP, X, NA, NN, bevel=0.045)

# Head, in the head bone frame: y forward along the face, z up.
HP, HF, HU = Vector((0, 1.149, 1.987)), Vector((0, 0.906, -0.423)), Vector((0, 0.423, 0.906))
add_box("Head", "coat", (-0.18, 0.18, -0.10, 0.40, -0.28, 0.14), HP, X, HF, HU, bevel=0.04)
add_box("Head", "coat", (-0.17, 0.17, -0.06, 0.24, -0.40, -0.08), HP, X, HF, HU, bevel=0.045)
add_box("Head", "coat", (-0.135, 0.135, 0.30, 0.78, -0.34, 0.06), HP, X, HF, HU, bevel=0.035)
for sx in (1, -1):

    # Ears lean out and slightly forward.
    ear = HP + HF * 0.0 + HU * 0.10 + X * (0.11 * sx)
    ex = (X * sx * math.cos(0.15) + HU * math.sin(0.15)).normalized()
    ez = (HU - ex * HU.dot(ex)).normalized()
    ey = ez.cross(ex) * sx
    add_box("Head", "ear", (-0.045, 0.045, -0.035, 0.035, 0.0, 0.25), ear, ex, ey, ez, bevel=0.0125)

# Mane: a thin cap from the crest over to the left side, then a curtain down
# that side; both step in where the neck narrows (y 0.4).
for (y0, y1), dx, dz in (((-0.15, 0.40), 0.0, 0.0), ((0.38, 0.90), 0.04, -0.02)):
    add_box("Neck", "mane", (-0.235 + dx, 0.05 - dx / 4, y0, y1, 0.02 + dz, 0.14 + dz), NP, X, NA, NN,
            bevel=0.015, along=0, fid=10)
    add_box("Neck", "mane", (-0.265 + dx, -0.205 + dx, y0, min(y1, 0.88), -0.18 - dz, 0.12 + dz), NP, X, NA, NN,
            along=2, fid=9)

# Longer locks over the curtain: a stepped lower edge, no gap.
for i, (drop, a0) in enumerate([(0.24, -0.12), (0.32, 0.06), (0.36, 0.24), (0.32, 0.42), (0.26, 0.58),
                                (0.20, 0.72)]):
    x0, x1, top = (-0.295, -0.23, 0.10) if a0 < 0.4 else (-0.255, -0.185, 0.08)
    add_box("Neck", "mane", (x0 + 0.015 * (i % 2), x1, a0, a0 + 0.2, -drop, top), NP, X, NA, NN, along=2, fid=i)

# Forelock: on the forehead between the ears, over the face.
add_box("Head", "mane", (-0.07, 0.07, -0.02, 0.16, 0.10, 0.24), HP, X, HF, HU, bevel=0.015, along=1)
add_box("Head", "mane", (-0.09, 0.09, 0.10, 0.36, 0.10, 0.17), HP, X, HF, HU, bevel=0.015, along=1)

# Tail, in its bone frame: y down the tail, z toward the croup.
TP, TD = Vector((0, -0.88, 1.62)), Vector((0, -0.707, -0.707))
add_box("Tail", "mane", (-0.12, 0.12, -0.05, 0.42, -0.10, 0.10), TP, X, TD, TD.cross(X), bevel=0.02, along=1)
TP2, TD2 = TP + TD * 0.34, Vector((0, -0.259, -0.966))
add_box("Tail", "mane", (-0.17, 0.17, 0.0, 0.56, -0.13, 0.13), TP2, X, TD2, TD2.cross(X), bevel=0.02, along=1,
        fid=1)

# Uneven hair at the end: strands a bit inside the tail, off its faces.
for i, extra in enumerate([0.26, 0.36, 0.18, 0.32, 0.22]):
    x0 = -0.165 + i * 0.066
    add_box("Tail", "mane", (x0, x0 + 0.066, 0.50, 0.56 + extra, -0.12, 0.12), TP2, X, TD2, TD2.cross(X),
            along=1, fid=2 + i)

# Wings, in the wing frame: x along the span, y back (feather direction), z up.
# Each segment sits a bit lower than the previous one and runs under it, so
# that bent joints show no gap; folded, the hand ends up outermost. Root and
# layers keep every face 0.0125 off the others and off the flank, folded or
# spread: coplanar faces flicker (z-fighting).
LAYER = {1: 0.0, 2: -0.05, 3: -0.09}
ROOT_INSET = 0.10           # the humerus starts inside the body
COVERT = {1: 0.375, 2: 0.375, 3: 0.3125}
FEATHERS = {1: [0.75, 0.8125, 0.875], 2: [0.875, 0.875, 0.8125, 0.75, 0.6875]}
PRIMARIES = [(0.0, 1.0), (0.0, 0.875), (0.1, 0.75), (0.2, 0.5625), (0.3, 0.375)]  # (start, beyond hand)
WRIST_COVER = 0.15           # last secondaries run past the wrist, over the late primaries


def wing(side):
    sx = 1 if side == "R" else -1
    o = Vector((sx * WING_ROOT.x, WING_ROOT.y, WING_ROOT.z))
    ex, ey, ez = Vector((sx, 0, 0)), Vector((0, -1, 0)), Z
    s, n = 0.0, 0
    for k, length in enumerate(SEG, 1):
        g, h = "Wing%d.%s" % (k, side), LAYER[k]
        a = s - (OVERLAP if k > 1 else ROOT_INSET)

        def box(part, ext, along=None, fid=0):
            nonlocal n
            add_box(g, part, ext, o, ex, ey, ez, along=along, fid=fid, key=("wing", n))
            n += 1
        box("wing_bar", (a, s + length, -0.0625, 0.0625, h - 0.0625, h + 0.0625))
        box("wing_covert", (a, s + length, 0.0625, COVERT[k], h, h + 0.0625), along=1)
        if k < 3:
            m = len(FEATHERS[k])
            step = (s + length - a) / m
            for i, fl in enumerate(FEATHERS[k]):
                b1 = a + step * (i + 1) + (WRIST_COVER if k == 2 and i == m - 1 else 0)
                box("wing_feather", (a + step * i, b1, 0.0625, fl, h - 0.0625, h), 1, k * 10 + i)
        else:
            for i, (start, extra) in enumerate(PRIMARIES):
                c0 = 0.0625 + 0.1875 * i
                box("wing_primary", (a + start, s + length + extra, c0, c0 + 0.1875, h - 0.0625, h), 0, 30 + i)
        s += length


wing("R")
wing("L")

# ---------------------------------------------------------------- UV packing
# One rectangle per face, its polygon projected at PX texels per unit.
# Mirrored wing boxes share their texels: the R wing is the one drawn.
uvl = bm.loops.layers.uv.new("UVMap")
faces_by_box = {}
for f in bm.faces:
    faces_by_box.setdefault(f.verts[0][boxl], []).append(f)


def local(bid, p):
    b = BOXES[bid]
    d = p - b["origin"]
    return Vector((d.dot(b["axes"][0]), d.dot(b["axes"][1]), d.dot(b["axes"][2])))


def face_key(bid, f):
    c = sum((local(bid, v.co) for v in f.verts), Vector()) / len(f.verts)
    return (BOXES[bid]["key"], tuple(round(x, 3) for x in c))


rects = []
for bid, fs in faces_by_box.items():
    for f in fs:
        n = f.normal
        e = max(((l.vert.co, l.link_loop_next.vert.co) for l in f.loops), key=lambda ab: (ab[1] - ab[0]).length)
        u = (e[1] - e[0]).normalized()
        v = n.cross(u)
        if BOXES[bid]["group"].endswith(".L") and BOXES[bid]["key"]:
            u = -u   # mirrored wing: same texel layout as the right one
        uv = [Vector((l.vert.co.dot(u) * PX, l.vert.co.dot(v) * PX)) for l in f.loops]
        lo = Vector((min(p.x for p in uv), min(p.y for p in uv)))
        uv = [p - lo for p in uv]
        w = max(1, math.ceil(max(p.x for p in uv) - 1e-3))
        h = max(1, math.ceil(max(p.y for p in uv) - 1e-3))
        key = face_key(bid, f) if BOXES[bid]["key"] else None
        rects.append((f, uv, w, h, key))

placed = {}
x = y = shelf = 0
for f, uv, w, h, key in sorted(rects, key=lambda r: (-r[3], -r[2])):
    k = key if key is not None else id(f)
    if k in placed:
        continue
    if x + w > W:
        x, y, shelf = 0, y + shelf + 1, 0
    placed[k] = (x, y)
    x, shelf = x + w + 1, max(shelf, h)
USED_ROWS = y + shelf
assert USED_ROWS <= H, "atlas full: %d rows" % USED_ROWS

for f, uv, w, h, key in rects:
    px, py = placed[key if key is not None else id(f)]
    for l, p in zip(f.loops, uv):
        l[uvl].uv = ((px + p.x) / W, 1 - (py + p.y) / H)

# ---------------------------------------------------------------- position map
PARTS = ["", "coat", "ear", "mane", "wing_bar", "wing_covert", "wing_feather", "wing_primary"]
GROUPS = ["", "Torso", "Neck", "Head", "Tail", "Leg", "Arm", "Wing"]
PART = np.zeros((H, W), np.int32)
GRP = np.zeros((H, W), np.int32)
POS = np.zeros((H, W, 3))
LOC = np.zeros((H, W, 3))
NRM = np.zeros((H, W, 3))
T = np.zeros((H, W))
FID = np.zeros((H, W), np.int32)
EDGE = np.zeros((H, W), bool)
RIM = np.zeros((H, W))
THIN = np.zeros((H, W), bool)
ZREL = np.zeros((H, W))
STRAND = np.zeros((H, W), np.int64)


TRAIL_SET = []


def raster(f, bid):
    """Texels of face f: exact inside its polygon, nearest corner elsewhere in its rectangle."""
    b = BOXES[bid]
    uv = [Vector((l[uvl].uv.x * W, (1 - l[uvl].uv.y) * H)) for l in f.loops]
    co = [l.vert.co.copy() for l in f.loops]
    lc = [local(bid, p) for p in co]
    umin, umax = min(p.x for p in uv), max(p.x for p in uv)
    vmin, vmax = min(p.y for p in uv), max(p.y for p in uv)
    zs = [v.co.z for ff in faces_by_box[bid] for v in ff.verts]
    zlo, zhi = min(zs), max(zs) + 1e-6
    thin = min(umax - umin, vmax - vmin) <= 2.0
    gname = b["group"].split(".")[0]
    pid, gid = PARTS.index(b["part"]), GROUPS.index("Wing" if gname.startswith("Wing") else gname)
    for tri in [(0, i, i + 1) for i in range(1, len(uv) - 1)]:
        a, bb, c = (uv[i] for i in tri)
        den = (bb.y - c.y) * (a.x - c.x) + (c.x - bb.x) * (a.y - c.y)
        if abs(den) < 1e-9:
            continue
        for py in range(int(math.floor(vmin)), max(int(math.ceil(vmax)), int(math.floor(vmin)) + 1)):
            for px in range(int(math.floor(umin)), max(int(math.ceil(umax)), int(math.floor(umin)) + 1)):
                qx, qy = px + 0.5, py + 0.5
                l1 = ((bb.y - c.y) * (qx - c.x) + (c.x - bb.x) * (qy - c.y)) / den
                l2 = ((c.y - a.y) * (qx - c.x) + (a.x - c.x) * (qy - c.y)) / den
                l3 = 1 - l1 - l2
                if not (0 <= px < W and 0 <= py < H) or (min(l1, l2, l3) < -0.02 and PART[py, px]):
                    continue
                if min(l1, l2, l3) < -0.02:
                    l1, l2, l3 = (max(x, 0.0) for x in (l1, l2, l3))
                    l1, l2, l3 = (x / (l1 + l2 + l3) for x in (l1, l2, l3))
                p = co[tri[0]] * l1 + co[tri[1]] * l2 + co[tri[2]] * l3
                q = lc[tri[0]] * l1 + lc[tri[1]] * l2 + lc[tri[2]] * l3
                PART[py, px], GRP[py, px] = pid, gid
                POS[py, px], LOC[py, px], NRM[py, px] = p, q, f.normal
                FID[py, px] = b["fid"]
                if b["along"] is not None:
                    lo_, hi_ = b["ext"][2 * b["along"]:2 * b["along"] + 2]
                    T[py, px] = (q[b["along"]] - lo_) / (hi_ - lo_)
                    k1, k2 = [i for i in range(3) if i != b["along"]]
                    STRAND[py, px] = math.floor(q[k1] * PX) * 31 + math.floor(q[k2] * PX) * 7 + b["fid"] * 131
                EDGE[py, px] = qx - umin < 1 or umax - qx < 1 or qy - vmin < 1 or vmax - qy < 1
                RIM[py, px] = min(qx - umin, umax - qx, qy - vmin, vmax - qy)
                THIN[py, px] = thin
                ZREL[py, px] = (p.z - zlo) / (zhi - zlo)
                if b["part"] in ("wing_feather", "wing_primary"):
                    k = 1 if b["part"] == "wing_primary" else 0    # axis across the feather
                    hi_k = b["ext"][2 * k + 1]
                    TRAIL_SET.append((py, px, hi_k - q[k] < 1.0 / PX))


for bid, fs in faces_by_box.items():
    if BOXES[bid]["key"] and BOXES[bid]["group"].endswith(".L"):
        continue   # left wing: texels drawn by the right one
    for f in fs:
        raster(f, bid)

bm.to_mesh(body.data)
for poly in body.data.polygons:
    poly.use_smooth = False
body.data.update()

# ---------------------------------------------------------------- textures
used = PART > 0
part = {n: PART == PARTS.index(n) for n in PARTS[1:]}
grp = {n: GRP == GROUPS.index(n) for n in GROUPS[1:]}
wing_any = grp["Wing"]
z = POS[..., 2]
legs = grp["Leg"] | grp["Arm"]


def hash01(*arrays):
    h = np.zeros(arrays[0].shape, np.int64)
    for k, a in enumerate(arrays):
        h = (h * 1000003 + np.floor(a).astype(np.int64) * (19349663 + 83492791 * k)) % 2147483647
    return ((h * 1103515245 + 12345) % 2147483648) / 2147483648.0


def vnoise(p, scale, seed=0):
    """Smooth 3D value noise in 0..1."""
    q = p / scale + seed * 17.0
    i, f = np.floor(q), q - np.floor(q)
    f = f * f * (3 - 2 * f)
    out = 0
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                w = (f[..., 0] if dx else 1 - f[..., 0]) * (f[..., 1] if dy else 1 - f[..., 1]) * \
                    (f[..., 2] if dz else 1 - f[..., 2])
                out = out + w * hash01(i[..., 0] + dx, i[..., 1] + dy, i[..., 2] + dz)
    return out


def quant(l, step=0.035):
    return np.round(l / step) * step


fur = hash01(POS[..., 0] * PX + 50, POS[..., 1] * PX + 50, POS[..., 2] * PX + 50)
patch = vnoise(POS, 0.22, 1)

# Coat: light face centres, darker rims, bevels and underside, soft patches.
coat_l = 0.99 + 0.07 * (patch - 0.5)
coat_l -= 0.05 * (RIM < 1) + 0.03 * THIN
coat_l -= np.where(legs, 0.05 * (ZREL < 0.35), 0.08 * np.clip(0.45 - ZREL, 0, 1) / 0.45)
coat_l -= 0.07 * (NRM[..., 2] < -0.6)
coat_l = quant(np.clip(coat_l, 0.7, 1.0))

# Wings: each feather darker at its root, lighter to the tip; coverts in rows.
feather = part["wing_feather"] | part["wing_primary"]
wing_l = np.where(part["wing_covert"], 0.98 - 0.06 * ((np.floor(LOC[..., 1] * PX) % 3) == 2), 0.96)
wing_l = np.where(feather, 0.86 + 0.14 * np.clip(T, 0, 1) - 0.03 * (FID % 2), wing_l)
TRAIL = np.zeros((H, W), bool)
for py, px, on in TRAIL_SET:
    TRAIL[py, px] = on
wing_l = quant(np.where(TRAIL, 0.80, wing_l))

# Mane and tail: strands, darker at the root, lighter at the tip.
strand = ((STRAND * 2654435761) % 1000) / 1000
mane_l = 0.84 + 0.16 * np.floor(strand * 4) / 3 - 0.08 * (T < 0.15) + 0.05 * (T > 0.85)
mane_l = quant(np.clip(mane_l, 0.7, 1.0))


def rgba(l, a):
    out = np.zeros((H, W, 4))
    out[..., :3] = np.clip(l, 0, 1)[..., None]
    out[..., 3] = a
    return out


coat = rgba(coat_l, used * 1.0)
for _ in range(4):
    empty = coat[..., 3] == 0
    acc, cnt = np.zeros((H, W, 3)), np.zeros((H, W))
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        sh, ok = np.roll(coat[..., :3], (dy, dx), (0, 1)), np.roll(coat[..., 3], (dy, dx), (0, 1)) > 0
        acc += sh * ok[..., None]
        cnt += ok
    fill = empty & (cnt > 0)
    coat[fill, :3] = acc[fill] / cnt[fill][:, None]
    coat[fill, 3] = 1.0
coat[coat[..., 3] == 0] = [0.97, 0.97, 0.97, 1.0]
wings = rgba(wing_l, wing_any * 1.0)
mane = rgba(mane_l, part["mane"] * 1.0)

# Details, in head frame coordinates where they sit on the face.
hrel = POS - np.array(HP)
hf, hu, hx = hrel @ np.array(HF), hrel @ np.array(HU), POS[..., 0]
head = grp["Head"] & part["coat"]
side = head & (np.abs(NRM[..., 0]) > 0.7)
front = head & (NRM @ np.array(HF) > 0.7)
details = np.zeros((H, W, 4))
hoof = legs & (z < 0.15)
details[hoof] = [0.22, 0.20, 0.19, 1.0]
details[hoof & (z > 0.11)] = [0.34, 0.31, 0.29, 1.0]
details[hoof & (z < 0.03)] = [0.14, 0.12, 0.11, 1.0]
details[head & (hf > 0.62)] = [0.10, 0.07, 0.07, 0.22]          # darker soft nose
eye = side & (hf > 0.12) & (hf < 0.21) & (hu > -0.06) & (hu < 0.03)
details[eye] = [0.07, 0.05, 0.04, 1.0]
details[eye & (hf > 0.16) & (hu > -0.005)] = [0.80, 0.78, 0.75, 1.0]   # catchlight
nostril = front & (np.abs(hx) > 0.045) & (np.abs(hx) < 0.11) & (hu > -0.22) & (hu < -0.11)
details[nostril] = [0.08, 0.06, 0.06, 1.0]
mouth = head & (hf > 0.55) & (np.abs(hu + 0.30) < 0.025) & ~front
details[mouth] = [0.10, 0.08, 0.08, 0.8]
ear_in = part["ear"] & (NRM @ np.array(HF) > 0.5)
details[ear_in] = [0.0, 0.0, 0.0, 0.45]

# Markings, from 3D rest positions so that they run across UV seams.
body_coat = used & part["coat"] & ~hoof & ~eye & ~nostril
socks = np.zeros((H, W, 4))
sock = legs & (z < 0.40 + 0.06 * fur) & ~hoof
blaze = head & (np.abs(hx) < 0.065) & ((NRM @ np.array(HU) > 0.3) | front) & (hf > 0.02) & ~nostril
blaze |= head & (np.abs(hx) < 0.09) & (hf > 0.05) & (hf < 0.2) & (NRM @ np.array(HU) > 0.3)   # star
socks[sock | blaze] = [0.98, 0.97, 0.95, 1.0]


def spot_layer(color, radius, density, seed, mask):
    rng = np.random.default_rng(seed)
    cell = 0.2
    hit = np.zeros((H, W), bool)
    for i in range(-4, 5):
        for j in range(-12, 11):
            for k in range(0, 13):
                p = (np.array([i, j, k]) + rng.random(3)) * cell
                r = radius * (0.7 + 0.6 * rng.random())
                if rng.random() < density(p):
                    hit |= np.linalg.norm(POS - p, axis=-1) < r
    out = np.zeros((H, W, 4))
    out[hit & mask] = color
    return out


spots = spot_layer([0.98, 0.97, 0.95, 1.0], 0.06, lambda p: np.clip((-p[1] - 0.15) * 1.6, 0.04, 0.9), 11,
                   body_coat & ~grp["Head"])
dapples = spot_layer([0.0, 0.0, 0.0, 0.28], 0.09, lambda p: 0.55 if p[2] > 0.7 and p[1] < 1.3 else 0.0, 13,
                     body_coat & ~grp["Head"])


def write_png(path, a):
    a8 = (np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8)
    raw = b"".join(b"\x00" + a8[y].tobytes() for y in range(a8.shape[0]))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    with open(path, "wb") as fh:
        fh.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", a8.shape[1], a8.shape[0], 8, 6, 0, 0, 0))
                 + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


for d in ["models", "textures"]:
    os.makedirs(os.path.join(OUT, d), exist_ok=True)
LAYERS = {"coat": coat, "wings": wings, "mane": mane, "details": details,
          "socks": socks, "spots": spots, "dapples": dapples}
for name, a in LAYERS.items():
    write_png(os.path.join(OUT, "textures", "winged_horse_%s.png" % name), a)


def egg_icon():
    """16x16 spawn egg, as Mineclonia's: cream shell, brown spots, dark rim."""
    yy, xx = np.mgrid[0:16, 0:16] + 0.5
    d = ((xx - 8) / 5.2) ** 2 + ((yy - 8.6) / (6.6 - 0.12 * (yy - 8.6))) ** 2
    img = np.zeros((16, 16, 4))
    shell = d < 1
    shade = np.clip(1.05 - 0.25 * d - 0.03 * (xx - 6), 0.7, 1.0)
    img[shell] = np.stack([0.95 * shade, 0.90 * shade, 0.80 * shade, np.ones_like(shade)], -1)[shell]
    for x, y in ((6, 6), (10, 9), (7, 11), (5, 9), (10, 5)):
        img[y, x] = [0.48, 0.30, 0.16, 1.0]
    img[shell & (d > 0.72)] *= [0.75, 0.75, 0.75, 1.0]
    img[4:6, 9:11] = [1.0, 1.0, 0.98, 1.0]   # highlight
    return img


write_png(os.path.join(OUT, "textures", "winged_horse_egg.png"), egg_icon())

# Composited coats, as the mod builds them: coat, wings lighter, mane, marking, details.
COATS = {
    "blanc": ("#ffffff", "#ffffff"), "gris": ("#9a9a9a", "#4a4a4a"),
    "isabelle": ("#d9bc80", "#2e2620"), "palomino": ("#dca852", "#f7efdc"),
    "alezan": ("#a8582e", "#84401e"), "bai": ("#7d4b27", "#2a221c"),
    "bai_brun": ("#4f3322", "#241c16"), "noir": ("#33302e", "#2a2725"),
    "argent": ("#d4dce8", "#f4f8ff"), "or": ("#ffc928", "#fff0a0"), "bleu_nuit": ("#3a55a0", "#dfe6ff"),
}
WING_LIGHTEN = 0.3


def hexc(h):
    return np.array([int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)])


def over(dst, src):
    a = src[..., 3:4]
    dst[..., :3] = src[..., :3] * a + dst[..., :3] * (1 - a)
    dst[..., 3:4] = np.maximum(dst[..., 3:4], a)


for cname, (c, m) in (COATS.items() if PREVIEW else ()):
    for mark in ["", "socks", "spots", "dapples"]:
        out = coat.copy()
        out[..., :3] *= hexc(c)
        for layer, col in ((wings, hexc(c) + (1 - hexc(c)) * WING_LIGHTEN), (mane, hexc(m))):
            l = layer.copy()
            l[..., :3] *= col
            over(out, l)
        if mark:
            over(out, LAYERS[mark])
        over(out, details)
        write_png(os.path.join(PREVIEW, "%s%s.png" % (cname, "_" + mark if mark else "")), out)

# ---------------------------------------------------------------- animations
R0 = {s: arm.data.bones["Wing1." + s].matrix_local.to_3x3() for s in "RL"}
MIRROR = Matrix.Diagonal((-1, 1, 1))


def rot(axis, deg):
    return Matrix.Rotation(math.radians(deg), 3, axis)


# Folded: humerus back, forearm forward over it, hand back again (Z fold).
FOLD1 = rot("X", 4) @ rot("Y", -90) @ rot("Z", -90)
FOLDED = [FOLD1, rot("Z", 180) @ FOLD1, rot("X", -12) @ FOLD1]


def spread(a1, a2=0, a3=0, sweep=0):
    """Wing raised by a1 at the shoulder, a2/a3 more at elbow/wrist (degrees)."""
    d1 = rot("Z", sweep) @ rot("Y", -a1)
    d2 = d1 @ rot("Y", -a2)
    return [d1, d2, d2 @ rot("Y", -a3)]


def mix(pa, pb, t):
    return [a.to_quaternion().slerp(b.to_quaternion(), t).to_matrix() for a, b in zip(pa, pb)]


def key_wings(frame, pose):
    for s in "RL":
        ds = pose if s == "R" else [MIRROR @ d @ MIRROR for d in pose]
        prev = Matrix.Identity(3)
        for i, d in enumerate(ds, 1):
            pb = arm.pose.bones["Wing%d.%s" % (i, s)]
            pb.rotation_mode = "QUATERNION"
            pb.rotation_quaternion = (R0[s].inverted() @ prev.inverted() @ d @ R0[s]).to_quaternion()
            pb.keyframe_insert("rotation_quaternion", frame=frame)
            prev = d


FLIGHT_BODY = {"Arm.R": 55, "Arm.L": 55, "Leg.R": 35, "Leg.L": 35, "Tail": -50, "Neck": 15}


def key_body(frame, amount):
    for name, deg in FLIGHT_BODY.items():
        loc, q = STAND[name]
        pb = arm.pose.bones[name]
        pb.rotation_quaternion = q @ Quaternion((1, 0, 0), math.radians(deg * amount))
        pb.location = loc
        pb.keyframe_insert("rotation_quaternion", frame=frame)
        pb.keyframe_insert("location", frame=frame)


def flap(t, period, base, amp):
    ph = 2 * math.pi * t / period
    return spread(base + amp * math.cos(ph), 0.25 * amp * math.cos(ph - 0.7),
                  0.2 * amp * math.cos(ph - 1.4), sweep=-8 * math.sin(ph))


ANIMS = {}
key_wings(0, FOLDED)          # ground animations of the pegasus, 0-4 s
key_wings(96, FOLDED)


def anim(name, start, seconds, loop, pose_at, body_at):
    n = round(seconds * FPS)
    for i in range(n + 1):
        key_wings(start + i, pose_at(i / FPS))
        key_body(start + i, body_at(i / FPS))
    ANIMS[name] = (start / FPS, (start + n) / FPS, loop)


ease = lambda x: 0.5 - 0.5 * math.cos(math.pi * min(max(x, 0), 1))


def takeoff(t):
    if t < 0.3:
        return mix(FOLDED, spread(60), ease(t / 0.3))
    if t < 0.6:
        return mix(spread(60), spread(-40, 10, 8), ease((t - 0.3) / 0.3))
    return mix(spread(-40, 10, 8), flap(0, 1.0, 10, 55), ease((t - 0.6) / 0.4))


def land(t):
    if t < 0.4:
        return mix(flap(0, 1.0, 10, 55), spread(25), ease(t / 0.4))
    return mix(spread(25), FOLDED, ease((t - 0.4) / 0.35))


anim("takeoff", 102, 1.0, False, takeoff, lambda t: ease(t / 0.6))
anim("hover", 132, 1.0, True, lambda t: flap(t, 1.0, 10, 55), lambda t: 0.7)
anim("fly", 168, 0.75, True, lambda t: flap(t, 0.75, 5, 45), lambda t: 1.0)
anim("land", 192, 0.75, False, land, lambda t: 1 - ease(t / 0.75))
anim("glide", 216, 2.0, True, lambda t: spread(8 + 4 * math.sin(math.pi * t)), lambda t: 1.0)
scene.frame_start, scene.frame_end = 0, 264

# ---------------------------------------------------------------- export
bpy.ops.object.select_all(action="DESELECT")
arm.select_set(True)
body.select_set(True)
bpy.ops.export_scene.gltf(
    filepath=os.path.join(OUT, "models", "winged_horse.glb"), export_format="GLB",
    use_selection=True, export_image_format="NONE", export_materials="NONE",
    export_animations=True, export_animation_mode="ACTIONS", export_force_sampling=True,
    export_frame_range=True, export_yup=True, export_apply=False)


# ---------------------------------------------------------------- renders
# Workbench renders of the Blender scene (f3d misreads Blender's glTF skins).
def render_setup():
    """Texture colours as they are, shaded by face orientation like a voxel engine."""
    scene.render.engine = "BLENDER_EEVEE"
    scene.view_settings.view_transform = "Standard"   # AgX greys whites, dulls colours
    scene.view_settings.look = "None"
    scene.render.resolution_x, scene.render.resolution_y = 560, 420
    scene.world = scene.world or bpy.data.worlds.new("w")
    scene.world.use_nodes = True
    scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.30, 0.42, 0.62, 1)
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    cam.data.type = "ORTHO"
    scene.collection.objects.link(cam)
    scene.camera = cam
    mat = bpy.data.materials.new("coat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.interpolation = "Closest"
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    shade = nt.nodes.new("ShaderNodeMath")
    shade.operation, shade.use_clamp = "MULTIPLY_ADD", True
    shade.inputs[1].default_value, shade.inputs[2].default_value = 0.17, 0.85
    mul = nt.nodes.new("ShaderNodeVectorMath")
    mul.operation = "SCALE"
    emit = nt.nodes.new("ShaderNodeEmission")
    outn = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(geo.outputs["Normal"], sep.inputs[0])
    nt.links.new(sep.outputs["Z"], shade.inputs[0])
    nt.links.new(tex.outputs["Color"], mul.inputs[0])
    nt.links.new(shade.outputs[0], mul.inputs["Scale"])
    nt.links.new(mul.outputs[0], emit.inputs["Color"])
    nt.links.new(emit.outputs[0], outn.inputs["Surface"])
    body.data.materials.append(mat)
    ref = bpy.data.objects.new("player", bpy.data.meshes.new("player"))
    rb = bmesh.new()
    bmesh.ops.create_cube(rb, size=1.0)
    for v in rb.verts:
        v.co = Vector((v.co.x * 0.6, v.co.y * 0.6, (v.co.z + 0.5) * 1.8))
    rb.to_mesh(ref.data)
    grey = bpy.data.materials.new("player")
    grey.use_nodes = True
    grey.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.35, 0.35, 0.38, 1)
    ref.data.materials.append(grey)
    ref.location = (1.4, -0.2, 0)
    scene.collection.objects.link(ref)
    return cam, tex, ref


def render(path, frame, texture, az, el=15, player=False, close=False, scale=1.0):
    """Orthographic view; the player box is sized for the in-game horse scale."""
    cam, tex, ref = RENDER
    ref.hide_render = not player
    ref.scale = (1 / scale,) * 3
    tex.image = bpy.data.images.load(texture, check_existing=True)
    scene.frame_set(int(frame), subframe=frame - int(frame))
    dg = bpy.context.evaluated_depsgraph_get()
    me = body.evaluated_get(dg).to_mesh()
    pts = [v.co.copy() for v in me.vertices]
    body.evaluated_get(dg).to_mesh_clear()
    if player:
        pts += [Vector((1.4 + 0.3 / scale, 0, 1.8 / scale)), Vector((1.4 - 0.3 / scale, 0, 0))]
    lo = Vector([min(p[i] for p in pts) for i in range(3)])
    hi = Vector([max(p[i] for p in pts) for i in range(3)])
    c = (lo + hi) / 2
    if close == "head":
        c, lo, hi = Vector((0, 1.3, 1.8)), O, Vector((0, 1.5, 1.0))
    elif close == "tail":
        c, lo, hi = Vector((0, -1.0, 1.1)), O, Vector((0, 1.3, 1.3))
    elif close == "wing":
        c, lo, hi = Vector((0.5, 0.0, 1.25)), O, Vector((0, 1.6, 1.2))
    a, e = math.radians(az), math.radians(el)
    d = Vector((math.cos(a) * math.cos(e), math.sin(a) * math.cos(e), math.sin(e)))
    cam.location = c + d * 20
    cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
    cam.data.ortho_scale = (hi - lo).length * 1.05
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


if PREVIEW and os.environ.get("RENDER"):
    RENDER = render_setup()
    for spec in os.environ["RENDER"].split(";"):
        name, frame, tex, az, el, flag = spec.split(",")
        render(os.path.join(PREVIEW, "r_" + name + ".png"), float(frame),
               os.path.join(PREVIEW, tex + ".png"), float(az), float(el),
               flag == "1", {"c": "head", "w": "wing", "t": "tail"}.get(flag), 0.85)

for name, (a, b, loop) in ANIMS.items():
    print("ANIM %s = { range = { x = %.4f, y = %.4f }, loop = %s }" % (name, a, b, str(loop).lower()))
print("UV rows used", USED_ROWS, "/", H)
