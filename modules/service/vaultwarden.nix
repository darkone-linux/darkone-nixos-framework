# A full-configured vaultwarden server.
#
# :::note[Admin panel]
# `/admin` answers the LAN and the tailnet only: zones and tailnet resolve the
# service to the HCS tailnet IP. Bitwarden clients (web, extension, mobile)
# stay public.
# :::

{
  lib,
  config,
  pkgs,
  dnfLib,
  dnfConfig,
  host,
  network,
  ...
}:
let
  cfg = config.darkone.service.vaultwarden;
  srv = config.services.vaultwarden.config;
  defaultParams = {
    icon = "vaultwarden-light";
  };
  params = dnfLib.extractServiceParams host network "vaultwarden" defaultParams;

  # `network.smtp` is optional: without a relay, no mail and no smtp secret.
  hasSmtp = cfg.enableSmtp && network ? smtp;
in
{
  options = {
    darkone.service.vaultwarden.enable = lib.mkEnableOption "Enable local Vaultwarden service";
    darkone.service.vaultwarden.enableSmtp = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable SMTP to send emails (recommended, needs `network.smtp`)";
    };
  };

  config = lib.mkMerge [

    #------------------------------------------------------------------------
    # DNF Service configuration
    #------------------------------------------------------------------------

    {
      darkone.system.services.service.vaultwarden = {
        inherit defaultParams;
        persist = {
          files = [
            "rsa_key.pem"
            "rsa_key.pub.pem"
          ];
          dirs = [ "/var/lib/vaultwarden/attachments" ];
          dbDirs = [ "/var/lib/vaultwarden/db.sqlite3" ];
          varDirs = [ "/var/lib/vaultwarden/icon_cache" ];
        };
        proxy.servicePort = srv.ROCKET_PORT;

        # Same ranges as `internalServiceBindSection`, scoped to the admin panel:
        # `client_ip` sees the real origin, the HCS trusts the tailnet proxies.
        proxy.preExtraConfig = ''
          @vaultwardenAdminExternal {
            path /admin*
            not client_ip private_ranges ${dnfLib.constants.tailnetIpv4Cidr}
          }
          abort @vaultwardenAdminExternal
        '';
      };
    }

    (lib.mkIf cfg.enable {

      # Darkone service: enable
      darkone.system.services = dnfLib.enableBlock "vaultwarden";

      #--------------------------------------------------------------------------
      # Security
      #--------------------------------------------------------------------------

      # Critical environment data hosted by sops
      # https://github.com/NixOS/nixpkgs/blob/a6531044f6d0bef691ea18d4d4ce44d0daa6e816/nixos/modules/services/security/vaultwarden/default.nix#L11
      sops.secrets."smtp/password" = lib.mkIf hasSmtp { };
      sops.secrets.oidc-secret-vaultwarden = { };
      sops.secrets.vaultwarden-admin-token = { };
      sops.templates.vaultwarden-env = {
        content = ''
          ${lib.optionalString hasSmtp "SMTP_PASSWORD=${config.sops.placeholder."smtp/password"}"}
          #SSO_CLIENT_SECRET=${config.sops.placeholder.oidc-secret-vaultwarden}
          ADMIN_TOKEN=${config.sops.placeholder.vaultwarden-admin-token}
        '';
        mode = "0400";
        owner = "vaultwarden";

        # A rotated admin token applies on deploy, not at the next reboot.
        restartUnits = [ "vaultwarden.service" ];
      };

      #------------------------------------------------------------------------
      # Vaultwarden Service
      #------------------------------------------------------------------------

      # The CLI tool
      environment.systemPackages = [ pkgs.vaultwarden ];

      # The service
      services.vaultwarden = {
        enable = true;
        environmentFile = config.sops.templates.vaultwarden-env.path;
        config = {

          # General -> https://github.com/dani-garcia/vaultwarden/blob/1.35.2/.env.template
          # DOMAIN is required for SSO
          DOMAIN = params.href;
          SIGNUPS_ALLOWED = false;
          INVITATIONS_ALLOWED = true;
          ADMIN_SESSION_LIFETIME = 30; # minutes -> for /admin
          ROCKET_ADDRESS = params.ip;
          ROCKET_PORT = dnfConfig.network.ports.vaultwarden;
          ROCKET_LOG = "critical";
          SENDS_ALLOWED = true;

          # "SSH key" item type (read by the `rbw` SSH agent). Older clients
          # still gate it on this server flag, empty by default.
          EXPERIMENTAL_CLIENT_FEATURE_FLAGS = "ssh-key-vault-item";

          # Forgotten master password recovery: a trusted contact (the admin,
          # for non-technical users) takes over after a delay.
          EMERGENCY_ACCESS_ALLOWED = true;
          EMAIL_CHANGE_ALLOWED = false;

          # Debugging: LOG_LEVEL = "info". No `SIGNUPS_DOMAINS_WHITELIST`:
          # accounts could not be validated by email.

          #----------------------------------------------------------------------------------------
          # SSO
          # /!\ SSO does not bypass the master password prompt. /!\
          # -> Ultimately useless except to complicate things...
          #----------------------------------------------------------------------------------------

          # # Activate the SSO
          # SSO_ENABLED = false;

          # # Client secret -> SOPS + Env
          # SSO_CLIENT_ID = "vaultwarden";

          # # "Disable email+Master password authentication" -> false, the master password is still required.
          # # -> Enabling this forces SSO login to access vaultwarden.
          # SSO_ONLY = false;

          # # On SSO Signup if a user with a matching email already exists make the association (default true)
          # SSO_SIGNUPS_MATCH_EMAIL = true;

          # # Allow unknown email verification status (default false).
          # # Allowing this with SSO_SIGNUPS_MATCH_EMAIL open potential account takeover.
          # # -> Kanidm must send an "email_verified" claim for SSO to work.
          # #    Avoid enabling alongside SSO_SIGNUPS_MATCH_EMAIL.
          # # -> Causes a problem when
          # SSO_ALLOW_UNKNOWN_EMAIL_VERIFICATION = true;

          # # The OpenID Connect Discovery endpoint without /.well-known/openid-configuration
          # SSO_AUTHORITY = "https://idm.${network.domain}/oauth2/openid/vaultwarden";

          # # Optional, allow to override scopes if needed (default "email profile")
          # SSO_SCOPES = "email profile"; # `openid` is implicit

          # # Activate PKCE for the Auth Code flow (default true).
          # SSO_PKCE = true;

          # # Enable to use SSO only for authentication not session lifecycle
          # SSO_AUTH_ONLY_NOT_SESSION = true;

          # # Cache calls to the discovery endpoint
          # SSO_CLIENT_CACHE_EXPIRATION = 60; # Seconds
        }

        # SMTP_PASSWORD comes from the sops environmentFile.
        // lib.optionalAttrs hasSmtp {
          SMTP_HOST = network.smtp.server;
          SMTP_PORT = network.smtp.port;
          SMTP_SSL = network.smtp.tls;
          SMTP_USERNAME = network.smtp.username;
          SMTP_SECURITY = lib.mkIf network.smtp.tls "force_tls";
          SMTP_FROM = "no-reply@${network.domain}";
          SMTP_FROM_NAME = "Vaultwarden ${params.fqdn}";
        };

        # A live SQLite copy may not restore: nightly `sqlite3 .backup` (23:00)
        # plus attachments and keys, picked up by restic's `system` category.
        backupDir = "/var/backup/vaultwarden";
      };
    })
  ];
}
