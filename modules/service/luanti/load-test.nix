# Luanti: build-time load test of every mod (headless server + `mtt`).

{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.darkone.service.luanti;

  # The server's mods plus `mtt`: `mtt_filter = none` runs no test, so mtt
  # only shuts the server down once every mod has loaded (exit 0).
  mods = pkgs.linkFarm "luanti-load-test-mods" (
    cfg.mods // { mtt = "${pkgs.luanti-mtt}/share/luanti/mods/mtt"; }
  );

  # Server settings: `secure.http_mods` or a mod setting can change what loads.
  # nixpkgs writes bools as "1"/"": Luanti reads "true"/"false" the same way.
  render = v: if builtins.isBool v then lib.boolToString v else toString v;
  conf = pkgs.writeText "luanti-load-test.conf" (
    lib.concatStrings (
      lib.mapAttrsToList (k: v: "${k} = ${render v}\n") (
        config.services.minetest-server.config
        // {
          mtt_enable = true;
          mtt_filter = "none";

          # Runtime-only: written in `world/mapserver.json` at first start (luanti-map).
          "mapserver.key" = "load-test";
        }
      )
    )
  );

  # Throwaway world: `dummy` backends keep no map; the build sandbox owns the port.
  loadTest = pkgs.runCommand "luanti-load-test" { } ''
    export HOME=$TMPDIR LUANTI_GAME_PATH=${pkgs.mineclonia}/share/luanti/games
    mkdir world
    ln -s ${mods} world/worldmods
    printf '%s\n' "gameid = mineclonia" "backend = dummy" "player_backend = dummy" \
      "auth_backend = sqlite3" "mod_storage_backend = sqlite3" > world/world.mt
    if ! timeout 600 ${lib.getExe' pkgs.luanti "luantiserver"} --quiet \
      --config ${conf} --world world --logfile load.log; then
      grep -E "[A-Za-z]+Error:" load.log | head -20 >&2 || true
      echo "Luanti: a mod fails to load (darkone.service.luanti.loadTest = false skips this check)" >&2
      exit 1
    fi
    touch $out
  '';
in
{
  options.darkone.service.luanti.loadTest = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Build-time check: a headless server loads every mod, else the host build fails";
  };

  config = lib.mkIf (cfg.enable && cfg.loadTest) { system.checks = [ loadTest ]; };
}
