"""Boxes exchanged with the claude_bridge mod, and terrain analysis.

Wire format (see the mod header): `{min, max, palette, rle}` where `rle` is a
flat list `count, palette index, param2, ...`, x fastest then y then z.
In Python a box is a dense array indexed `[x, y, z]` from `min`.
"""

from __future__ import annotations

from collections import deque

import numpy as np


def vec(p) -> np.ndarray:
    return np.array([int(round(p["x"])), int(round(p["y"])), int(round(p["z"]))])


def to_wire(v) -> dict:
    return {"x": int(v[0]), "y": int(v[1]), "z": int(v[2])}


def decode(enc: dict) -> tuple[np.ndarray, np.ndarray, list[str], np.ndarray]:
    """Mod box -> (palette index [x, y, z], param2 [x, y, z], palette, min)."""
    lo, hi = vec(enc["min"]), vec(enc["max"])
    sx, sy, sz = hi - lo + 1
    rle = np.asarray(enc.get("rle") or [], dtype=np.int64).reshape(-1, 3)
    idx = np.repeat(rle[:, 1], rle[:, 0]).astype(np.int32)
    p2 = np.repeat(rle[:, 2], rle[:, 0]).astype(np.uint8)
    if idx.size != sx * sy * sz:
        raise ValueError(f"box {lo}..{hi}: {idx.size} nodes received, {sx * sy * sz} expected")
    idx = idx.reshape(sz, sy, sx).transpose(2, 1, 0)
    p2 = p2.reshape(sz, sy, sx).transpose(2, 1, 0)
    return idx, p2, list(enc.get("palette") or []), lo


def encode(idx: np.ndarray, p2: np.ndarray, palette: list[str], lo) -> dict:
    """Dense box -> mod box. Palette index -1 (keep) becomes entry 0, ""."""
    flat_i = (idx.transpose(2, 1, 0).reshape(-1) + 1).astype(np.int64)
    flat_p = p2.transpose(2, 1, 0).reshape(-1).astype(np.int64)
    key = flat_i * 256 + flat_p
    starts = np.flatnonzero(np.r_[True, key[1:] != key[:-1]])
    counts = np.diff(np.r_[starts, key.size])
    rle = np.stack([counts, flat_i[starts], flat_p[starts]], axis=1).reshape(-1)
    hi = np.asarray(lo) + np.array(idx.shape) - 1
    return {"min": to_wire(lo), "max": to_wire(hi), "palette": [""] + list(palette), "rle": rle.tolist()}


def chunks(idx: np.ndarray, size: int = 32):
    """(offset, slices) of the size³ chunks holding at least one write."""
    sx, sy, sz = idx.shape
    for x in range(0, sx, size):
        for y in range(0, sy, size):
            for z in range(0, sz, size):
                s = (slice(x, x + size), slice(y, y + size), slice(z, z + size))
                if (idx[s] >= 0).any():
                    yield np.array([x, y, z]), s


def solid_mask(idx: np.ndarray, palette: list[str], info) -> np.ndarray:
    """Ground: neither air, liquid, plants, leaves nor tree trunks (a canopy is no ceiling)."""
    passable = {"airlike", "plantlike", "firelike", "torchlike", "signlike", "raillike"}

    def ground(name: str) -> bool:
        n = info(name) or {}
        groups = n.get("groups") or {}
        return name not in ("air", "ignore") and not n.get("liquid") and n.get("drawtype") not in passable and not groups.get("leaves") and not groups.get("tree")

    return np.array([ground(n) for n in palette], dtype=bool)[idx]


def surface(solid: np.ndarray) -> np.ndarray:
    """Index of the highest solid node per (x, z) column, -1 if none."""
    sy = solid.shape[1]
    top = sy - 1 - np.argmax(solid[:, ::-1, :], axis=1)
    return np.where(solid.any(axis=1), top, -1)


def cavities(idx: np.ndarray, palette: list[str], solid: np.ndarray, min_volume: int = 30):
    """Connected air volumes under the surface, largest first.

    Each item: {volume, min, max (box indices), floor (most common node under
    the air)}; `label` maps every voxel to its cavity number (0 = none).
    """
    top = surface(solid)
    ys = np.arange(solid.shape[1])[None, :, None]
    air_id = [i for i, n in enumerate(palette) if n == "air"]
    under = np.isin(idx, air_id) & (ys < top[:, None, :])
    label = np.zeros(idx.shape, dtype=np.int32)
    found = []
    shape = np.array(idx.shape)
    for start in zip(*np.nonzero(under), strict=True):
        if label[start]:
            continue
        n = len(found) + 1
        label[start] = n
        queue, cells = deque([start]), [start]
        while queue:
            x, y, z = queue.popleft()
            for dx, dy, dz in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)):
                q = (x + dx, y + dy, z + dz)
                if 0 <= q[0] < shape[0] and 0 <= q[1] < shape[1] and 0 <= q[2] < shape[2]:
                    if under[q] and not label[q]:
                        label[q] = n
                        queue.append(q)
                        cells.append(q)
        found.append(np.array(cells))
    out, small = [], []
    for n, cells in enumerate(found, start=1):
        if len(cells) < min_volume:
            small.append(n)
            continue
        below = cells - [0, 1, 0]
        below = below[below[:, 1] >= 0]
        floor = idx[below[:, 0], below[:, 1], below[:, 2]]
        floor = floor[solid[below[:, 0], below[:, 1], below[:, 2]]]
        common = palette[np.bincount(floor).argmax()] if floor.size else "?"
        out.append({"n": n, "volume": len(cells), "min": cells.min(axis=0), "max": cells.max(axis=0), "floor": common})
    label[np.isin(label, small)] = 0
    out.sort(key=lambda c: -c["volume"])
    return out, label


def terrain_fit(solid: np.ndarray, written: np.ndarray, lo, hi) -> dict:
    """How a build sits in the terrain.

    `solid`: ground after the build, over a box containing the build box
    `lo..hi` (indices); `written`: non-air nodes of the plan over the build box.
    Sides are measured above the base layer; faces outside `solid` are skipped.
    """
    (x0, y0, z0), (x1, y1, z1) = lo, hi
    sx, sy, sz = solid.shape
    up = slice(y0 + 1, y1 + 1)
    faces = {
        "north": (slice(x0, x1 + 1), up, z1 + 1) if z1 + 1 < sz else None,
        "south": (slice(x0, x1 + 1), up, z0 - 1) if z0 > 0 else None,
        "east": (x1 + 1, up, slice(z0, z1 + 1)) if x1 + 1 < sx else None,
        "west": (x0 - 1, up, slice(z0, z1 + 1)) if x0 > 0 else None,
    }
    sides = {k: float(solid[s].mean()) for k, s in faces.items() if s is not None and solid[s].size}
    over = float(solid[x0 : x1 + 1, y1 + 1, z0 : z1 + 1].mean()) if y1 + 1 < sy else None

    # Base columns (lowest node in the 2 bottom layers; eaves excluded): ground under them?
    lowest = np.argmax(written, axis=1)
    xs, zs = np.nonzero(written.any(axis=1) & (lowest <= 1))
    below = lowest[xs, zs] + y0 - 1
    inside = below >= 0
    supported = solid[xs[inside] + x0, below[inside], zs[inside] + z0]
    return {"sides": sides, "over": over, "floating": int((~supported).sum()), "columns": len(xs)}


DIRECTIONS = {(1, 0, 0): "east", (-1, 0, 0): "west", (0, 1, 0): "up", (0, -1, 0): "down", (0, 0, 1): "north", (0, 0, -1): "south"}
WALLMOUNTED_DIR = {0: (0, 1, 0), 1: (0, -1, 0), 2: (1, 0, 0), 3: (-1, 0, 0), 4: (0, 0, 1), 5: (0, 0, -1)}
ROTATED = ("facedir", "colorfacedir", "4dir", "color4dir")


def turn_box(box, quarters: int) -> np.ndarray:
    """Box extents [x1,y1,z1, x2,y2,z2] turned clockwise seen from above (facedir 0..3)."""
    lo, hi = np.array(box[:3], dtype=float), np.array(box[3:], dtype=float)
    for _ in range(quarters % 4):
        lo, hi = np.array([lo[2], lo[1], -hi[0]]), np.array([hi[2], hi[1], -lo[0]])
    return np.concatenate([lo, hi])


def placement_issues(after: np.ndarray, palette: list[str], cells: np.ndarray, p2: np.ndarray, info, origin, limit: int = 12):
    """Plan nodes spilling into occupied neighbours, or hanging on nothing.

    `after`: palette indices of the world box after the build; `cells`: indices
    of the plan's nodes in it, `p2` their param2; `origin`: world position of
    index (0, 0, 0). Geometry comes from the node boxes the mod exports.
    """
    shape = np.array(after.shape)
    empty = np.array([n in ("air", "ignore") or bool((info(n) or {}).get("liquid")) for n in palette], dtype=bool)

    def occupied(c) -> bool:
        return bool((c >= 0).all() and (c < shape).all() and not empty[after[tuple(c)]])

    issues = []
    for cell, param2 in zip(cells, p2, strict=True):
        name = palette[after[tuple(cell)]]
        n = info(name) or {}
        where = (cell + origin).tolist()
        groups = n.get("groups") or {}

        # Stairs, slabs, blocks hold by themselves (roof eaves, overhangs).
        if groups.get("building_block"):
            continue

        # Wallmounted without `attached_node` (lrfurn sofas): rotation only,
        # the furniture stands on the floor.
        if n.get("paramtype2") in ("wallmounted", "colorwallmounted"):
            d = WALLMOUNTED_DIR.get(int(param2) & 7) if groups.get("attached_node") else (0, -1, 0)
            if d and not occupied(cell + d):
                issues.append(f"{name} at {where} hangs on nothing: needs a block {DIRECTIONS[d]}")
            continue
        if not n.get("box"):
            if groups.get("attached_node") and not occupied(cell + (0, -1, 0)):
                issues.append(f"{name} at {where} needs a block below")
            continue
        e = turn_box(n["box"], int(param2) & 3 if n.get("paramtype2") in ROTATED else 0)

        # Furniture longer than a node covers its neighbour: keep it free.
        spans = [[k for k in (-1, 0, 1) if e[a + 3] > k - 0.45 and e[a] < k + 0.45] for a in range(3)]
        for off in ((x, y, z) for x in spans[0] for y in spans[1] for z in spans[2]):
            if off != (0, 0, 0) and occupied(cell + off):
                other = palette[after[tuple(cell + off)]]
                issues.append(f"{name} at {where} extends into {(cell + off + origin).tolist()}, taken by {other}")

        # Support side from the shape: floor, ceiling, else the wall it touches.
        if e[1] <= -0.45:
            needs = [(0, -1, 0)]
        elif e[4] >= 0.45:
            needs = [(0, 1, 0)]
        else:
            needs = [d for d, a, s in (((1, 0, 0), 3, 1), ((-1, 0, 0), 0, -1), ((0, 0, 1), 5, 1), ((0, 0, -1), 2, -1)) if s * e[a] >= 0.45]
        if needs and not any(occupied(cell + d) for d in needs):
            sides = " or ".join(DIRECTIONS[d] for d in needs)
            issues.append(f"{name} at {where} has no support: needs a block {sides}")
    return issues[:limit], len(issues)
