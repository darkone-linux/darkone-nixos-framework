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
# "interact, shout, fast"` (new accounts only). Also: `name` (admin player),
# `motd`.
# :::
#
# :::note[Mods]
# `mods` maps a mod (or modpack) directory name to its source tree, always
# loaded through `world/worldmods`. Mineclonia mods only: Minetest Game ones
# (`default:*`) fail to load.
#
# Default set: `areas`, `mcl_cozy`, `mcl_decor`, `x_farming`,
# `discovery_maps`, `everness`. A mod of the same name replaces a default one;
# `lib.mkForce` on `mods` replaces the whole set.
#
# ```nix
# darkone.service.luanti.mods.leads = pkgs.fetchzip {
#   url = "https://cdn.content.luanti.org/uploads/<file>.zip"; # ContentDB release
#   hash = "sha256-…";
# };
# ```
# :::
#
# World: `/var/lib/minetest/world`, covered by the `restic` system snapshot.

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
          default_privs = lib.mkDefault "interact, shout, fast"; # New accounts only; `fly` left out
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

    #------------------------------------------------------------------------
    # Default mods
    #------------------------------------------------------------------------

    # ContentDB releases; each comment ends with `<author>, <version>`, package
    # `<author>/<attribute>`. Update: new release URL + hash
    # (`nix-prefetch-url --unpack`). `mkDefault`: a same-name mod replaces one.
    (lib.mkIf cfg.enable {
      darkone.service.luanti.mods = lib.mapAttrs (_: lib.mkDefault) {

        # Build protection (/protect) — ShadowNinja, 2026-07-30
        areas = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/5fd8d24be6.zip";
          hash = "sha256-psGuOGzUhaiA7D+/xMGR6moF+LmQQ5CsBm23bGIvzdA=";
        };

        # Furniture and decorations (needs mcl_cozy) — EmoryNB, 2.0_01
        mcl_decor = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/e75cbf5ef7.zip";
          hash = "sha256-QU45D9LRaZ2CpFWijY7OfsghovneMguzf2PZcQpfv9E=";
        };

        # Sit and lie down (/sit, /lay) — EmoryNB, 3.3.1
        mcl_cozy = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/4140e25f4b.zip";
          hash = "sha256-Cq8HMSOCavF0AGOZf9ZD0VXKQdR2/b+F/+8OlQNNGo0=";
        };

        # Harvest and replant in one click — erlehmann, 2023-09-10
        # mcl_quick_harvest_replant = pkgs.fetchzip {
        #   url = "https://cdn.content.luanti.org/uploads/90251a2992.zip";
        #   hash = "sha256-VugVgUsCHclA4l7btZR05UCEqPCUUpIsDC0KAvEV9nM=";
        # };

        # Extended farming: crops, bees, fishing — SaKeL, 4.3.6
        x_farming = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/11546800d0.zip";
          stripRoot = false; # Archive without a root directory
          hash = "sha256-SGvLrqS1qDCAN+hwm8sN/DYdyTEI+fELyEWYautun74=";
        };

        # Leads to move animals around — SilverSandstone, 0.4.0
        # leads = pkgs.fetchzip {
        #   url = "https://cdn.content.luanti.org/uploads/4a97f0585a.zip";
        #   hash = "sha256-H+dlg1ZAUSy6MWyjF3uhZsShu4Go6qzNiruetnyJ4Ms=";
        # };

        # Backpacks — MatthiasZM96, 1.0
        # mcl_backpack = pkgs.fetchzip {
        #   url = "https://cdn.content.luanti.org/uploads/99e08e623f.zip";
        #   hash = "sha256-mMRVaCOZRn5NOaGsVpbcQkiCGhAqJB/CCX5+sOQl780=";
        # };

        # Full-screen map, filled while exploring — TomCon, 1.0.1
        discovery_maps = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/ed32f9da6c.zip";
          hash = "sha256-qEanOy4DWRNxur4X19+XHYJFGyFD7AHwL3xRbBSvdjI=";
        };

        # Sound subtitles (accessibility) — SilverSandstone, 0.4.1
        # subtitles = pkgs.fetchzip {
        #   url = "https://cdn.content.luanti.org/uploads/163a895008.zip";
        #   hash = "sha256-xTNPCSMVZN2YurVQzct10g8hjRUggSRSXWnoT6AEsUQ=";
        # };

        # New biomes, in still unexplored areas — SaKeL, 3.4.8
        # Patched, two infinite recursions under Mineclonia 0.124 (server crash):
        # - walls: compat aims at `_0`..`_21`, now aliases, and re-places the
        #   node forever; delegated to the native `update_wall`;
        # - biome without `_mcl_palette_index`: sugar cane (nil param2) loops.
        everness = pkgs.applyPatches {
          name = "everness";
          src = pkgs.fetchzip {
            url = "https://cdn.content.luanti.org/uploads/86b30e742e.zip";
            stripRoot = false; # Archive without a root directory
            hash = "sha256-wkVs9adjgt2v/9YbJo1vkHVn7q6QuwTqAaMEoyWbt9s=";
          };
          postPatch = ''
            substituteInPlace mod_support_mcl.lua --replace-fail \
              'if itemname:find("_") or not orig_update_wall then' \
              'if not orig_update_wall then'
            cat >> init.lua <<'EOF'
            if core.global_exists("mcl_core") then
              local get_index = mcl_core.get_grass_palette_index
              mcl_core.get_grass_palette_index = function(pos) return get_index(pos) or 0 end
            end
            EOF
          '';
        };
      };
    })
  ];
}
