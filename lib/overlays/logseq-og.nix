# Overlay: build `logseq-og` with Node 24.
#
# Temporary: under Node 26 `electron-forge package` exits 0 without writing
# `static/out` (event loop drains while extracting `electron.zip`), so
# `installPhase` finds nothing to copy. Registered in `config/workarounds.nix`.

_final: prev: { logseq-og = prev.logseq-og.override { nodejs-slim = prev.nodejs-slim_24; }; }
