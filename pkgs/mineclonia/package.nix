# mineclonia — Luanti game, a Minecraft-like survival sandbox.
#
# Installed as `share/luanti/games/mineclonia`: point `LUANTI_GAME_PATH` at
# `share/luanti/games` and the server finds it by its `gameid`. Clients need
# nothing: the server streams the game's media on connection.

{
  lib,
  stdenvNoCC,
  fetchFromGitea,
  imagemagick,
  nix-update-script,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "mineclonia";
  version = "0.124.1";

  src = fetchFromGitea {
    domain = "codeberg.org";
    owner = "mineclonia";
    repo = "mineclonia";
    tag = finalAttrs.version;
    hash = "sha256-ur4LhJ92rk5JQa1PzpGY/5cKCjayLUIh5M64ONtsAGo=";
  };

  nativeBuildInputs = [ imagemagick ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/luanti/games
    cp -r . $out/share/luanti/games/mineclonia

    # Sign font maps ï/Ï to `_ie`/`_ie_`, glyphs absent upstream: clients log
    # "Could not load image". Drawn as dotless i + the diaeresis of ë/Ë.
    t=$out/share/luanti/games/mineclonia/mods/ITEMS/mcl_signs/textures
    for g in "_ie _i_dotless _ee" "_ie_ _i_ _ee_"; do
      set -- $g
      [ -e $t/$1.png ] || magick $t/$2.png \( $t/$3.png -crop 5x3+0+0 +repage \) \
        -composite -strip -define png:exclude-chunks=date,time $t/$1.png
    done

    runHook postInstall
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Minecraft-like survival sandbox game for Luanti";
    homepage = "https://codeberg.org/mineclonia/mineclonia";

    # Code GPL-3.0+, media CC BY-SA 4.0 / CC BY 4.0 (`LEGAL.md`).
    license = with lib.licenses; [
      gpl3Plus
      cc-by-sa-40
      cc-by-40
    ];
    platforms = lib.platforms.all;
    maintainers = [ ];
  };
})
