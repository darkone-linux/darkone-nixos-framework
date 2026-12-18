# Luanti game server, Mineclonia in creative peaceful mode, for the zone and the tailnet.
#
# :::note[Activation]
# Declare `services: luanti:` on one host of the zone (`config.yaml`). Players
# join `luanti.<zone domain>` from Luanti's *Join Game* tab, on the UDP port
# `dnfConfig.network.ports.luanti` (30200). Clients need no game installed:
# the server streams it on connection.
# :::
#
# :::caution[Personal devices on the tailnet]
# The headscale policy opens only HTTPS to them: add a `policy.extraAcls` rule
# on the HCS, e.g. `dst = [ "<host>:30200" ]` for `autogroup:member`.
# :::
#
# :::tip[Peaceful by default]
# `mcl_difficulty = peaceful`: no hostile mobs, no hunger, fast regeneration.
# Override with `services.minetest-server.config.mcl_difficulty`. A
# `/difficulty` chat command stores a per-world value that wins over it.
# :::
#
# :::caution[Not port 30000]
# Luanti's default port sits inside the LiveKit media range (30000-30100).
# :::
#
# :::tip[Creative, damage, server settings]
# Plain `services.minetest-server.config` keys, read at every start. Defaults:
# `creative_mode = true`, `enable_damage = false`, `default_privs =
# "interact, shout, fast, home, tp, warp_user"`. Also: `name` (admin player),
# `motd`. `default_privs` covers new accounts only: `/privman` grants older ones.
# :::
#
# :::tip[Shared world]
# Defaults: `areas.self_protection = true` (`/protect`, 4 areas of 64×128×64
# per player), `enable_fire = false`, `mcl_explosions_griefing = false`,
# `enable_rollback_recording = true` (`/rollback`), `mcl_signs_editable =
# true`, `mcl_playersSleepingPercentage = 50`.
# :::
#
# :::note[Mods]
# `mods` maps a mod (or modpack) directory name to its source tree, always
# loaded through `world/worldmods`. Mineclonia or game-agnostic mods only:
# Minetest Game ones (`default:*`) fail to load.
#
# Default set, by category, in `luanti/mods.nix`: building and decoration,
# exploration and ambience, transport, shared life, administration, animals and
# farming, automation. A mod of the same name replaces a default one;
# `lib.mkForce` on `mods` replaces the set.
#
# ```nix
# darkone.service.luanti.mods.mymod = pkgs.fetchzip {
#   url = "https://cdn.content.luanti.org/uploads/<file>.zip"; # ContentDB release
#   hash = "sha256-…";
# };
# ```
# :::
#
# :::caution[Load test at build time]
# Building the host starts a headless server with every mod and `mtt`
# (`pkgs.luanti-mtt`), about 10 s: a mod failing to load fails the build,
# before any deploy. `loadTest = false` skips it.
# :::
#
# World: `/var/lib/minetest/world`, covered by the `restic` system snapshot.
#
# Live web map of the world: the [`luanti-map`](/ref/modules/service/luanti-map/) service.

{
  lib,
  pkgs,
  dnfLib,
  dnfConfig,
  config,
  host,
  zone,
  ...
}:
let
  cfg = config.darkone.service.luanti;
  port = dnfConfig.network.ports.luanti;
  inherit (config.services.minetest-server) world;

  # Built even without mods: a former link then loads nothing.
  worldmods = pkgs.linkFarm "luanti-worldmods" cfg.mods;

  # Mods allowed to reach HTTP, one per companion service of this host.
  httpMods =
    lib.optional config.darkone.service.luanti-map.enable "mapserver"
    ++ lib.optional config.darkone.service.luanti-mcp.enable "claude_bridge";
in
{
  options = {
    darkone.service.luanti.enable = lib.mkEnableOption "Luanti game server (Mineclonia, creative, peaceful)";
    darkone.service.luanti.mods = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      description = "Mods always loaded, by directory name; each value is the mod's source tree";
    };
  };

  config = lib.mkMerge [

    #------------------------------------------------------------------------
    # DNF Service configuration
    #------------------------------------------------------------------------

    {
      darkone.system.services.service.luanti = {
        displayOnHomepage = false;
        proxy.enable = false;
      };
    }

    #------------------------------------------------------------------------
    # Luanti server
    #------------------------------------------------------------------------

    (lib.mkIf cfg.enable {
      darkone.system.services = dnfLib.enableBlock "luanti";

      services.minetest-server = {
        enable = true;
        inherit port;
        gameId = "mineclonia";
        world = "/var/lib/minetest/world";
        config = {
          mcl_difficulty = lib.mkDefault "peaceful";
          creative_mode = lib.mkDefault true;
          enable_damage = lib.mkDefault false;
          default_privs = lib.mkDefault "interact, shout, fast, home, tp, warp_user"; # New accounts only; `fly` left out

          # Shared world: players protect their own land, fire and TNT spare
          # builds, `/rollback` undoes one player's changes.
          "areas.self_protection" = lib.mkDefault true;
          enable_fire = lib.mkDefault false;
          mcl_explosions_griefing = lib.mkDefault false;
          enable_rollback_recording = lib.mkDefault true;
          mcl_signs_editable = lib.mkDefault true;
          mcl_playersSleepingPercentage = lib.mkDefault 50;
          "secure.http_mods" = lib.mkIf (httpMods != [ ]) (lib.mkDefault (lib.concatStringsSep "," httpMods));
        };
      };

      # Luanti ships no game: `pkgs.mineclonia` provides it.
      systemd.services.minetest-server.environment.LUANTI_GAME_PATH =
        "${pkgs.mineclonia}/share/luanti/games";

      # `worldmods/` is the only mod dir loaded without `load_mod_*` keys in
      # `world.mt` (server state). `ln -T` fails on a hand-made directory
      # rather than replacing it; without `mods`, such a directory is kept.
      systemd.services.minetest-server.preStart = ''
        ${pkgs.coreutils}/bin/mkdir -p ${world}
        if [ -L ${world}/worldmods ] || ${lib.boolToString (cfg.mods != { })}; then
          ${pkgs.coreutils}/bin/ln -sfnT ${worldmods} ${world}/worldmods
        fi
      '';

      # UDP, not reverse-proxied: open on the gateway too. Tailnet peers reach
      # a gateway's LAN address through `tailscale0`, a LAN host through the
      # gateway's subnet route.
      networking.firewall = lib.mkMerge [
        (lib.setAttrByPath (dnfLib.getInternalInterfaceFwPath host zone) { allowedUDPPorts = [ port ]; })
        (lib.mkIf (dnfLib.isGateway host zone) {
          interfaces.${dnfLib.constants.vpnInterface}.allowedUDPPorts = [ port ];
        })
      ];
    })
  ];
}
