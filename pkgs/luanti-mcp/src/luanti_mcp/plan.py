"""Build plans: declarative JSON turned into voxels, never executed as code.

Luanti axes: +x east, +y up, +z north. A plan is local to `origin`; its
operations run in order, a later one overwrites an earlier one.
The format is documented for the model in `guide.txt`.
"""

from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from . import terrain

MAX_NODES = 3_000_000  # Voxels produced by all operations, overlaps counted
MAX_VOLUME = 4_000_000  # Bounding box of the plan
MAX_DEPTH = 8  # Nested components

DIRS = {
    "north": (0, 0, 1),
    "south": (0, 0, -1),
    "east": (1, 0, 0),
    "west": (-1, 0, 0),
    "up": (0, 1, 0),
    "down": (0, -1, 0),
}

# Horizontal direction the placer looked at -> facedir / 4dir (`core.dir_to_facedir`).
FACEDIR = {(0, 0, 1): 0, (1, 0, 0): 1, (0, 0, -1): 2, (-1, 0, 0): 3}

# Direction of the supporting surface -> wallmounted (`core.dir_to_wallmounted`).
WALLMOUNTED = {(0, 1, 0): 0, (0, -1, 0): 1, (1, 0, 0): 2, (-1, 0, 0): 3, (0, 0, 1): 4, (0, 0, -1): 5}

# Clockwise quarter turn seen from above: north -> east -> south -> west.
QUARTER = np.array([[0, 0, 1], [0, 1, 0], [-1, 0, 0]])


class PlanError(ValueError):
    """A plan the model must fix; the message tells it how."""


def _rotation(degrees: int) -> np.ndarray:
    if degrees % 90:
        raise PlanError(f"rotate: multiple of 90 expected, got {degrees}")
    return np.linalg.matrix_power(QUARTER, (degrees // 90) % 4)


def _mirror(axes: str) -> np.ndarray:
    m = np.eye(3, dtype=int)
    for axis in axes or "":
        if axis not in "xz":
            raise PlanError(f"mirror: 'x' and/or 'z' expected, got {axes!r}")
        m["xyz".index(axis), "xyz".index(axis)] = -1
    return m


@dataclass
class Layer:
    """Voxels of one operation, in world coordinates."""

    coords: np.ndarray  # (N, 3) int64
    node: str
    facing: np.ndarray | None  # (3,) direction once transformed, or None
    upside_down: bool
    only: str | None


@dataclass
class Compiled:
    layers: list[Layer] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)  # Warnings for the preview

    def bbox(self) -> tuple[np.ndarray, np.ndarray]:
        if not self.layers:
            raise PlanError("the plan places nothing")
        lo = np.min([layer.coords.min(axis=0) for layer in self.layers], axis=0)
        hi = np.max([layer.coords.max(axis=0) for layer in self.layers], axis=0)
        return lo, hi

    def nodes(self) -> set[str]:
        return {layer.node for layer in self.layers}


def _ints(value, n: int, what: str) -> list[int]:
    if not isinstance(value, list | tuple) or len(value) != n:
        raise PlanError(f"{what}: list of {n} integers expected, got {value!r}")
    try:
        return [int(v) for v in value]
    except (TypeError, ValueError) as e:
        raise PlanError(f"{what}: integers expected, got {value!r}") from e


def _grid(lo, hi) -> np.ndarray:
    """All integer points of the box lo..hi (inclusive), as (N, 3)."""
    lo, hi = np.minimum(lo, hi), np.maximum(lo, hi)
    if np.prod(hi - lo + 1) > MAX_NODES:
        raise PlanError(f"box {lo.tolist()}..{hi.tolist()} too large")
    axes = [np.arange(a, b + 1) for a, b in zip(lo, hi, strict=True)]
    return np.stack(np.meshgrid(*axes, indexing="ij"), axis=-1).reshape(-1, 3)


def _shape(op: dict) -> np.ndarray:
    """Local points of a primitive, before `clip`, `repeat` and transforms."""
    hollow = bool(op.get("hollow"))
    if "box" in op:
        b = np.array(_ints(op["box"], 6, "box"))
        lo, hi = np.minimum(b[:3], b[3:]), np.maximum(b[:3], b[3:])
        p = _grid(lo, hi)
        if op.get("walls"):
            p = p[(p[:, 0] == lo[0]) | (p[:, 0] == hi[0]) | (p[:, 2] == lo[2]) | (p[:, 2] == hi[2])]
        elif hollow:
            p = p[((p == lo) | (p == hi)).any(axis=1)]
        return p
    if "cylinder" in op:
        cx, cy, cz, r, length = _ints(op["cylinder"], 5, "cylinder [x, y, z, radius, length]")
        axis = "xyz".index(op.get("axis", "y")) if op.get("axis", "y") in ("x", "y", "z") else None
        if axis is None or r < 0 or length < 1:
            raise PlanError("cylinder: axis x|y|z, radius >= 0, length >= 1")
        c = np.array([cx, cy, cz])
        lo, hi = c - r, c + r
        lo[axis], hi[axis] = c[axis], c[axis] + length - 1
        p = _grid(lo, hi)
        radial = [i for i in range(3) if i != axis]
        d2 = ((p[:, radial] - c[radial]) ** 2).sum(axis=1)
        keep = d2 <= (r + 0.5) ** 2
        if hollow:
            keep &= d2 > (r - 0.5) ** 2
        return p[keep]
    if "sphere" in op:
        cx, cy, cz, r = _ints(op["sphere"], 4, "sphere [x, y, z, radius]")
        c = np.array([cx, cy, cz])
        p = _grid(c - r, c + r)
        d2 = ((p - c) ** 2).sum(axis=1)
        keep = d2 <= (r + 0.5) ** 2
        if hollow:
            keep &= d2 > (r - 0.5) ** 2
        return p[keep]
    if "line" in op:
        b = np.array(_ints(op["line"], 6, "line"))
        n = int(np.abs(b[3:] - b[:3]).max()) + 1
        return np.unique(np.rint(np.linspace(b[:3], b[3:], n)).astype(int), axis=0)
    if "set" in op:
        pts = op["set"]
        if not isinstance(pts, list) or not pts:
            raise PlanError("set: list of [x, y, z] expected")
        return np.array([_ints(p, 3, "set point") for p in pts])
    raise PlanError(f"unknown operation, keys {sorted(op)}: box, cylinder, sphere, line, set, terrain or use")


def _repeat(points: np.ndarray, op: dict) -> np.ndarray:
    if "repeat" not in op:
        return points
    count, dx, dy, dz = _ints(op["repeat"], 4, "repeat [count, dx, dy, dz]")
    if count < 1:
        raise PlanError("repeat: count >= 1")
    step = np.array([dx, dy, dz])
    return np.concatenate([points + i * step for i in range(count)])


def _clip(points: np.ndarray, op: dict) -> np.ndarray:
    if "clip" not in op:
        return points
    b = np.array(_ints(op["clip"], 6, "clip"))
    lo, hi = np.minimum(b[:3], b[3:]), np.maximum(b[:3], b[3:])
    return points[((points >= lo) & (points <= hi)).all(axis=1)]


def compile_plan(plan: dict) -> Compiled:
    """Checks the structure and produces world-space layers, in order."""
    if not isinstance(plan, dict):
        raise PlanError("plan: JSON object expected")
    origin = np.array(_ints(plan.get("origin"), 3, "origin [x, y, z]"))
    components = plan.get("components") or {}
    if not isinstance(components, dict):
        raise PlanError("components: object {name: [operations]} expected")
    root = _rotation(int(plan.get("rotate", 0)))
    out = Compiled()
    count = 0

    def run(ops, a: np.ndarray, b: np.ndarray, depth: int) -> None:
        nonlocal count
        if depth > MAX_DEPTH:
            raise PlanError("components nested too deep (recursive use?)")
        if not isinstance(ops, list):
            raise PlanError("operations: list expected")
        for op in ops:
            if not isinstance(op, dict):
                raise PlanError(f"operation: object expected, got {op!r}")
            if "use" in op:
                body = components.get(op["use"])
                if body is None:
                    raise PlanError(f"use: unknown component {op['use']!r}")
                at = op.get("at", [0, 0, 0])
                points = [at] if at and not isinstance(at[0], list) else at
                local = _rotation(int(op.get("rotate", 0))) @ _mirror(op.get("mirror", ""))
                offsets = _repeat(np.array([_ints(p, 3, "use at") for p in points]), op)
                for off in offsets:
                    run(body, a @ local, a @ off + b, depth + 1)
                continue
            if "terrain" in op:
                for points, node in terrain.layers(op, out.notes):
                    points = _clip(_repeat(points, op), op)
                    count += len(points)
                    if len(points):
                        out.layers.append(Layer(points @ a.T + b, node, None, False, op.get("only")))
                if count > MAX_NODES:
                    raise PlanError(f"plan too large: over {MAX_NODES} voxels")
                continue
            node = op.get("node")
            if not isinstance(node, str) or not node:
                raise PlanError(f"operation without 'node': {op!r}")
            points = _clip(_repeat(_shape(op), op), op)
            count += len(points)
            if count > MAX_NODES:
                raise PlanError(f"plan too large: over {MAX_NODES} voxels")
            facing = op.get("facing")
            if facing is not None and facing not in DIRS:
                raise PlanError(f"facing: one of {', '.join(DIRS)}")
            if len(points):
                out.layers.append(
                    Layer(
                        coords=points @ a.T + b,
                        node=node,
                        facing=a @ np.array(DIRS[facing]) if facing else None,
                        upside_down=bool(op.get("upside_down")),
                        only=op.get("only"),
                    )
                )

    run(plan.get("ops"), root, origin, 0)
    lo, hi = out.bbox()
    if np.prod(hi - lo + 1) > MAX_VOLUME:
        raise PlanError(f"plan spans {(hi - lo + 1).tolist()}: max volume {MAX_VOLUME}")
    return out


def param2(paramtype2: str | None, facing: np.ndarray | None, upside_down: bool) -> int:
    """param2 a player would get placing the node (`facing` as in `guide.txt`)."""
    if facing is None:
        return 0
    d = tuple(int(v) for v in facing)
    if paramtype2 in ("facedir", "colorfacedir", "4dir", "color4dir"):
        p = FACEDIR.get(d, 0)
        if upside_down and paramtype2 in ("facedir", "colorfacedir"):
            # Same remap as Mineclonia's upside-down stairs.
            p = {0: 20, 1: 23, 2: 22, 3: 21}[p]
        return p
    if paramtype2 in ("wallmounted", "colorwallmounted"):
        return WALLMOUNTED.get(d, 1)
    return 0


def rasterize(compiled: Compiled, lo, hi, palette: list[str], info, world=None):
    """Dense arrays over lo..hi: plan palette index (-1 = keep) and param2.

    `info(name)` returns the catalog entry of a node (`paramtype2`, `groups`).
    `world` (palette indices, names) decides `only` filters; without it they
    pass everywhere (no world to compare with).
    """
    lo, hi = np.asarray(lo), np.asarray(hi)
    shape = tuple(hi - lo + 1)
    idx = np.full(shape, -1, dtype=np.int32)
    p2 = np.zeros(shape, dtype=np.uint8)
    index = {name: i for i, name in enumerate(palette)}
    for layer in compiled.layers:
        c = layer.coords - lo
        if layer.only and world is not None:
            c = c[_only_mask(layer.only, world, c, info)]
        x, y, z = c.T
        idx[x, y, z] = index[layer.node]
        entry = info(layer.node) or {}
        p2[x, y, z] = param2(entry.get("paramtype2"), layer.facing, layer.upside_down)
    return idx, p2


def _passes(only: str, name: str, info) -> bool:
    if only == "air":
        return name == "air"
    if only == "solid":
        return name not in ("air", "ignore") and not (info(name) or {}).get("liquid")
    if only.startswith("group:"):
        return bool(((info(name) or {}).get("groups") or {}).get(only[6:]))
    return name == only


def _only_mask(only: str, world, c: np.ndarray, info) -> np.ndarray:
    widx, wnames = world
    ok = np.array([_passes(only, n, info) for n in wnames], dtype=bool)
    return ok[widx[c[:, 0], c[:, 1], c[:, 2]]]
