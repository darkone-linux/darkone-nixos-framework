# luanti-mcp — MCP server letting Claude act on a Luanti world, and its mod.
#
# Two parts, one source tree (`src/`):
# - `luanti-mcp` (Python): MCP tools, plan interpreter, renders, undo journal
#   index, the owner's lessons;
# - `claude_bridge` (Lua mod, `$out/share/luanti/mods/claude_bridge`): the only
#   part writing to the world, long-polling the bridge.
#
# Service and documentation: `darkone.service.luanti-mcp`.

{ lib, python3Packages }:

python3Packages.buildPythonApplication {
  pname = "luanti-mcp";
  version = "0.1.0";
  pyproject = true;

  src = ./src;

  build-system = [ python3Packages.setuptools ];

  dependencies = [
    python3Packages.mcp
    python3Packages.numpy
    python3Packages.pillow
    python3Packages.uvicorn
  ];

  nativeCheckInputs = [ python3Packages.pytestCheckHook ];

  postInstall = ''
    mkdir -p $out/share/luanti/mods
    cp -r claude_bridge $out/share/luanti/mods/
  '';

  meta = {
    description = "MCP server letting Claude act on a Luanti world (claude_bridge mod included)";
    license = lib.licenses.gpl3Plus;
    mainProgram = "luanti-mcp";
    platforms = lib.platforms.linux;
  };
}
