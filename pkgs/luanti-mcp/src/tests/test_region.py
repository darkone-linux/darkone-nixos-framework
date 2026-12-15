import numpy as np

from luanti_mcp import region, render


def test_wire_roundtrip_matches_mod_order():
    # Mod order: x fastest, then y, then z.
    enc = {"min": {"x": 1, "y": 2, "z": 3}, "max": {"x": 2, "y": 2, "z": 4}, "palette": ["air", "stone"], "rle": [1, 1, 0, 3, 0, 5]}
    idx, p2, palette, lo = region.decode(enc)
    assert lo.tolist() == [1, 2, 3] and idx.shape == (2, 1, 2)
    assert idx[0, 0, 0] == 1 and idx[1, 0, 0] == 0 and idx[0, 0, 1] == 0
    assert p2[0, 0, 0] == 0 and p2[1, 0, 1] == 5

    out = region.encode(idx - 1, p2, ["stone"], lo)  # air -> keep (-1)
    assert out["palette"] == ["", "stone"]
    assert out["rle"] == [1, 1, 0, 3, 0, 5]
    assert out["max"] == {"x": 2, "y": 2, "z": 4}


def test_chunks_skip_empty():
    idx = np.full((40, 8, 8), -1)
    idx[35, 0, 0] = 0
    found = list(region.chunks(idx, size=32))
    assert len(found) == 1 and found[0][0].tolist() == [32, 0, 0]


def test_surface_and_cavity():
    palette = ["air", "stone"]
    idx = np.ones((9, 9, 9), dtype=np.int32)
    idx[:, 7:, :] = 0  # open sky above y=6
    idx[2:5, 2:4, 2:6] = 0  # cave of 3*2*4 = 24 nodes
    solid = region.solid_mask(idx, palette, lambda n: {})
    assert (region.surface(solid) == 6).all()
    caves, label = region.cavities(idx, palette, solid, min_volume=10)
    assert len(caves) == 1 and caves[0]["volume"] == 24 and caves[0]["floor"] == "stone"
    assert label[3, 2, 3] == caves[0]["n"]


def test_renders_are_png():
    idx = np.zeros((6, 4, 5), dtype=np.int32)
    idx[:, 0, :] = 1
    idx[2, 1:3, 2] = 2
    rgb = np.array([[0, 0, 0], [90, 160, 60], [120, 120, 120]], dtype=np.uint8)
    visible = np.array([False, True, True])
    for png in (render.iso(idx, rgb, visible), render.top(idx, rgb, visible, marker=(2, 2))):
        assert png[:8] == b"\x89PNG\r\n\x1a\n"


def test_terrain_fit():
    solid = np.zeros((7, 6, 7), dtype=bool)
    solid[:, 0, :] = True  # flat ground at y=0
    solid[:, :4, 1] = True  # earth against the south face (z=1)
    written = np.zeros((3, 3, 3), dtype=bool)
    written[:, 0, :] = True  # floor at y=1 on the ground
    written[1, 2, 1] = True  # stacked over the floor: its column stays supported
    solid[2:5, 1:4, 2:5] |= written
    fit = region.terrain_fit(solid, written, np.array([2, 1, 2]), np.array([4, 3, 4]))
    assert fit["sides"]["south"] == 1.0 and fit["sides"]["north"] == 0.0
    assert fit["floating"] == 0 and fit["columns"] == 9 and fit["over"] == 0.0

    solid[:, 0, :] = False  # remove the ground: every column floats
    assert region.terrain_fit(solid, written, np.array([2, 1, 2]), np.array([4, 3, 4]))["floating"] == 9


def test_turn_box_clockwise():
    # Shower head against local +z: facing east puts its wall to the east.
    assert region.turn_box([-0.2, -0.4, -0.05, 0.2, 0.1, 0.5], 1).tolist() == [-0.05, -0.4, -0.2, 0.5, 0.1, 0.2]


def test_placement_issues():
    info = {
        "tub": {"paramtype2": "facedir", "box": [-0.5, -0.5, -0.5, 1.5, 0.3, 0.5]},
        "head": {"paramtype2": "facedir", "box": [-0.2, -0.4, -0.05, 0.2, 0.1, 0.5]},
        "pot": {"box": [-0.25, -0.5, -0.25, 0.25, 0.1, 0.25]},
        "torch": {"paramtype2": "wallmounted", "groups": {"attached_node": 1}},
        "sofa": {"paramtype2": "colorwallmounted"},  # lrfurn: rotation only
        "stair": {"paramtype2": "facedir", "box": [-0.5, -0.5, -0.5, 0.5, 0.5, 0.5], "groups": {"building_block": 1}},
    }.get
    palette = ["air", "stone", "tub", "head", "pot", "torch", "sofa", "stair"]
    after = np.zeros((6, 6, 6), dtype=np.int32)
    after[:, 0, :] = 1  # floor
    after[1, 1, 1], after[2, 1, 1] = 2, 4  # tub facing north spills east, onto the pot
    after[3, 3, 3] = 3  # shower head facing north: no wall at z=4
    after[4, 4, 4] = 4  # pot in the air
    after[5, 3, 0] = 5  # torch whose wall (param2 2: east) is outside the box
    cells = np.array([[1, 1, 1], [2, 1, 1], [3, 3, 3], [4, 4, 4], [5, 3, 0]])
    found, total = region.placement_issues(after, palette, cells, np.array([0, 0, 0, 0, 2]), info, np.zeros(3, dtype=int))
    text = "\n".join(found)
    assert total == 4, text
    assert "tub at [1, 1, 1] extends into [2, 1, 1], taken by pot" in text
    assert "head at [3, 3, 3] has no support: needs a block north" in text
    assert "pot at [4, 4, 4] has no support: needs a block down" in text
    assert "torch at [5, 3, 0] hangs on nothing: needs a block east" in text

    # Sofa on the floor, whatever its wallmounted param2 (2: east); stair eave in the air.
    after[0, 1, 5], after[0, 4, 5] = 6, 7
    assert region.placement_issues(after, palette, np.array([[0, 1, 5], [0, 4, 5]]), np.array([2, 0]), info, np.zeros(3, dtype=int))[1] == 0

    after[3, 3, 4] = 1  # the wall behind the shower head
    assert region.placement_issues(after, palette, cells[2:3], np.array([0]), info, np.zeros(3, dtype=int))[1] == 0


def test_terrain_relief():
    from luanti_mcp.plan import compile_plan

    op = {"terrain": [0, 0, 39, 29], "height": 20, "seed": 3, "cover": [["grass_tuft", 0.5]]}
    a = compile_plan({"origin": [0, 0, 0], "ops": [op]})
    b = compile_plan({"origin": [0, 0, 0], "ops": [op]})
    assert [len(layer.coords) for layer in a.layers] == [len(layer.coords) for layer in b.layers]  # Same seed, same relief
    lo, hi = a.bbox()
    assert hi[1] - lo[1] + 1 == 20 and "mcl_core:snowblock" in a.nodes() and "grass_tuft" in a.nodes()

    assert "widen the footprint" in a.notes[0]  # 20 high on 40 × 30: a needle
    massif = compile_plan({"origin": [0, 0, 0], "ops": [{"terrain": [0, 0, 99, 99], "height": 20}]})
    assert not massif.notes

    basin = compile_plan({"origin": [0, 0, 0], "ops": [{"terrain": [0, 0, 19, 19], "height": -5, "base": 10}]})
    assert basin.nodes() == {"air", "mcl_core:sand"} and basin.bbox()[0][1] == 5
