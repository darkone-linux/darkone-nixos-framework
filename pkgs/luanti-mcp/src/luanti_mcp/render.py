"""PNG renders of a box: isometric view from the south-east, and top view.

Inputs: palette index array `[x, y, z]`, colours `(P, 3)`, visibility `(P,)`.
Images stay under `max_px`: their size is what costs tokens.
"""

from __future__ import annotations

import io

import numpy as np
from PIL import Image, ImageChops, ImageDraw

SHADE_TOP, SHADE_EAST, SHADE_SOUTH = 1.0, 0.78, 0.62


def _png(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, "PNG", optimize=True)
    return buf.getvalue()


def iso(idx: np.ndarray, rgb: np.ndarray, visible: np.ndarray, max_px: int = 1024, dim: np.ndarray | None = None) -> bytes:
    """Isometric render, viewer above the south-east corner (north-west is far).

    `dim`: bool mask `[x, y, z]` of voxels drawn washed out (unchanged terrain
    in a preview, so the build stands out).
    """
    sx, sy, sz = idx.shape
    vis = visible[idx]
    pad = np.pad(vis, 1)
    top = vis & ~pad[1:-1, 2:, 1:-1]
    east = vis & ~pad[2:, 1:-1, 1:-1]
    south = vis & ~pad[1:-1, 1:-1, :-2]
    xs, ys, zs = np.nonzero(top | east | south)

    # a grows east, b grows south: the viewer sits at large a + b.
    width_cells = sx + sz
    s = max(2, int(min(max_px / width_cells, max_px / (width_cells / 2 + sy))))
    s -= s % 2
    w, h = width_cells * s + 2, int(width_cells * s / 2 + sy * s) + 2
    img = Image.new("RGB", (w, h), (235, 240, 245))
    draw = ImageDraw.Draw(img)
    ox, oy = sz * s, sy * s

    def pt(a, b, y):
        return (ox + (a - b) * s, oy + (a + b) * s / 2 - y * s)

    colors = rgb.astype(np.float32)
    if dim is not None:
        washed = dim[xs, ys, zs]
    order = np.argsort(xs + (sz - 1 - zs) + ys, kind="stable")
    for k in order:
        x, y, z = int(xs[k]), int(ys[k]), int(zs[k])
        a, b = x, sz - 1 - z
        c = colors[idx[x, y, z]]
        if dim is not None and washed[k]:
            c = c * 0.45 + 140
        if top[x, y, z]:
            draw.polygon([pt(a, b, y + 1), pt(a + 1, b, y + 1), pt(a + 1, b + 1, y + 1), pt(a, b + 1, y + 1)], fill=tuple((c * SHADE_TOP).astype(int)))
        if east[x, y, z]:
            draw.polygon([pt(a + 1, b, y), pt(a + 1, b + 1, y), pt(a + 1, b + 1, y + 1), pt(a + 1, b, y + 1)], fill=tuple((c * SHADE_EAST).astype(int)))
        if south[x, y, z]:
            draw.polygon([pt(a, b + 1, y), pt(a + 1, b + 1, y), pt(a + 1, b + 1, y + 1), pt(a, b + 1, y + 1)], fill=tuple((c * SHADE_SOUTH).astype(int)))
    return _png(img.crop(_content_box(img)))


def _content_box(img: Image.Image):
    """Bounding box of what differs from the background."""
    bg = Image.new("RGB", img.size, (235, 240, 245))
    return ImageChops.difference(img, bg).getbbox() or (0, 0, *img.size)


def top(idx: np.ndarray, rgb: np.ndarray, visible: np.ndarray, max_px: int = 768, marker=None) -> bytes:
    """Top view, north up, hill-shaded by height; `marker` (x, z) is a red dot."""
    sx, sy, sz = idx.shape
    vis = visible[idx]
    height = np.where(vis.any(axis=1), sy - 1 - np.argmax(vis[:, ::-1, :], axis=1), 0)
    cols = idx[np.arange(sx)[:, None], height, np.arange(sz)[None, :]]
    color = rgb[cols].astype(np.float32)
    color[~vis.any(axis=1)] = (40, 40, 60)

    # Light from the north-west: slopes facing it brighter.
    h = height.astype(np.float32)
    gx = np.gradient(h, axis=0) if sx > 1 else np.zeros_like(h)  # gradient needs 2 cells
    gz = np.gradient(h, axis=1) if sz > 1 else np.zeros_like(h)
    shade = np.clip(1.0 + 0.12 * (-gx + gz), 0.6, 1.3)
    color = np.clip(color * shade[..., None], 0, 255).astype(np.uint8)

    # Rows: north (large z) first; columns: west to east.
    img = Image.fromarray(color.transpose(1, 0, 2)[::-1], "RGB")
    scale = max(1, max_px // max(sx, sz))
    img = img.resize((sx * scale, sz * scale), Image.NEAREST)
    if marker is not None:
        mx, mz = marker
        cx, cy = (mx + 0.5) * scale, (sz - 1 - mz + 0.5) * scale
        r = max(3, scale // 2)
        ImageDraw.Draw(img).ellipse([cx - r, cy - r, cx + r, cy + r], fill=(230, 20, 20), outline=(255, 255, 255))
    return _png(img)
