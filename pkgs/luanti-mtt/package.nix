# luanti-mtt — integration-test framework for Luanti mods (mod `mtt`).
#
# Installed as `share/luanti/mods/mtt`. Inert by default: with `mtt_enable =
# true`, the server runs the tests of the mods listed in `mtt_filter`, then
# exits (0 = all passed). Test worlds only, never a live server.

{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  nix-update-script,
}:

stdenvNoCC.mkDerivation {
  pname = "luanti-mtt";
  version = "0-unstable-2026-12-07";

  # Upstream tags stopped at v1.0 (2022): ContentDB releases track `master`.
  src = fetchFromGitHub {
    owner = "BuckarooBanzay";
    repo = "mtt";
    rev = "e7d23f98b06b84817e975425a9030e1c5d86474d";
    hash = "sha256-eIYeFG3lswnS7NgOcSTanNR9l5pHiJfy4xyBkt5j1xI=";
  };

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/luanti/mods
    cp -r . $out/share/luanti/mods/mtt
    runHook postInstall
  '';

  passthru.updateScript = nix-update-script { extraArgs = [ "--version=branch" ]; };

  meta = {
    description = "Integration-test framework for Luanti mods";
    homepage = "https://github.com/BuckarooBanzay/mtt";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
    maintainers = [ ];
  };
}
