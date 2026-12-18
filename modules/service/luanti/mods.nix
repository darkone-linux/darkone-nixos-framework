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

      #----------------------------------------------------------------------
      # Building and decoration
      #----------------------------------------------------------------------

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

      # Bathroom, kitchen, living room, lighting, doors, fences — mt-mods, 2026-02-15
      # Dropped, Mineclonia has them or they break there: item frames, beds
      # (call MTG `beds:bed`, no sleep), cobweb, 3D overrides of MTG nodes.
      homedecor_modpack = pkgs.applyPatches {
        name = "homedecor_modpack";
        src = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/239ef3e3e4.zip";
          hash = "sha256-oI2eArrFEbIaE1auG4qBEqvsb63/hqM8phcQwOlwgC0=";
        };
        postPatch = "rm -r itemframes homedecor_bedroom homedecor_cobweb homedecor_3d_extras";
      };

      # Piano, gramophone, grandfather clock, globe, drawers — wsor4035, 2026-01-12
      interior_decor = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/1dbe5c096c.zip";
        hash = "sha256-+75Lbsyy1EkALBcloe/W0BDfrMRQ8mWXHg45BOuGDzQ=";
      };

      # Mass editing: copy, fill, replace (`worldedit` priv) — sfan5, 2026-09-05
      # `worldedit_gui` dropped: needs sfinv or Unified Inventory, absent from
      # Mineclonia (load error); chat commands remain.
      worldedit = pkgs.applyPatches {
        name = "worldedit";
        src = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/a784796b67.zip";
          hash = "sha256-D+72KOsCj9iIL/xL4YR7DNQSpKzuuk+s3la8p0m8dYI=";
        };
        postPatch = "rm -r worldedit_gui";
      };

      # Wand placing a whole face of blocks at once — rstcxk, 1.5.0
      builders_wand = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/8f6a543773.zip";
        hash = "sha256-R/IqW5fVGqqHyuJndO52PiSqoTiuB5BMmI74sxHsOyI=";
      };

      # 3D ladders in many materials — Linuxdirk, 2026-09-05
      ladders_3d = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/348c84da10.zip";
        hash = "sha256-xNePVQr6kiDqVR1Bou3XR8/5B/BWdjvBZbN2AtqLya8=";
      };

      # Chimneys — Frederik, 1.4
      chimney = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/efe5db216b.zip";
        hash = "sha256-ZRqjeNUrrDGOoy45DqKZUtcDBqjF1C3bBRXhaTwCgoI=";
      };

      # Flower beds where flowers grow — ZenonSeth, 2.1.1
      flowerbeds = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/47e5b65e0e.zip";
        hash = "sha256-bt7je1hPDQE1Qr3c8Pze1Pxe+2elpQsK8zlBG+zhkqw=";
      };

      # Tuff decorative variants — ems111, 2.0.261127
      vl_tuff_extras = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/89b493d855.zip";
        hash = "sha256-VzJ3484VuE2U6UkbuptHqHpjhcGLQx3duMHPisy9vIQ=";
      };

      # Hollow logs and stems — dougsouza26, 1.1.0.1
      jds_hollow_logs = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/687f1e0c85.zip";
        hash = "sha256-Tqv3wsvdZiICuV+GCdGJllSMek7FHf5ST8HOgNm81PI=";
      };

      # Armor stand holding a weapon and a shield — nandology, The axe change
      armor_stand_arms = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/bbc5e88a76.zip";
        hash = "sha256-DHX093tIV2MPS6OvpdNGvGlQgwOc8vaLD5OJPVN+8bY=";
      };

      # Altar, bell, candles, pews, stained glass — SFENCE, 2.0.4
      # Wood cross: Minetest Game pine texture, absent from Mineclonia (client
      # "Could not load image"); oak planks instead.
      church = pkgs.applyPatches {
        name = "church";
        src = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/258dd9730b.zip";
          hash = "sha256-gEbKeL92fJ/gbacGdgvd2QsDj6LRHu8C3ZNOiK1g/1U=";
        };
        postPatch = ''
          substituteInPlace church_cross/init.lua \
            --replace-fail "'default_pine_wood.png" "'default_wood.png"
        '';
      };

      #----------------------------------------------------------------------
      # Exploration and ambience
      #----------------------------------------------------------------------

      # Full-screen map, filled while exploring — TomCon, 1.0.1
      discovery_maps = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/ed32f9da6c.zip";
        hash = "sha256-qEanOy4DWRNxur4X19+XHYJFGyFD7AHwL3xRbBSvdjI=";
      };

      # Sound subtitles (accessibility) — SilverSandstone, 0.4.1
      subtitles = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/163a895008.zip";
        hash = "sha256-xTNPCSMVZN2YurVQzct10g8hjRUggSRSXWnoT6AEsUQ=";
      };

      # Shows the name of the block or creature in sight — cjgray24, 1.1.1
      # Icon: cut at the first `^` keeps the `(` of a grouped texture, e.g.
      # `((default_acacia_wood.png` (client "unbalanced parentheses"); dropped.
      eye_spy = pkgs.applyPatches {
        name = "eye_spy";
        src = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/57e7056c47.zip";
          hash = "sha256-A6wRPBFhYixfUqZaaSkB66o0IG5bVxOfdlqPQL4a0TI=";
        };
        postPatch = ''
          substituteInPlace functions.lua --replace-fail \
            'return tex:sub(1, pos - 1)' \
            'return (tex:sub(1, pos - 1):gsub("^%(+", ""))'
        '';
      };

      # Ambient sounds by biome — n0RE5, v1.2.1
      ambient_sounds = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/169ec3b836.zip";
        hash = "sha256-Wm4ddwBbeLcIsfYcWNupc6o2+F4e4kuI/JyWAYvWtEY=";
      };

      # Particle waterfalls and lavafalls — Just_Visiting, 2026-12-02
      falls = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/ee2f356edf.zip";
        hash = "sha256-kiS6S5KRHsmuriiBmj8ZOT1NoHfADLgsAfjLkjJ9zfo=";
      };

      # Extra structures, in still unexplored areas — mt-mods, 1.5.0
      mcl_extra_structures = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/e00041be5b.zip";
        hash = "sha256-XBnvR/FrcjqKx0ULQMuUYm/PooYJi09SgCkew+5PT64=";
      };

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

      #----------------------------------------------------------------------
      # Transport
      #----------------------------------------------------------------------

      # Cars, buggy, motorcycle, scooter — apercy, 0.74
      automobiles_pck = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/fc944c216f.zip";
        hash = "sha256-RXnbrJ59nCWxAq+1dGzq9Uar5BgClJnuUIOEo014Up4=";
      };

      # Steampunk blimp, several passengers — apercy, 0.60
      steampunk_blimp = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/62aefece71.zip";
        hash = "sha256-XgV8hMhVLr56TtUimBv4NQUL+d3RKXLyinXueaSbzcc=";
      };

      # Super Cub airplane — apercy, 0.64a
      supercub = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/4cddc94cd5.zip";
        hash = "sha256-4HUlgUP07Vp0NxFvtvEAQauCPz+Pfcro7PdY4Gn6hh4=";
      };

      # Hydroplane (needs supercub) — apercy, 0.63a
      hidroplane = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/8507fff0e5.zip";
        hash = "sha256-wvqzE+Uw7PATZ2nCfM6Vx8m7lhRSmw3bSu0ubyErHI8=";
      };

      # Portals teleporting between linked places — Mish7913, 1.0.6
      # Achievement icon: `portal_icon` is a local of `init.lua` defined after
      # `utils/achievements.lua` loads (nil, "undeclared global"); its value inlined.
      warp_portal = pkgs.applyPatches {
        name = "warp_portal";
        src = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/b44163f1b0.zip";
          hash = "sha256-nmBb9uOFjYfP147nReq1z7wDopI0/162ZQJh7xNFDuk=";
        };
        postPatch = ''
          substituteInPlace utils/achievements.lua \
            --replace-fail 'icon = portal_icon,' 'icon = "mcl_portal.png",'
        '';
      };

      # Escalators on stairs — ronrob-lu, 2026-07-27
      escalator = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/d5f769c047.zip";
        hash = "sha256-/e2xrmg9sdDenTLur5RNNhhWgs8mYxOKLtWCX6tVpBM=";
      };

      # Railways: tracks, signals, interlocking, ATC (no trains) — orwell, v2.10.0
      # Players need `train_operator`, `track_builder`, `railway_operator`.
      advtrains = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/a285f8b36a.zip";
        hash = "sha256-1RQTF/Xx2/dQTAtQ38hPTXAIdbAxPeML8JsZozS9rak=";
      };

      # Steam, subway, Japanese and industrial trains (advtrains) — orwell, at_2.7.0
      basic_trains = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/384512c299.zip";
        hash = "sha256-LLX2rZfL5SowyWJdu274ru0woYvtba0Oa9muFMTqUto=";
      };

      #----------------------------------------------------------------------
      # Shared life
      #----------------------------------------------------------------------

      # Build protection (/protect) — ShadowNinja, 2026-07-30
      areas = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/5fd8d24be6.zip";
        hash = "sha256-psGuOGzUhaiA7D+/xMGR6moF+LmQQ5CsBm23bGIvzdA=";
      };

      # Tool protecting an area in two clicks — rangeTonic, 2026.01.28
      areas_helper_tools = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/4d9f0a90d4.zip";
        hash = "sha256-XJJ9Lx5l7UblBTm0p2LsIFTm7mwjCUJrMB6eshEGsmI=";
      };

      # /sethome, /home (`home` priv) — Luanti, 2026-07-14
      sethome = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/ea474c7701.zip";
        hash = "sha256-i4pxn5tSbjhVCZLDu/iZ6tjFtdJSkri/frRc1srb4tc=";
      };

      # /tpr: teleport to a player who accepts (`tp` priv) — Traxie21, 2025-03-23
      tpr = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/ef8c524e5d.zip";
        hash = "sha256-61dYQ3QqwnljGre5XivVozBCeaOd2UZOBeVbAGk8zF0=";
      };

      # /warp to admin-set places, warpstones (`warp_user` priv) — sofar, 2021-02-17
      warps = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/e2822de1b7.zip";
        hash = "sha256-KO4BA3bjuVIQaD1djp8hLW0l0mDWOU4Nd4Jk6NL95s8=";
      };

      #----------------------------------------------------------------------
      # Administration
      #----------------------------------------------------------------------

      # /privman: privileges GUI, offline players too — Impulse, 2026-08-18
      priviledges_manager = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/af960ff025.zip";
        hash = "sha256-vzzv/HH3OzxocMhuvi6kne96CFnX1Eq547EPN9Na82g=";
      };

      #----------------------------------------------------------------------
      # Animals and farming
      #----------------------------------------------------------------------

      # Extended farming: crops, bees, fishing — SaKeL, 4.3.6
      x_farming = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/11546800d0.zip";
        stripRoot = false; # Archive without a root directory
        hash = "sha256-SGvLrqS1qDCAN+hwm8sN/DYdyTEI+fELyEWYautun74=";
      };

      # Harvest and replant in one click — erlehmann, 2023-09-10
      # mcl_quick_harvest_replant = pkgs.fetchzip {
      #   url = "https://cdn.content.luanti.org/uploads/90251a2992.zip";
      #   hash = "sha256-VugVgUsCHclA4l7btZR05UCEqPCUUpIsDC0KAvEV9nM=";
      # };

      # Leads to move animals around — SilverSandstone, 0.4.0
      leads = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/4a97f0585a.zip";
        hash = "sha256-H+dlg1ZAUSy6MWyjF3uhZsShu4Go6qzNiruetnyJ4Ms=";
      };

      # Copper golem to build, sorts items into chests — nandology, 2026-07-28
      copper_golem = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/4d010c220f.zip";
        hash = "sha256-MGrUvoimVrggH4QyLZsxPE4cWRdE7yS4Itu/ZP/1UG8=";
      };

      # Crystals and a little pet that grows — Psyco, 2026-03-26
      uwu = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/2fd07d2342.zip";
        hash = "sha256-IVbjQxBwMOnqXEPgSCoEE70a3j+cuIxgHNAkbStt2fQ=";
      };

      # Winged horse to ride and fly (needs creatura) — DNF `pkgs/winged-horse`, 0.1.0
      winged_horse = "${pkgs.winged-horse}/share/luanti/mods/winged_horse";

      # Fire and ice dragons, wyverns, to tame and ride (needs creatura) — ElCeejo, 2.0.6
      # Patched, Mineclonia crashes (upstream #35, #52): `default:*` items and
      # `mcl_core` loaded after it; ice dragon `turn_rate`; spawn eggs
      # re-registered from their own table (refused by Luanti 5.18).
      # Eggs hatch in 30 s, not 1000 s.
      draconis = pkgs.applyPatches {
        name = "draconis";
        src = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/b2f3d9f0d3.zip";
          hash = "sha256-Zk4aLgJH1GtIXdHQo2gl64KGuO+cW9ij9RXlVx4faSc=";
        };
        postPatch = ''
          sed -i \
            -e 's/"default:steel_ingot"/"mcl_core:iron_ingot"/g' \
            -e 's/"default:steelblock"/"mcl_core:ironblock"/g' \
            -e 's/"default:goldblock"/"mcl_core:goldblock"/g' \
            -e 's/"default:ice"/"mcl_core:ice"/g' \
            -e 's/"default:furnace"/"mcl_furnaces:furnace"/g' \
            *.lua

          # Fails the build on a new `default:*` item in a future release.
          if grep -rn --include='*.lua' '"default:' .; then exit 1; fi
          substituteInPlace mod.conf --replace-fail \
            'optional_depends = default,' 'optional_depends = default, mcl_core,'
          substituteInPlace mobs/ice_dragon.lua --replace-fail \
            'damage = 20,' 'damage = 20, turn_rate = 2,'
          for element in fire ice; do
            substituteInPlace mobs/''${element}_dragon.lua --replace-fail \
              "minetest.register_craftitem(\"draconis:spawn_''${element}_dragon\", spawn_egg_def)" \
              "minetest.override_item(\"draconis:spawn_''${element}_dragon\", { on_place = spawn_egg_def.on_place })"
          done
          substituteInPlace craftitems.lua --replace-fail 'progress >= 1000' 'progress >= 30'

          # Luanti: `set_string(key, nil)` deprecated, to become an error.
          find . -name '*.lua' -exec sed -i -E 's/:set_string\(("[a-z_]+"), nil\)/:set_string(\1, "")/g' {} +
          if grep -rnE --include='*.lua' 'set_string\([^)]*, nil\)' .; then exit 1; fi
        '';
      };

      # Backpacks — MatthiasZM96, 1.0
      # mcl_backpack = pkgs.fetchzip {
      #   url = "https://cdn.content.luanti.org/uploads/99e08e623f.zip";
      #   hash = "sha256-mMRVaCOZRn5NOaGsVpbcQkiCGhAqJB/CCX5+sOQl780=";
      # };

      #----------------------------------------------------------------------
      # Automation
      #----------------------------------------------------------------------

      # Item transport, networked storage, signals — ZenonSeth, 2.0.14
      logistica = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/db43f05790.zip";
        hash = "sha256-hlb/fYlcNvyLwrUMoFM7p+qIhTZ4hPZDzjk3uEmQqYc=";
      };

      #----------------------------------------------------------------------
      # Libraries
      #----------------------------------------------------------------------

      # Formspec layout library (builders_wand) — luk3yx, 2026-03-03
      flow = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/4e4deed926.zip";
        hash = "sha256-3MIhtVE30DflYWeFQR2wuYvkoUYN2UNXVeBkFrdWCVI=";
      };

      # Aircraft library (blimp, airplanes) — apercy, 0.97
      airutils = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/cc6062d99e.zip";
        hash = "sha256-aK98dcDyhcMQh3LAqSh76R5fGqcD/XQuZP97rV5FgR4=";
      };

      # Mob API (draconis) — ElCeejo, 0.2.10
      # Patched: `despawn_after` ignores `owner`, a tamed jungle wyvern vanishes
      # after 2000 s active. `owner` is read through `recall`: on activation,
      # the `_despawn` check runs before the mob's own `activate_func`.
      creatura = pkgs.applyPatches {
        name = "creatura";
        src = pkgs.fetchzip {
          url = "https://cdn.content.luanti.org/uploads/73b01eb441.zip";
          hash = "sha256-JRnVfZaupzPUB3DQOtCyYZ2O6e/0WGi61/XVdkUbGqw=";
        };
        postPatch = ''
          substituteInPlace mob_meta.lua \
            --replace-fail 'self._despawn = self:recall("_despawn") or nil' \
              'self._despawn = not self:recall("owner") and self:recall("_despawn") or nil' \
            --replace-fail 'if self.despawn_after then' \
              'if self.despawn_after and not self:recall("owner") then'
        '';
      };

      # Formspec parser (flow) — luk3yx, 2024-08-08
      formspec_ast = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/aaac2755e3.zip";
        hash = "sha256-8D0pq+FHI5R5rXH2UQKHDbX1rfFhWVYTqlFcSA3TZSc=";
      };

      # Game-agnostic sounds and materials (homedecor) — mt-mods, 2026-09-07
      xcompat = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/bee528c1a8.zip";
        hash = "sha256-DcNTeTiD2mK6H1jgglNxOBK6wxBuSGObbv6TKhqSltU=";
      };

      # 256-colour dyes and airbrush (homedecor) — mt-mods, 2026-08-23
      unifieddyes = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/33e8a6eb0c.zip";
        hash = "sha256-z4ul6gXm7cskoMwG/yErYkxWrNgvRQWEnnttBoDrmXk=";
      };

      # Wire, plastic, chains, steel bars (homedecor) — mt-mods, 2026-09-17
      basic_materials = pkgs.fetchzip {
        url = "https://cdn.content.luanti.org/uploads/e8828a3290.zip";
        hash = "sha256-ABZeTp2fFtIhpvKvdacA+veBpQsV+vu6U8y/rSiBTPk=";
      };
    };
  };
}
