# A full zsh installation with aliases, bindkeys and optimized prompt.
#
# :::tip[Some shortcuts]
# General:
# - `l`, `la`, `ll`: ls with options
# - `vz`: vim + fzf
# - `treef`: tree with files (eza)
# - `treed`: tree only dirs (eza)
# - `search`: `localsearch search` (LocalSearch index), when installed
# - `locate`: same as `search`, unless plocate is installed
#
# For nix/dnf admin profile:
# - `nx`: cd /etc/nixos
# - `nf`: nixfmt
# - `nc`: deadnix
# - `dnf`: cd ~/dnf
# - `mrproper`: nix-collect-garbage(s) + switch-to-conf boot
# :::

{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.darkone.console.zsh;

  # LocalSearch CLI: from GNOME or installed alone
  hasLocalsearch =
    builtins.elem pkgs.localsearch config.environment.systemPackages
    || config.services.gnome.localsearch.enable;

  # A real `locate` (`services.locate`: plocate by default) keeps its name
  hasLocate =
    config.services.locate.enable || builtins.elem pkgs.plocate config.environment.systemPackages;
in
{
  options = {
    darkone.console.zsh.enable = lib.mkEnableOption "ZSH environment";
    darkone.console.zsh.enableForRoot = lib.mkEnableOption "Root home manager ZSH configuration";
  };

  config = lib.mkIf cfg.enable {

    # ZSH additional packages (-vim)
    environment.systemPackages = with pkgs; [
      eza
      zsh
      zsh-powerlevel10k
      zsh-forgit
      zsh-fzf-tab
    ];

    # ZSH
    programs.zsh = {
      enable = true;
      enableCompletion = true;
      autosuggestions.enable = true;
      syntaxHighlighting.enable = true;
      shellAliases = {
        la = "ls -la";
        ll = "ls -l";
        l = "eza --icons -a --group-directories-first -1 --group --git --long";
        vz = "vim `fzf`";
        treef = "eza --icons --tree --group-directories-first";
        treed = "eza --icons --tree --group-directories-first --only-dirs";
      }
      // lib.optionalAttrs hasLocalsearch (
        {
          search = "localsearch search";
        }
        // lib.optionalAttrs (!hasLocate) { locate = "localsearch search"; }
      );
      promptInit = "source ${pkgs.zsh-powerlevel10k}/share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
      shellInit = ''
        export MANPAGER="less -M -R -i --use-color -Dd+R -Du+B -DHkC -j5";
        bindkey "^A" beginning-of-line
        bindkey "^E" end-of-line
        bindkey "^D" delete-char
        bindkey "^R" history-incremental-search-backward
        bindkey "^J" down-line-or-history
        bindkey "^K" up-line-or-history
        bindkey "^L" forward-word
      '';
    };

    # Prevent the new user dialog in zsh
    system.userActivationScripts.zshrc = "[ -f .zshrc ] || touch .zshrc";

    # Set zsh as the default shell
    users.defaultUserShell = pkgs.zsh;
  };
}
