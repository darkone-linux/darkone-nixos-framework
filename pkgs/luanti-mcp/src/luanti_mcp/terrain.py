"""Natural relief for plans: heightfields from fractal noise.

Ridged multifractal noise (sharp crests, branching valleys) mixed with plain
fBm (rounded hills), shaped by an irregular footprint. Deterministic: the same
`seed` gives the same relief, so a preview and its build match.
"""

from __future__ import annotations

import numpy as np

DEFAULT_TOP = [[0.55, "mcl_core:dirt_with_grass"], [0.78, "mcl_core:stone"], [1.0, "mcl_core:snowblock"]]
SOIL_TOPS = ("grass", "dirt", "podzol", "mycelium")
MAX_MEAN_SLOPE = 45  # Degrees: above, warn (see `layers`)
CLIFF_SLOPE = 2.5  # Height difference with a neighbour above which a column is a rock face
CLIFF_FROM = 0.35  # Fraction of the height under which steep ground stays soil (wooded slopes)


def _noise(x: np.ndarray, z: np.ndarray, rng: np.random.Generator) -> np.ndarray:
    """Smooth value noise in [0, 1] at coordinates in grid cells.

    The grid is turned by a random angle: an axis-aligned one shows as
    square blocks and straight crests in game.
    """
    a = rng.random() * np.pi
    u, v = x * np.cos(a) - z * np.sin(a), x * np.sin(a) + z * np.cos(a)
    u, v = u - u.min() + rng.random(), v - v.min() + rng.random()
    grid = rng.random((int(u.max()) + 2, int(v.max()) + 2))
    i, j = np.floor(u).astype(int), np.floor(v).astype(int)
    fu, fv = u - i, v - j
    su, sv = fu * fu * (3 - 2 * fu), fv * fv * (3 - 2 * fv)
    return (grid[i, j] * (1 - su) + grid[i + 1, j] * su) * (1 - sv) + (
        grid[i, j + 1] * (1 - su) + grid[i + 1, j + 1] * su
    ) * sv


def heightfield(nx: int, nz: int, *, seed: int, ridges: float, roughness: float, scale: float, edge: str) -> np.ndarray:
    """Relief in [0, 1] over an nx × nz footprint, highest point at 1."""
    rng = np.random.default_rng(seed)
    x, z = np.meshgrid(np.arange(nx, dtype=float), np.arange(nz, dtype=float), indexing="ij")

    # Domain warp: crests and valleys bend and branch instead of running straight.
    x, z = (
        x + (_noise(x / scale, z / scale, rng) - 0.5) * scale / 2,
        z + (_noise(x / scale, z / scale, rng) - 0.5) * scale / 2,
    )
    total, norm, amp, weight = np.zeros((nx, nz)), 0.0, 1.0, np.ones((nx, nz))
    s = scale
    for _ in range(7):
        n = _noise(x / max(s, 1.5), z / max(s, 1.5), rng)
        ridge = (1 - np.abs(2 * n - 1)) ** 2

        # Ridged multifractal: fine crests grow on the main ridges only.
        total += amp * ((1 - ridges) * n + ridges * ridge * weight)
        weight = np.clip(ridge * 2, 0, 1)
        norm += amp
        amp *= 0.35 + 0.3 * roughness
        s /= 2
        if s < 1:
            break
    h = total / norm

    if edge == "round":
        # Ellipse with a noisy outline: foothills, spurs and bays, not a disc.
        ex = ((np.arange(nx) + 0.5) / nx * 2 - 1)[:, None]
        ez = ((np.arange(nz) + 0.5) / nz * 2 - 1)[None, :]
        big = max(nx, nz) / 3
        d = np.hypot(ex, ez) + 0.35 * (_noise(x / big, z / big, rng) - 0.5)
        t = np.clip((1 - d) / 0.6, 0, 1)
        h = h * t * t * (3 - 2 * t)

    h = np.clip(h - h.min(), 0, None)
    return h / h.max() if h.max() > 0 else h


def steepness(cols: np.ndarray) -> tuple[float, float]:
    """Mean and 90th percentile slope of the relief, in degrees."""
    gx, gz = np.gradient(cols.astype(float))
    s = np.hypot(gx, gz)[cols > 0]
    if not len(s):
        return 0.0, 0.0
    return float(np.degrees(np.arctan(s.mean()))), float(np.degrees(np.arctan(np.percentile(s, 90))))


def layers(op: dict, notes: list[str]) -> list[tuple[np.ndarray, str]]:
    """(local points, node) of a `terrain` operation, see `guide.txt`; warnings go to `notes`."""
    from .plan import PlanError, _ints  # Shared validation helpers

    x1, z1, x2, z2 = _ints(op["terrain"], 4, "terrain [x1, z1, x2, z2]")
    x1, x2, z1, z2 = min(x1, x2), max(x1, x2), min(z1, z2), max(z1, z2)
    nx, nz = x2 - x1 + 1, z2 - z1 + 1
    height = int(op.get("height", 20))
    base = int(op.get("base", 0))
    if nx < 2 or nz < 2 or height == 0 or nx * nz > 400_000:
        raise PlanError("terrain: footprint 2×2..~630×630, height != 0")
    ridges = float(np.clip(op.get("ridges", 0.6), 0, 1))
    roughness = float(np.clip(op.get("roughness", 0.5), 0, 1))
    edge = op.get("edge", "round")
    if edge not in ("round", "none"):
        raise PlanError("terrain: edge 'round' or 'none'")
    rel = heightfield(
        nx, nz, seed=int(op.get("seed", 1)), ridges=ridges, roughness=roughness,
        scale=float(op.get("scale", max(nx, nz) / 3)), edge=edge,
    )
    cols = np.rint(rel * abs(height)).astype(int)
    xs, zs = np.nonzero(cols > 0)
    hcol = cols[xs, zs]

    # Real massifs average 25–40° (footprint ~5 × height): steeper reads as a
    # needle of columns in game.
    mean, p90 = steepness(cols)
    if mean > MAX_MEAN_SLOPE:
        wider = int(np.ceil(max(nx, nz) * np.tan(np.radians(mean)) / np.tan(np.radians(35))))
        notes.append(
            f"terrain {op['terrain']}: mean slope {mean:.0f}° (steepest tenth {p90:.0f}°), real relief 25–40°: "
            f"widen the footprint to ~{wider} nodes or lower the height."
        )

    # Rock faces: steep steps between neighbours.
    gx, gz = np.gradient(cols.astype(float))
    cliff = ((np.hypot(gx, gz) > CLIFF_SLOPE) & (cols > CLIFF_FROM * abs(height)))[xs, zs]

    core = op.get("core", "mcl_core:stone")
    if height < 0:
        # Basin: carve downward from `base`, floor material at the bottom.
        floor = op.get("floor", "mcl_core:sand")
        rep = np.repeat(np.arange(len(xs)), hcol)
        depth = np.arange(hcol.sum()) - np.repeat(np.cumsum(hcol) - hcol, hcol)
        air = np.stack([xs[rep] + x1, base - depth, zs[rep] + z1], axis=1)
        bottom = np.stack([xs + x1, base - hcol, zs + z1], axis=1)
        return [(air, "air"), (bottom, floor)]

    bands = op.get("top") or DEFAULT_TOP
    try:
        limits = np.array([float(b[0]) for b in bands])
        names = [str(b[1]) for b in bands]
    except (TypeError, ValueError, IndexError) as e:
        raise PlanError("terrain top: [[fraction of height, node], ...]") from e

    # Jagged band limits: tree and snow lines follow gullies, never a ring.
    rng = np.random.default_rng(int(op.get("seed", 1)) + 3)
    jitter = 0.16 * (_noise(xs / 6.0, zs / 6.0, rng) - 0.5)
    level = np.searchsorted(limits, hcol / height + jitter)
    top_node = np.array(names, dtype=object)[np.minimum(level, len(names) - 1)]
    top_node[cliff] = op.get("cliff", core)
    soil, soil_depth = (op.get("soil") or ["mcl_core:dirt", 3])[:2]
    soil_top = np.array([any(k in str(n) for k in SOIL_TOPS) for n in top_node], dtype=bool)

    # Columns from `base - down` up to the surface, one material per cell.
    down = max(0, int(op.get("down", 0)))
    total = hcol + down
    rep = np.repeat(np.arange(len(xs)), total)
    k = np.arange(total.sum()) - np.repeat(np.cumsum(total) - total, total)
    y = base - down + k
    from_top = total[rep] - 1 - k
    nodes = np.full(len(k), core, dtype=object)
    nodes[(from_top > 0) & (from_top <= int(soil_depth)) & soil_top[rep]] = soil
    nodes[from_top == 0] = top_node[rep][from_top == 0]
    pts = np.stack([xs[rep] + x1, y, zs[rep] + z1], axis=1)
    out = [(pts[nodes == n], str(n)) for n in dict.fromkeys(nodes)]

    # Cover: plants on soil tops, one draw per column, first match wins.
    rng = np.random.default_rng(int(op.get("seed", 1)) + 7)
    draw = rng.random(len(xs))
    acc = 0.0
    for entry in op.get("cover") or []:
        node, density = str(entry[0]), float(entry[1])
        pick = soil_top & (draw >= acc) & (draw < acc + density)
        acc += density
        if pick.any():
            out.append((np.stack([xs[pick] + x1, base + hcol[pick], zs[pick] + z1], axis=1), node))
    return out
