# DNF restic: the REST server. Doc: `../restic.nix` header.

{
  config,
  lib,
  dnfLib,
  dnfConfig,
  zone,
  host,
  hosts,
  pkgs,
  ...
}:
let
  cfg = config.darkone.service.restic;
  inherit (cfg.shared) params;
  srvPort = dnfConfig.network.ports.restic;

  # One REST account per fleet hostname.
  serverHostnames = lib.unique (map (h: h.hostname) hosts);

  # Runtime htpasswd assembly: one bcrypt entry per fleet hostname. `-i`: the
  # password comes on stdin, never in the process list.
  htpasswdFile = "/run/restic-rest/htpasswd";
  htpasswdLines = lib.concatStringsSep "\n" (
    lib.imap0 (
      idx: hostname:
      let
        pw = config.sops.secrets."restic/${hostname}/rest-password".path;
        flag = if idx == 0 then "-ciB" else "-iB";
      in
      ''${pkgs.apacheHttpd}/bin/htpasswd ${flag} "${htpasswdFile}" "${hostname}" < ${pw}''
    ) serverHostnames
  );
in
{
  config = lib.mkIf (cfg.enable && cfg.enableServer) {

    # Every fleet host's REST credential, to assemble the htpasswd.
    sops.secrets =
      lib.genAttrs (map (hostname: "restic/${hostname}/rest-password") serverHostnames)
        (_: {
          mode = "0400";
          owner = "root";
        });

    # Server: assemble the multi-user htpasswd before the REST server starts.
    # Unsandboxed oneshot so the file exists before the server's namespace
    # binds it read-only (cf. ReadOnlyPaths in the upstream unit).
    systemd.services = {
      restic-rest-htpasswd = {
        description = "Assemble restic REST htpasswd from per-host secrets";
        wantedBy = [ "multi-user.target" ];
        before = [ "restic-rest-server.service" ];
        requiredBy = [ "restic-rest-server.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          ${pkgs.coreutils}/bin/install -d -m 0750 -o restic -g restic /run/restic-rest
          ${htpasswdLines}
          ${pkgs.coreutils}/bin/chown restic:restic "${htpasswdFile}"
          ${pkgs.coreutils}/bin/chmod 0640 "${htpasswdFile}"
        '';
      };
      restic-rest-server = {
        after = [ "restic-rest-htpasswd.service" ];
        requires = [ "restic-rest-htpasswd.service" ];
      };
    };

    networking.firewall = lib.setAttrByPath (dnfLib.getInternalInterfaceFwPath host zone) {
      allowedTCPPorts = [ srvPort ];
    };

    services.restic.server = {
      enable = true;
      listenAddress = "${if cfg.listenAll then "0.0.0.0" else params.ip}:${toString srvPort}";
      dataDir = cfg.serverDataDir;
      htpasswd-file = htpasswdFile;

      # Per-host isolation: requires authenticated user == repo path prefix
      # (= hostname).
      privateRepos = true;
    };
  };
}
