import json
import re
from pathlib import Path

import numpy as np
import pytest

import luanti_mcp
from luanti_mcp.plan import PlanError, compile_plan, param2, rasterize


def points(plan):
    return {tuple(p) for layer in compile_plan(plan).layers for p in layer.coords}


def test_box_variants():
    full = points({"origin": [0, 0, 0], "ops": [{"box": [0, 0, 0, 2, 2, 2], "node": "a"}]})
    hollow = points({"origin": [0, 0, 0], "ops": [{"box": [0, 0, 0, 2, 2, 2], "node": "a", "hollow": True}]})
    walls = points({"origin": [0, 0, 0], "ops": [{"box": [0, 0, 0, 2, 2, 2], "node": "a", "walls": True}]})
    assert len(full) == 27
    assert len(hollow) == 26 and (1, 1, 1) not in hollow
    assert len(walls) == 24 and (1, 0, 1) not in walls and (1, 2, 1) not in walls


def test_origin_rotate_clockwise():
    # North (+z) becomes east (+x) after a quarter turn.
    p = points({"origin": [10, 5, 10], "rotate": 90, "ops": [{"set": [[0, 0, 3]], "node": "a"}]})
    assert p == {(13, 5, 10)}


def test_component_rotate_mirror_and_facing():
    plan = {
        "origin": [0, 0, 0],
        "components": {"stair": [{"set": [[1, 0, 0]], "node": "s", "facing": "east"}]},
        "ops": [{"use": "stair", "at": [[0, 0, 0]], "mirror": "x"}, {"use": "stair", "at": [0, 0, 0], "rotate": 90}],
    }
    layers = compile_plan(plan).layers
    assert layers[0].coords.tolist() == [[-1, 0, 0]] and layers[0].facing.tolist() == [-1, 0, 0]
    assert layers[1].coords.tolist() == [[0, 0, -1]] and layers[1].facing.tolist() == [0, 0, -1]


def test_repeat_clip_cylinder_sphere_line():
    p = points({"origin": [0, 0, 0], "ops": [{"set": [[0, 0, 0]], "node": "a", "repeat": [3, 1, 1, 0]}]})
    assert p == {(0, 0, 0), (1, 1, 0), (2, 2, 0)}
    dome = points({"origin": [0, 0, 0], "ops": [{"sphere": [0, 0, 0, 4], "node": "a", "hollow": True, "clip": [-9, 0, -9, 9, 9, 9]}]})
    assert min(y for _, y, _ in dome) == 0 and (0, 4, 0) in dome
    ring = points({"origin": [0, 0, 0], "ops": [{"cylinder": [0, 0, 0, 3, 2], "node": "a", "hollow": True}]})
    assert (0, 0, 0) not in ring and (3, 1, 0) in ring and {y for _, y, _ in ring} == {0, 1}
    vault = points({"origin": [0, 0, 0], "ops": [{"cylinder": [0, 0, 0, 2, 5], "axis": "z", "node": "a"}]})
    assert {z for _, _, z in vault} == set(range(5))
    assert points({"origin": [0, 0, 0], "ops": [{"line": [0, 0, 0, 4, 2, 0], "node": "a"}]}) >= {(0, 0, 0), (4, 2, 0)}


@pytest.mark.parametrize(
    "plan, message",
    [
        ({"ops": []}, "origin"),
        ({"origin": [0, 0, 0], "ops": [{"box": [0, 0, 0, 1, 1], "node": "a"}]}, "box"),
        ({"origin": [0, 0, 0], "ops": [{"box": [0, 0, 0, 1, 1, 1]}]}, "node"),
        ({"origin": [0, 0, 0], "ops": [{"use": "x"}]}, "unknown component"),
        ({"origin": [0, 0, 0], "components": {"x": [{"use": "x"}]}, "ops": [{"use": "x"}]}, "nested"),
        ({"origin": [0, 0, 0], "ops": [{"box": [0, 0, 0, 1, 1, 1], "node": "a", "facing": "up-ish"}]}, "facing"),
        ({"origin": [0, 0, 0], "ops": [{"box": [0, 0, 0, 2000, 2000, 2000], "node": "a"}]}, "too large"),
    ],
)
def test_errors(plan, message):
    with pytest.raises(PlanError, match=message):
        compile_plan(plan)


def test_param2():
    north, east = np.array([0, 0, 1]), np.array([1, 0, 0])
    assert param2("facedir", north, False) == 0
    assert param2("facedir", east, False) == 1
    assert param2("facedir", east, True) == 23  # Mineclonia upside-down remap
    assert param2("4dir", -east, False) == 3
    assert param2("wallmounted", np.array([0, -1, 0]), False) == 1
    assert param2("none", north, False) == 0


def test_rasterize_order_and_only():
    plan = {
        "origin": [0, 0, 0],
        "ops": [
            {"box": [0, 0, 0, 1, 0, 0], "node": "stone"},
            {"set": [[1, 0, 0]], "node": "glass"},
            {"box": [0, 1, 0, 1, 1, 0], "node": "dirt", "only": "air"},
        ],
    }
    compiled = compile_plan(plan)
    lo, hi = compiled.bbox()
    world = (np.array([[[0], [1]], [[0], [0]]]), ["air", "sand"])  # [x, y, z]: sand at (0, 1, 0)
    idx, _ = rasterize(compiled, lo, hi, ["dirt", "glass", "stone"], lambda n: {}, world=world)
    assert idx[:, :, 0].tolist() == [[2, -1], [1, 0]]


def test_guide_example_compiles():
    guide = (Path(luanti_mcp.__file__).parent / "guide.txt").read_text()  # Installed package data
    example = json.loads(re.search(r"```json\n(.*?)```", guide, re.S).group(1))
    compiled = compile_plan(example)
    assert "mcl_doors:door_oak_b_1" in compiled.nodes()


def test_top_view_one_node_wide():
    from luanti_mcp import render

    rgb, visible = np.array([[0, 0, 0], [90, 90, 90]], dtype=np.uint8), np.array([False, True])
    assert render.top(np.ones((1, 2, 1), dtype=np.int32), rgb, visible)[:4] == b"\x89PNG"
