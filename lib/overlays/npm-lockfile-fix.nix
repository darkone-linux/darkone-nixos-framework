# Overlay: skip the .dist-info version check of `npm-lockfile-fix`.
#
# Temporary: v0.1.1 ships `pyproject.toml` at 0.1.0, so the nixpkgs metadata
# check fails the build; uncached, it blocks `drawio` (npm build) on every
# host with `enableProductivity`. Registered in `config/workarounds.nix`.

_final: prev: {
  npm-lockfile-fix = prev.npm-lockfile-fix.overrideAttrs { dontCheckPythonMetadata = true; };
}
