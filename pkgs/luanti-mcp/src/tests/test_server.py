import asyncio
import os
from types import SimpleNamespace

import pytest

os.environ["LUANTI_MCP_PLAYERS"] = "owner, Clemence"

from luanti_mcp import server  # noqa: E402
from mcp.server.mcpserver.exceptions import ToolError  # noqa: E402


def ctx(**headers):
    return SimpleNamespace(headers=headers)


def test_act_as_player_header_reaches_the_mod():
    async def run():
        server.act_as(ctx(**{"x-luanti-player": "Clemence"}))
        call = asyncio.create_task(server.bridge.call("state", timeout=1))
        cmd = await server.bridge.queue.get()
        server.bridge.pending[cmd["id"]].set_result({"ok": True, "data": {}})
        await call
        return cmd["player"]

    assert asyncio.run(run()) == "Clemence"


def test_act_as_default_and_refusal():
    server.act_as(ctx())
    assert server.player.get() is None
    with pytest.raises(ToolError):
        server.act_as(ctx(**{"x-luanti-player": "stranger"}))
