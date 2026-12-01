# Home profile for advanced users (computer scientists, developers, admins).
#
# :::note[SSH keys from Vaultwarden]
# `enableVaultwardenSsh` turns `rbw` into the SSH agent: private keys stay in
# the user's vault (end-to-end encrypted), never in clear on disk nor in sops.
# The user runs `rbw unlock` once per session.
# :::
#
# :::note[Local network folder]
# A nix-admin on the admin host gets a "Local network" folder in the app grid
# (`advanced/network-folder.nix`): DNF Doc, Onboarding (the welcome page) and
# Network Sources (a terminal in `/etc/nixos`). Added once per user, at login.
# :::
#
# :::note[~/src outside GNOME search]
# GNOME hosts: `~/src/.trackerignore` keeps project sources out of LocalSearch.
# Git repos elsewhere in the home stay indexed.
# :::
#
# :::note[One clipboard in the terminal]
# Ghostty, tmux, zellij and vim share CLIPBOARD (GNOME's Ctrl+C / Ctrl+V):
# selecting copies; middle-click, right-click and Ctrl+V paste. PRIMARY is
# never pasted. Shift + mouse bypasses an app that grabs the mouse.
# :::

{
  lib,
  pkgs,
  pkgs-stable,
  dnfLib,
  config,
  osConfig,
  network,
  hosts,
  zone,
  users,
  inputs,
  ...
}:

let
  cfg = config.darkone.home.advanced;
  graphic = osConfig.darkone.graphic.gnome.enable;
  hasRestic = osConfig.darkone.service.restic.enable;

  # Nix administrator host (additional tools)
  onAdminHost = osConfig.darkone.admin.nix.enable;

  # Package groups also pulled by `enableDnfDeveloper`. Fleet tools: generator,
  # secrets, deployment and doc toolchain, on the admin host only.
  fleetTools = (onAdminHost && cfg.enableNixAdmin) || cfg.enableDnfDeveloper;
  essentialsOrDnfDev = cfg.enableEssentials || cfg.enableDnfDeveloper;
  nixAdminOrDnfDev = cfg.enableNixAdmin || cfg.enableDnfDeveloper;

  # Terminal of every technical profile: first favorite of the dash
  # (modules/graphic/gnome.nix), Ctrl+Alt+T (home/profiles/minimal).
  offerGhostty = graphic;

  # Effective state: a host without OpenGL 4.3 opts out with
  # `programs.ghostty.enable = false`, GNOME Console takes over.
  hasGhostty = config.programs.ghostty.enable;

  # Ghostty, zellij, tmux
  termBgColor = "#0F0F0F";
  termFgColor = "#F0F0F0";
  termAccentColor = "#57e389";
  termDimColor = "#666666";

  # Zellij theme: one emphasis palette shared by every UI component.
  zellijTheme =
    let
      green = termAccentColor;
      cyan = "#4ff1fd";
      magenta = "#c061cb";
      orange = "#f58b11";
      component = base: background: {
        inherit base background;
        emphasis_0 = orange;
        emphasis_1 = cyan;
        emphasis_2 = green;
        emphasis_3 = magenta;
      };
    in
    {
      inherit
        green
        cyan
        magenta
        orange
        ;
      fg = termFgColor;
      bg = termBgColor;
      black = termBgColor;
      red = "#ed333b";
      yellow = "#f8e45c";
      blue = "#5ca2f8";
      white = "#ffffff";
      text_unselected = component termFgColor termBgColor;
      text_selected = component termBgColor green;
      ribbon_unselected = component termBgColor termFgColor;
      ribbon_selected = component termBgColor green;
      frame_unselected = component termDimColor termBgColor;
      frame_selected = component green termBgColor;
    };

  # colmena `main` branch (flake input), ahead of nixpkgs
  inherit (inputs.colmena.packages.${pkgs.stdenv.hostPlatform.system}) colmena;

  # Built against the system Nix: another minor breaks `fleet-update` on a
  # consumer repository holding a git submodule (`dnf/lib/nix-tools.nix`).
  nixEvalJobs = dnfLib.pickForNix {
    candidates = [
      pkgs.nix-eval-jobs
      pkgs-stable.nix-eval-jobs
    ];
    nix = osConfig.nix.package;
  };

  # Extraction of current user from host configuration
  user = users.${config.home.username};
  userEmail = user.email or "${config.home.username}@${network.domain}";

  # Vaultwarden SSH agent (rbw). Resolved from `network`/`hosts` only, never
  # from an option.
  vaultwardenUrl = dnfLib.serviceHref {
    name = "vaultwarden";
    inherit network hosts;
    preferZone = zone.name;
  };
  rbwSocket = "\${XDG_RUNTIME_DIR}/rbw/ssh-agent-socket";

  # `programs.difftastic.git` stays off: HM asserts it exclusive with
  # `programs.delta.enableGitIntegration`. One command for difftool + aliases.
  difft = "${lib.getExe config.programs.difftastic.package} --tab-width=8";
in
{
  options = {
    darkone.home.advanced.enable = lib.mkEnableOption "Enable advanced user features";
    darkone.home.advanced.enableTools = lib.mkEnableOption "Various tools for advanced users";
    darkone.home.advanced.enablePhoneTools = lib.mkEnableOption "Smartphone tools (scrcpy)";
    darkone.home.advanced.enableAdmin = lib.mkEnableOption "Enable administrator features (network, os tools)";
    darkone.home.advanced.enableNixAdmin = lib.mkEnableOption "Enable nix administration features";
    darkone.home.advanced.enableDnfDeveloper = lib.mkEnableOption "Enable all tools for DNF Codev Developer";
    darkone.home.advanced.enableDeveloper = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable tools for developer";
    };
    darkone.home.advanced.enableVscode = lib.mkEnableOption ''
      VS Code. Opt-in: ~0.3 GiB to download, Zed is the default editor
    '';
    darkone.home.advanced.enableSlidev = lib.mkEnableOption ''
      Slidev presentations (`slidev-cli`, plus its VS Code extension when
      `enableVscode`). Opt-in: ~0.4 GiB to download
    '';
    darkone.home.advanced.enableEssentials = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Frequently used tools";
    };
    darkone.home.advanced.enableVaultwardenSsh = lib.mkEnableOption ''
      SSH agent backed by the user's Vaultwarden vault (rbw). Do not enable on
      a host reached with `ssh -A`: the local agent would mask the forwarded one
    '';
  };

  config = lib.mkIf cfg.enable {

    assertions = [
      {
        assertion = !cfg.enableVaultwardenSsh || vaultwardenUrl != null;
        message = "darkone.home.advanced.enableVaultwardenSsh requires a vaultwarden service in etc/config.yaml.";
      }
    ];

    #============================================================================
    # ENVIRONMENT
    #============================================================================

    home.sessionVariables = {

      # Infra age key: restricted, outside the repository.
      SOPS_AGE_KEY_FILE = "/etc/sops/age/infra.key";

      # Man pages through bat, only when it is installed
      MANPAGER = lib.mkIf config.programs.bat.enable "sh -c 'col -bx | bat -l man -p'";
      MANROFFOPT = lib.mkIf config.programs.bat.enable "-c";
      TERMINAL = lib.mkIf hasGhostty "ghostty";

      # ssh-add and `ssh-keygen -Y sign` (git SSH signing) read the variable
      # only; ssh itself also gets `IdentityAgent` below.
      SSH_AUTH_SOCK = lib.mkIf cfg.enableVaultwardenSsh rbwSocket;
    };

    # Personal binaries in PATH (~/.local/bin: minimal profile)
    home.sessionPath = [ "$HOME/bin" ];

    # Project sources stay out of GNOME search: LocalSearch skips a folder
    # holding a `.trackerignore` (modules/graphic/gnome.nix indexes the home).
    home.file."src/.trackerignore" = lib.mkIf graphic {
      text = "# Keeps ~/src out of LocalSearch (GNOME file search)\n";
    };

    #============================================================================
    # PACKAGES
    #============================================================================

    home.packages = with pkgs; [
      (lib.mkIf fleetTools age)
      (lib.mkIf fleetTools astro-language-server) # astro-ls: doc/ (Astro/Starlight) LSP
      (lib.mkIf fleetTools bun) # `just fleet-update` from src/dnf-fleet-update (codev)
      (lib.mkIf fleetTools cargo)
      (lib.mkIf fleetTools colmena)
      (lib.mkIf fleetTools d2) # doc diagrams
      (lib.mkIf fleetTools deadnix)
      (lib.mkIf fleetTools gcc) # Rust generator build
      (lib.mkIf fleetTools just)
      (lib.mkIf fleetTools nixEvalJobs)
      (lib.mkIf fleetTools nix-output-monitor) # nom (nom develop, nom build, xxx |& nom)
      (lib.mkIf fleetTools nix-unit)
      (lib.mkIf fleetTools nixfmt)
      (lib.mkIf fleetTools rustc)
      (lib.mkIf fleetTools sops)
      (lib.mkIf fleetTools ssh-to-age)
      (lib.mkIf fleetTools statix)
      (lib.mkIf fleetTools treefmt)
      (lib.mkIf essentialsOrDnfDev git-cliff) # `just bump` / `just release` changelog
      (lib.mkIf essentialsOrDnfDev jq) # dnf-fleet-update release recipes
      (lib.mkIf essentialsOrDnfDev nodejs_24) # vim CoC, doc/ toolchain (Astro/Starlight build)
      (lib.mkIf essentialsOrDnfDev rsync)
      (lib.mkIf essentialsOrDnfDev wipe)
      (lib.mkIf nixAdminOrDnfDev mkpasswd)
      (lib.mkIf nixAdminOrDnfDev yq-go)
      (lib.mkIf (graphic && cfg.enableVscode) vscode) # TODO: module
      (lib.mkIf (graphic && cfg.enableVscode && cfg.enableSlidev) vscode-extensions.antfu.slidev)
      (lib.mkIf (graphic && cfg.enableAdmin) gparted)
      (lib.mkIf (graphic && cfg.enableNixAdmin) dconf-editor) # GSettings editor
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableAdmin) impression) # Create bootable drives
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableAdmin) sysprof) # System-wide profiler
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableDeveloper) commit) # Commit message editor
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableDeveloper) eyedropper) # Pick and format colors
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableDeveloper) forge-sparks) # Get Git forges notifications
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableDeveloper) lorem) # Generate placeholder text
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableDeveloper) sqlitebrowser)
      (lib.mkIf (graphic && cfg.enableTools && cfg.enableNixAdmin) bustle) # Graphical D-Bus message analyser and profiler
      #(lib.mkIf (graphic && cfg.enableTools) apostrophe) # Python 3.12 dependencies fail to build
      (lib.mkIf (graphic && cfg.enableTools) collision) # Check hashes for your files
      (lib.mkIf (graphic && cfg.enableTools) gnome-connections) # VNC / RDP Client
      (lib.mkIf (graphic && cfg.enableTools) gnome-logs)
      (lib.mkIf (graphic && cfg.enableTools) meld) # Diff tool
      (lib.mkIf (graphic && cfg.enableTools) resources) # Monitor your system resources and processes
      (lib.mkIf (graphic && cfg.enableTools) textpieces) # Swiss knife of text processing
      (lib.mkIf (hasRestic && cfg.enableAdmin) restic) # Already in nixos configuration...
      (lib.mkIf (hasRestic && cfg.enableAdmin) restic-browser)
      (lib.mkIf (onAdminHost && cfg.enableNixAdmin) hugo) # TODO: deprecated
      (lib.mkIf cfg.enableAdmin bridge-utils)
      (lib.mkIf cfg.enableAdmin ccrypt)
      (lib.mkIf cfg.enableAdmin dig)
      (lib.mkIf cfg.enableAdmin dos2unix)
      (lib.mkIf cfg.enableAdmin gnupg)
      (lib.mkIf cfg.enableAdmin inetutils)
      (lib.mkIf cfg.enableAdmin iptraf-ng)
      (lib.mkIf cfg.enableAdmin iw)
      (lib.mkIf cfg.enableAdmin libargon2) # argon2
      (lib.mkIf cfg.enableAdmin lsof)
      (lib.mkIf cfg.enableAdmin nettools)
      (lib.mkIf cfg.enableAdmin nmap)
      (lib.mkIf cfg.enableAdmin ntp)
      (lib.mkIf cfg.enableAdmin ntpstat)
      (lib.mkIf cfg.enableAdmin openssl_legacy) # openssl (+ legacy provider)
      (lib.mkIf cfg.enableAdmin pciutils) # lspci pcilmr setpci
      (lib.mkIf cfg.enableAdmin pinentry-curses)
      (lib.mkIf cfg.enableAdmin psmisc) # killall, pstree, pslog, fuser...
      (lib.mkIf cfg.enableAdmin rmlint)
      (lib.mkIf cfg.enableAdmin smartmontools) # smartctl: disk health and power state
      (lib.mkIf cfg.enableAdmin strace)
      (lib.mkIf cfg.enableAdmin tcpdump)
      (lib.mkIf cfg.enableAdmin usbutils) # lsusb usb-devices usbhid-dump
      (lib.mkIf cfg.enableAdmin wirelesstools) # ifrename iwconfig iwevent iwgetid iwlist iwpriv iwspy
      (lib.mkIf cfg.enableSlidev slidev-cli)
      (lib.mkIf cfg.enableDnfDeveloper cargo-audit) # generator (rust)
      (lib.mkIf cfg.enableDnfDeveloper clippy) # generator (rust)
      (lib.mkIf cfg.enableDnfDeveloper git)
      (lib.mkIf cfg.enableDnfDeveloper nix-update) # `just pkg-update <name>`
      (lib.mkIf (cfg.enableDnfDeveloper && !cfg.enableAdmin) openssl) # NOTE: enableAdmin = openssl_legacy
      (lib.mkIf cfg.enableDnfDeveloper pkg-config) # generator (rust)
      (lib.mkIf cfg.enableDnfDeveloper python3) # HMAC helper of configure-alert-bot.sh
      (lib.mkIf cfg.enableDnfDeveloper rust-analyzer) # generator
      (lib.mkIf cfg.enableDnfDeveloper rustfmt) # generator
      (lib.mkIf cfg.enableDnfDeveloper zsh)
      (lib.mkIf cfg.enableEssentials cpufetch)
      (lib.mkIf cfg.enableEssentials duf)
      (lib.mkIf cfg.enableEssentials gawk)
      (lib.mkIf cfg.enableEssentials htop)
      (lib.mkIf cfg.enableEssentials less)
      (lib.mkIf cfg.enableEssentials microfetch)
      (lib.mkIf cfg.enableEssentials rename)
      (lib.mkIf cfg.enableEssentials rename-simple) # dnf/pkgs, not in nixpkgs
      (lib.mkIf cfg.enableEssentials tree)
      (lib.mkIf cfg.enableEssentials unzip)
      (lib.mkIf cfg.enableEssentials wget)
      (lib.mkIf cfg.enableEssentials zip)
      (lib.mkIf cfg.enableNixAdmin wakeonlan)
      (lib.mkIf cfg.enablePhoneTools qtscrcpy) # Smartphone VNC
      (lib.mkIf cfg.enablePhoneTools scrcpy)
      (lib.mkIf cfg.enableTools fastfetch)
      (lib.mkIf cfg.enableTools presenterm)
      (lib.mkIf cfg.enableTools pv)
      (lib.mkIf cfg.enableTools yt-dlp)
      (lib.mkIf graphic wl-clipboard) # Wayland clipboard tools
    ];

    #============================================================================
    # FEATURES
    #============================================================================

    programs.fzf = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;
      enableZshIntegration = true;
      defaultCommand = "rg --files --hidden";
      defaultOptions = [
        "--no-mouse"
        "--info=inline-right"
      ];
    };

    # z command to replace cd
    programs.zoxide = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;
      enableZshIntegration = true;
    };

    # ls alternative
    programs.eza = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;
      enableZshIntegration = false;
    };

    # cat alternative + man pages
    programs.bat.enable = lib.mkDefault cfg.enableEssentials;

    # rg command -> recursive grep
    programs.ripgrep.enable = lib.mkDefault cfg.enableEssentials;

    # Custom btop
    programs.btop = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;
      settings = {
        proc_per_core = true;
        update_ms = 1000;
        theme_background = false;
      };
    };

    # Zed editor
    programs.zed-editor = lib.mkIf graphic {
      enable = lib.mkDefault true;

      # https://zed.dev/extensions
      # https://github.com/zed-industries/extensions/tree/main/extensions
      extensions = [
        "astro"
        "basher"
        "catppuccin"
        "catppuccin-icons"
        "csv"
        "dockerfile"
        "emmet"
        "env"
        "git-firefly"
        "html"
        "justfile"
        "lilypond"
        "lua"
        "make"
        "markdown-oxide"
        "nix"
        "php"
        "ruby"
        "sql"
        "toml"
        "xml"
      ];

      # Zed options -> json config
      userSettings = {

        node = {
          path = lib.getExe pkgs.nodejs;
          npm_path = lib.getExe' pkgs.nodejs "npm";
        };

        hour_format = "hour24";
        auto_update = false;
        terminal = {
          alternate_scroll = "off";
          blinking = "off";
          copy_on_select = false;
          dock = "bottom";
          detect_venv = {
            on = {
              directories = [
                ".env"
                "env"
                ".venv"
                "venv"
              ];
              activate_script = "default";
            };
          };
          font_family = "JetBrainsMono Nerd Font Mono";
          font_features = null;
          font_size = 16;
          line_height = "comfortable";
          option_as_meta = false;
          button = false;
          shell = "system";
          toolbar = {
            title = true;
          };
          working_directory = "current_project_directory";
        };

        lsp = {
          rust-analyzer = {
            binary = {
              path_lookup = true;
            };
          };
          nix = {
            binary = {
              path_lookup = true;
            };
          };
        };

        # direnv environments (flake.nix included) through the shell hook
        load_direnv = "shell_hook";
        base_keymap = "VSCode";
        theme = {
          mode = "system";
          light = "One Light";
          dark = "One Dark";
        };
        ui_font_size = 16;
        buffer_font_size = 16;
      };
    };

    # Terminal file manager
    programs.yazi = lib.mkIf cfg.enableTools {
      enable = lib.mkDefault true;
      enableZshIntegration = true;
      shellWrapperName = "y";
    };

    # Terminal multiplexer, tuned for TUI agents (claude code, opencode).
    #
    # :::tip[Copy to the outside with a plain mouse selection]
    # `set-clipboard on` + `copy-pipe-and-cancel` on drag end: a selection is
    # copied through OSC 52, so the host clipboard is fed by the terminal
    # emulator itself — works identically over ssh, no wl-copy needed.
    # :::
    programs.tmux = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;

      # `vi` copy-mode, and 0ms escape so Esc is not swallowed by the agents.
      keyMode = "vi";
      escapeTime = 0;
      mouse = true;
      historyLimit = 100000;
      terminal = "tmux-256color";
      baseIndex = 1;

      extraConfig = ''
        # Agents redraw on focus and emit OSC sequences (progress, clipboard,
        # images): passthrough keeps them reaching the outer terminal.
        set -g focus-events on
        set -g allow-passthrough on

        # Clipboard (OSC 52) and hyperlinks (OSC 8), announced to the outer terminal.
        set -s set-clipboard on
        set -as terminal-features ",*:clipboard:RGB:usstyle:hyperlinks"

        # CSI u: claude code and opencode need Shift+Enter / Ctrl+Enter to be
        # distinguishable from a plain Return.
        set -s extended-keys on
        set -as terminal-features ",*:extkeys"

        # Drag = select + copy + leave copy-mode, mouse-only workflow.
        bind -T copy-mode-vi MouseDragEnd1Pane send -X copy-pipe-and-cancel
        bind -T copy-mode MouseDragEnd1Pane send -X copy-pipe-and-cancel

        # Double/triple click copy word/line without entering copy-mode by hand.
        bind -T copy-mode-vi DoubleClick1Pane send -X select-word \; send -X copy-pipe-and-cancel
        bind -T copy-mode-vi TripleClick1Pane send -X select-line \; send -X copy-pipe-and-cancel

        # Middle-click pastes the system clipboard, not tmux's own buffer (graphic
        # host; headless: tmux default). An app that grabs the mouse keeps the
        # click. `; true`: a failed paste (image, empty) would open view-mode.
        ${lib.optionalString graphic ''
          bind -n MouseDown2Pane select-pane -t = \; if -F "#{||:#{pane_in_mode},#{mouse_any_flag}}" { send -M } { run -b "${pkgs.wl-clipboard}/bin/wl-paste -n -t text 2>/dev/null | tmux load-buffer -b clipboard - 2>/dev/null && tmux paste-buffer -p -d -b clipboard -t '#{pane_id}'; true" }
        ''}

        # Splits and new windows inherit the current directory.
        bind '"' split-window -c "#{pane_current_path}"
        bind % split-window -h -c "#{pane_current_path}"
        bind c new-window -c "#{pane_current_path}"

        # Discreet status bar, dark background matching ghostty/zellij.
        set -g status-style "bg=${termBgColor},fg=${termFgColor}"
        set -g status-left "#[fg=${termAccentColor}] #S "
        set -g status-right "#[fg=${termDimColor}]#h "
        set -g window-status-current-style "fg=${termBgColor},bg=${termAccentColor}"
        set -g pane-active-border-style "fg=${termAccentColor}"
        set -g pane-border-style "fg=${termDimColor}"
      '';
    };

    # Zellij
    programs.zellij = lib.mkIf cfg.enableTools {
      enable = lib.mkDefault true;
      settings = {
        copy_on_select = true;
        selection_style = "invert";

        # CLIPBOARD, the one ghostty pastes: `primary` is never pasted.
        copy_clipboard = "system";
        show_release_notes = false;
        ui = {
          pane_frames = {
            rounded_corners = true;
          };
        };
        themes.soft_dark = zellijTheme;
        theme = "soft_dark";
      };
    };

    # Ghostty terminal emulator
    programs.ghostty = lib.mkIf offerGhostty {
      enable = lib.mkDefault true;
      enableZshIntegration = true;

      # https://ghostty.org/docs/config/reference
      settings = {
        theme = "Adwaita Dark";
        background = termBgColor;
        selection-foreground = "#00bceb";
        selection-background = "#1f4675";
        font-size = 14;
        window-padding-x = 6;
        window-padding-y = 6;

        # One clipboard: CLIPBOARD, pasted by middle-click, right-click and
        # Ctrl+V. `both` also feeds PRIMARY, for a middle-click in a browser.
        copy-on-select = "both";
        middle-click-action = "clipboard-paste";

        # Not the context menu: opening it copies the word under the pointer,
        # so its "Paste" pastes that word.
        right-click-action = "paste";

        # Shift + mouse always reaches ghostty, even in an app that grabs the
        # mouse (tmux, vim, htop): `never` ignores their XTSHIFTESCAPE.
        mouse-shift-capture = "never";

        keybind = [

          # `performable:` passes Ctrl+V to the app when the clipboard holds
          # no text: an image reaches it (claude code reads it itself).
          "performable:ctrl+v=paste_from_clipboard"

          # Default pastes PRIMARY.
          "shift+insert=paste_from_clipboard"
        ];

        # No urgency hint: GNOME keeps it as a dock badge that only accumulates.
        # Bells are silenced in modules/graphic/gnome.nix too.
        bell-features = "no-attention";

        # A running instance would ignore `--working-directory` (Nautilus script).
        gtk-single-instance = false;

        # `ssh` wrapper: installs `xterm-ghostty` on the remote host (`tic`),
        # else falls back to `xterm-256color`. Unlisted features keep defaults.
        shell-integration-features = "ssh-env,ssh-terminfo";
      };
    };

    # "Open in Ghostty" Nautilus script: GNOME 50 Nautilus no longer loads
    # nautilus-python, so nautilus-open-any-terminal never shows up. Target:
    # the selected item ($1), else the viewed folder; a file gives its folder.
    xdg.dataFile = lib.mkIf hasGhostty {
      "nautilus/scripts/Open in Ghostty" = {
        executable = true;

        # Configured package, not `pkgs.ghostty`: keeps a host's GL wrapper.
        text = ''
          #!/usr/bin/env bash
          dir="''${1:-}"
          if [ -z "$dir" ]; then
            uri="''${NAUTILUS_SCRIPT_CURRENT_URI:-}"
            dir="''${uri#file://}"
            dir="$(printf '%b' "''${dir//%/\\x}")"
          fi

          [ -d "$dir" ] || dir="$(dirname "$dir")"
          [ -d "$dir" ] || dir="$HOME"
          exec ${lib.getExe config.programs.ghostty.package} --working-directory="$dir"
        '';
      };
    };

    #============================================================================
    # GIT
    #============================================================================

    # Full featured git
    programs.git = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;
      settings = {
        user = {
          inherit (user) name;
          email = userEmail;
        };
        alias = {
          amend = "!git add . && git commit --amend --no-edit";
          pf = "!git push --force";

          # Structural diffs on demand; delta stays the default pager.
          dft = "difftool";
          dfts = "difftool --staged";
          ddiff = "-c 'diff.external=${difft}' diff";
          dlog = "-c 'diff.external=${difft}' log -p --ext-diff";
          dshow = "-c 'diff.external=${difft}' show --ext-diff";

          # Too wide for tmux panes as a default.
          dsbs = "-c delta.side-by-side=true diff";
        };
        core = {
          editor = "vim";
          whitespace = "fix,-indent-with-non-tab,trailing-space,cr-at-eol";
        };
        diff = {
          tool = "difftastic";
          algorithm = "histogram";
          colorMoved = "default";
          colorMovedWS = "allow-indentation-change";
        };
        difftool = {
          prompt = false;
          difftastic.cmd = ''${difft} "$LOCAL" "$REMOTE"'';
        };
        pager.difftool = true;
        pager.grep = lib.getExe config.programs.delta.package;
        merge.conflictStyle = "zdiff3";
        web.browser = "firefox";
        push.default = "tracking";
        push.autoSetupRemote = true;
        pull.rebase = false;
        init.defaultBranch = "main";
        color.ui = true;
      };
      ignores = [
        "*~"
        "*.swp"
        ".vscode"
        ".idea"
      ];

      # No default format since HM 25.05
      signing.format = "ssh";
    };

    # Syntax-highlighting pager for git diffs
    programs.delta = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;
      enableGitIntegration = lib.mkDefault true;
      options = {
        navigate = true;
        line-numbers = true;

        # OSC 8; tmux needs the `hyperlinks` terminal feature.
        hyperlinks = true;
      };
    };

    # Structural AST diff tool used on demand via git difftool / aliases
    programs.difftastic = lib.mkIf cfg.enableEssentials { enable = lib.mkDefault true; };

    # Remote hosts may lack the local terminfo (tmux-256color, xterm-ghostty).
    # Ghostty's `ssh` wrapper bypasses it: its `-o SetEnv` comes first, and
    # ssh keeps the first `SetEnv` only.
    programs.ssh = lib.mkIf cfg.enableEssentials {
      enable = lib.mkDefault true;
      enableDefaultConfig = false;
      settings."*".SetEnv = {
        TERM = "xterm-256color";
      };

      # GNOME exports gcr's socket through the systemd user environment:
      # without `IdentityAgent`, graphical apps (IDE git push) would miss rbw.
      settings."*".IdentityAgent = lib.mkIf cfg.enableVaultwardenSsh rbwSocket;

      # Redirections written by `just roaming` for hosts plugged outside their
      # own zone. Included first so it wins over the settings below; a missing
      # file is silently ignored by ssh, so this costs nothing to the users who
      # never install anything.
      includes = [ "dnf-roaming.conf" ];
    };

    # Private keys stay in the vault; `rbw-agent` signs on their behalf and
    # asks for the master password through pinentry when locked.
    programs.rbw = lib.mkIf cfg.enableVaultwardenSsh {
      enable = true;
      settings = {
        email = userEmail;
        base_url = vaultwardenUrl;
        pinentry = if graphic then pkgs.pinentry-gnome3 else pkgs.pinentry-curses;

        # Inactivity delay (reset on each use): one unlock per work day. gcr's
        # agent, replaced here, never locks within a session.
        lock_timeout = lib.mkDefault (12 * 3600);
      };
    };

    # Github helper
    # TODO: Complete GH configuration for the current user.
    programs.gh.enable = lib.mkDefault (cfg.enableDeveloper || cfg.enableDnfDeveloper);

    # Modern find, written in Rust: https://github.com/sharkdp/fd
    programs.fd.enable = lib.mkDefault cfg.enableTools;

    #============================================================================
    # VIM
    #============================================================================

    # Full config: https://github.com/jagajaga/my_configs/blob/master/.nixpkgs/vimrc.nix
    programs.vim = {
      enable = true;
      defaultEditor = true; # EDITOR and VISUAL

      # Vim plugins
      plugins = with pkgs.vimPlugins; [
        coc-fzf
        coc-git
        coc-html
        coc-json
        coc-markdownlint
        coc-nvim
        coc-pairs
        coc-sh
        coc-yaml
        ctrlp-vim
        emmet-vim
        fzf-vim
        fzf-wrapper
        gruvbox
        lightline-gruvbox-vim
        lightline-vim
        nerdtree
        nerdtree-git-plugin
        vim-fugitive
        vim-gitgutter
        vim-just
        vim-lastplace
        vim-nix
        vim-polyglot
      ];

      settings = {
        ignorecase = true;
      };

      extraConfig = ''
        set mouse=a

        " UTF-8 encoding
        set encoding=utf8

        " Use Unix as the standard file type
        set ffs=unix,dos,mac

        " Enable syntax highlighting
        syntax enable

        " Set 7 lines to the cursor - when moving vertically using j/k
        set so=7

        " 1 tab == 2 spaces
        set shiftwidth=2
        set tabstop=2
        set shiftround                  "Round spaces to nearest shiftwidth multiple
        set nojoinspaces                "One space after a period when joining lines

        set ai "Auto indent
        set si "Smart indent
        set wrap "Wrap lines

        " Always show the status line
        set laststatus=2

        " Gruvbox (theme)
        set termguicolors
        set background=dark
        let g:gruvbox_italic=1
        colorscheme gruvbox
        hi! Normal ctermbg=NONE guibg=NONE
        hi! NonText ctermbg=NONE guibg=NONE

        " Status line (lightline)
        let g:lightline = {
        \ 'colorscheme': 'jellybeans',
        \ 'active': {
        \   'left': [ [ 'mode', 'paste' ],
        \             [ 'gitbranch', 'readonly', 'filename', 'modified' ] ]
        \ },
        \ 'component_function': {
        \   'gitbranch': 'FugitiveHead'
        \ },
        \ }

        " Line numbers
        set number relativenumber

        " Highlight cursor line
        hi CursorLineNr term=bold guifg=#fabd2f guibg=NONE
        set cursorline
        set cursorlineopt=number

        " Git gutter colors
        highlight clear SignColumn
        highlight GitGutterAdd ctermfg=142 ctermbg=237 guifg=#b8bb26 guibg=NONE
        highlight GitGutterDelete ctermfg=167 ctermbg=237 guifg=#fb4934 guibg=NONE
        highlight GitGutterChange ctermfg=108 ctermbg=237 guifg=#8ec07c guibg=NONE

        " System clipboard. `autoselectplus` mirrors ghostty's copy-on-select:
        " under `mouse=a` a drag starts Visual mode, and vim then owns the
        " CLIPBOARD selection. Needs a vim built with +clipboard and +X11.
        set clipboard=unnamedplus,autoselectplus

        " Middle-click pastes "+ (CLIPBOARD) like ghostty, not vim's default "*
        " (PRIMARY, the last selection of any app).
        nnoremap <MiddleMouse> "+<MiddleMouse>
        inoremap <MiddleMouse> <C-r><C-o>+

        " Start NERDTree when Vim is started without file arguments.
        autocmd StdinReadPre * let s:std_in=1
        autocmd VimEnter * if argc() == 0 && !exists('s:std_in') | NERDTree | endif

        " Start NERDTree when Vim starts with a directory argument.
        autocmd VimEnter * if argc() == 1 && isdirectory(argv()[0]) && !exists('s:std_in') |
            \ execute 'NERDTree' argv()[0] | wincmd p | enew | execute 'cd '.argv()[0] | endif

        " Exit Vim if NERDTree is the only window remaining in the only tab.
        autocmd BufEnter * if tabpagenr('$') == 1 && winnr('$') == 1 && exists('b:NERDTree') && b:NERDTree.isTabTree() | call feedkeys(":quit\<CR>:\<BS>") | endif

        " Nix format
        nnoremap <F2> :%!nixfmt -s<cr>

        " Map <Space> to / (search) and <Ctrl>+<Space> to ? (backwards search)
        map <space> /
        map <C-space> ?

        " Nerd tree
        nnoremap <leader>n :NERDTreeFocus<CR>
        nnoremap <C-n> :NERDTree<CR>
        nnoremap <C-t> :NERDTreeToggle<CR>
        nnoremap <C-f> :NERDTreeFind<CR>

        " Configuration CoC
        set hidden
        set nobackup
        set nowritebackup
        set cmdheight=2
        set updatetime=300
        set shortmess+=c
        set signcolumn=yes

        " Navigation
        nmap <silent> gd <Plug>(coc-definition)
        nmap <silent> gy <Plug>(coc-type-definition)
        nmap <silent> gi <Plug>(coc-implementation)
        nmap <silent> gr <Plug>(coc-references)

        " Auto-completion with Tab (TODO: see how to improve)
        "inoremap <silent><expr> <TAB>
        "  \ pumvisible() ? "\<C-n>" :
        "  \ <SID>check_back_space() ? "\<TAB>" :
        "  \ coc#refresh()
        "inoremap <expr><S-TAB> pumvisible() ? "\<C-p>" : "\<C-h>"
        inoremap <Tab> <Tab>

        function! s:check_back_space() abort
          let col = col('.') - 1
          return !col || getline('.')[col - 1]  =~# '\s'
        endfunction

        " Format the selection (CoC)
        xmap <leader>f  <Plug>(coc-format-selected)
        nmap <leader>f  <Plug>(coc-format-selected)
      '';
    };
  };
}
