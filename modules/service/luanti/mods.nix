# Luanti: default mods, ContentDB releases. Doc: `../luanti.nix` header.

{
  lib,
  pkgs,
  config,
  ...
}:
{

  # Each comment ends with `<author>, <version>`, package `<author>/<attribute>`.
  # Update: new release URL + hash (`nix-prefetch-url --unpack`). `mkDefault`:
  # a same-name mod replaces one.
  config = lib.mkIf config.darkone.service.luanti.enable {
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
  };
}
