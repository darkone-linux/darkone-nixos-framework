"""Node catalog exported by the mod (`claude/nodes.json`): search and colours."""

from __future__ import annotations

import hashlib
import json
import re
from pathlib import Path

import numpy as np
from mcp.server.mcpserver.exceptions import ToolError
from PIL import Image

INVISIBLE = {"airlike"}
TEXTURE = re.compile(r"[\w.\-]+\.png")


class Catalog:
    def __init__(self, data_dir: Path):
        self.path = data_dir / "nodes.json"
        self.colors_path = data_dir / "colors.json"
        self.mtime = 0.0
        self.nodes: dict[str, dict] = {}
        self.mods: dict[str, str] = {}
        self.colors: dict[str, list[int] | None] = {}

    def load(self) -> None:
        """(Re)reads the export when the server rewrote it (start-up)."""
        try:
            mtime = self.path.stat().st_mtime
        except FileNotFoundError:
            raise ToolError("no node catalog yet: start the Luanti server with claude_bridge") from None
        if mtime == self.mtime:
            return
        data = json.loads(self.path.read_text())
        self.nodes = {n["name"]: n for n in data["nodes"]}
        self.nodes.setdefault("air", {"name": "air", "drawtype": "airlike"})
        self.mods = data.get("mods") or {}
        self.mtime = mtime
        self.colors = self._colors()

    def info(self, name: str) -> dict | None:
        return self.nodes.get(name)

    def search(self, query: str, limit: int = 20) -> list[dict]:
        """Nodes matching every word of `query` in name, descriptions or groups."""
        words = [w for w in query.lower().split() if w]
        hits = []
        for n in self.nodes.values():
            groups = n.get("groups") or {}
            if groups.get("not_in_creative_inventory"):
                continue
            hay = " ".join([n["name"], n.get("desc") or "", " ".join(groups)]).lower()
            if all(w in hay for w in words):
                # Exact words in the name first, then shorter names (base blocks).
                score = sum(w in n["name"] for w in words) * 100 - len(n["name"])
                hits.append((score, n))
        hits.sort(key=lambda h: -h[0])
        return [n for _, n in hits[:limit]]

    #--------------------------------------------------------------------------
    # Colours: average of the first tile, cached next to the export
    #--------------------------------------------------------------------------

    def _colors(self) -> dict:
        if self.colors_path.exists() and self.colors_path.stat().st_mtime >= self.mtime:
            return json.loads(self.colors_path.read_text())
        files = {}
        for path in self.mods.values():
            for f in Path(path).rglob("*.png"):
                files.setdefault(f.name, f)
        colors = {}
        for name, n in self.nodes.items():
            colors[name] = None if n.get("drawtype") in INVISIBLE else self._color(n, files)
        self.colors_path.write_text(json.dumps(colors))
        return colors

    @staticmethod
    def _average(path: Path) -> np.ndarray | None:
        try:
            rgba = np.asarray(Image.open(path).convert("RGBA"), dtype=np.float32).reshape(-1, 4)
        except OSError:
            return None
        opaque = rgba[rgba[:, 3] > 128]
        return opaque[:, :3].mean(axis=0) if len(opaque) else None

    def _color(self, node: dict, files: dict) -> list[int]:
        m = TEXTURE.search(node.get("tile") or "")
        rgb = self._average(files[m.group()]) if m and m.group() in files else None
        if rgb is None:
            # Unknown texture: a stable colour per name keeps renders readable.
            h = hashlib.sha1(node["name"].encode()).digest()
            return [int(h[0]), int(h[1]), int(h[2])]

        # Greyscale tiles tinted by a palette (Mineclonia grass, leaves, water):
        # multiply by the palette's average colour.
        pal = TEXTURE.search(node.get("palette") or "")
        if pal and pal.group() in files and np.ptp(rgb) < 40:
            tint = self._average(files[pal.group()])
            if tint is not None:
                rgb = rgb * tint / 255
        return [int(v) for v in rgb]

    def color_table(self, palette: list[str]) -> tuple[np.ndarray, np.ndarray]:
        """(rgb (P, 3) uint8, visible (P,) bool) for a box palette."""
        rgb = np.zeros((len(palette), 3), dtype=np.uint8)
        visible = np.zeros(len(palette), dtype=bool)
        for i, name in enumerate(palette):
            c = self.colors.get(name)
            if c is not None and name not in ("air", "ignore"):
                rgb[i], visible[i] = c, True
        return rgb, visible
