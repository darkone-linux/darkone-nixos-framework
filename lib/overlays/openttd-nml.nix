# Overlay: skip the .dist-info name check of `openttd-nml`.
#
# Temporary: the pinned nixpkgs names it `openttd-nml` while the project
# metadata says `nml` (fixed upstream, renamed `nml`); the check fails the
# build of `openttd`. Registered in `config/workarounds.nix`.

_final: prev: { openttd-nml = prev.openttd-nml.overrideAttrs { dontCheckPythonMetadata = true; }; }
