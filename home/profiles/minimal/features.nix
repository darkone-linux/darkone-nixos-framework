# Features of every profile: zsh with powerlevel10k, the terminal shortcut
# (Ctrl+Alt+T) on Ghostty, else GNOME Console, and the `open` command.
#
# `open <file|url>...`: `xdg-open` in a graphical session, else the best
# terminal tool for the type (editor for text, eza for a directory). A real
# command, not an alias: works from any shell, script or `nix-shell`.

{
  pkgs,
  lib,
  config,
  osConfig,
  ...
}:
let
  graphic = osConfig.darkone.graphic.gnome.enable;
  hasGhostty = config.programs.ghostty.enable;
  termExec = if hasGhostty then "ghostty" else "kgx";

  # `open`: xdg-open first, then a terminal fallback chosen by MIME type
  openCmd = pkgs.writeShellApplication {
    name = "open";
    runtimeInputs = [
      pkgs.xdg-utils
      pkgs.file
      pkgs.eza
      pkgs.coreutils
    ];
    text = ''
      [ $# -gt 0 ] || { echo "usage: open <file|url>..." >&2; exit 2; }
      rc=0
      for target in "$@"; do
        # No display: xdg-open would only fail or start a browser nowhere
        if { [ -n "''${DISPLAY:-}" ] || [ -n "''${WAYLAND_DISPLAY:-}" ]; } \
          && xdg-open "$target" >/dev/null 2>&1; then
          continue
        fi

        if [ -d "$target" ]; then
          eza --icons --group-directories-first -l "$target"
        elif [ -e "$target" ]; then
          case "$(file --brief --mime-type "$target")" in
            text/* | application/json | application/xml | application/x-shellscript | inode/x-empty)
              "''${VISUAL:-''${EDITOR:-vim}}" "$target" ;;
            *) file "$target"; rc=1 ;;
          esac
        else
          echo "open: $target: no such file" >&2; rc=1
        fi
      done
      exit "$rc"
    '';
  };
in
{
  # Install gnome console if no ghostty available
  home.packages = [ openCmd ] ++ lib.optional (!hasGhostty && graphic) pkgs.gnome-console;

  # Terminal key binding
  dconf.settings = lib.mkIf graphic {
    "org/gnome/desktop/default-applications/terminal" = {
      exec = termExec;
      exec-arg = "";
    };
    "org/gnome/settings-daemon/plugins/media-keys" = {
      custom-keybindings = [
        "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/"
      ];
    };
    "org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0" = {
      binding = "<Ctrl><Alt>t";
      command = termExec;
      name = "open-terminal";
    };
  };

  # Common ZSH configuration
  programs.zsh = {
    enable = true;
    autocd = true;
    plugins = [

      # p10k.zsh alone: the whole assets/ tree would land in every home and
      # rebuild it at each asset change.
      {
        name = "powerlevel10k-config";
        src = lib.fileset.toSource {
          root = ./../../../assets;
          fileset = ./../../../assets/p10k.zsh;
        };
        file = "p10k.zsh";
      }
      {
        name = "zsh-powerlevel10k";
        src = "${pkgs.zsh-powerlevel10k}/share/zsh-powerlevel10k/";
        file = "powerlevel10k.zsh-theme";
      }
    ];
  };
}
