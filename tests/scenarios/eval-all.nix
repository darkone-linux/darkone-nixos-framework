# L1 — evaluate the toplevel of every host across all committed workspaces.
# Append new workspace paths here as variants land.

{ pkgs, inputs }:
(import ../lib/mkEvalTest.nix { inherit pkgs inputs; }) {
  name = "eval-all";
  workspaces = [
    ../workspaces/node/configs/_smoke
    ../workspaces/node/configs/gateway-backup-links
    ../workspaces/node/configs/gateway-sso
    ../workspaces/node/configs/microvm
    ../workspaces/node/configs/server-forgejo
    ../workspaces/node/configs/server-geneweb
    ../workspaces/node/configs/server-immich
    ../workspaces/node/configs/server-nextcloud
    ../workspaces/node/configs/server-nix-cache
    ../workspaces/node/configs/disko-server
    ../workspaces/node/configs/yubikey
    ../workspaces/node/configs/user-ssh
    ../workspaces/node/configs/user-keyring
    ../workspaces/network/configs/dns
    ../workspaces/vpn/configs/multizone
  ];
}
