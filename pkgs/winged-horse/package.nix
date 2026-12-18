# winged-horse — Luanti mod `winged_horse`: a winged horse to ride (creatura).
#
# Installed as `share/luanti/mods/winged_horse`. The source lives here, not
# upstream; `model/build.py` regenerates its model and textures (Blender).

{ lib, stdenvNoCC }:

stdenvNoCC.mkDerivation {
  pname = "winged-horse";
  version = "0.1.0";

  src = ./winged_horse;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/luanti/mods
    cp -r . $out/share/luanti/mods/winged_horse
    runHook postInstall
  '';

  meta = {
    description = "Luanti mod: a winged horse to ride on the ground and in the air";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
    maintainers = [ ];
  };
}
