# DNF matrix: MatrixRTC calls (LiveKit). Doc: `../matrix.nix` header.

{
  lib,
  dnfLib,
  dnfConfig,
  config,
  ...
}:
let
  cfg = config.darkone.service.matrix;
  srv = config.services.matrix-synapse;
  inherit (cfg.shared) params livekitJwtUrl;
  livekitPort = dnfConfig.network.ports.livekit;
  livekitJwtPort = dnfConfig.network.ports.livekitJwt;

  # SFU websocket, stripped of its prefix (`handle_path`): livekit-client
  # appends `/rtc` to the url the JWT service hands back.
  livekitSfuUrl = "wss://${params.fqdn}/livekit/sfu";

  # Names the shared secret inside livekit's keyfile. Only ever compared
  # between the two daemons, never exposed to a client.
  livekitApiKey = "dnf-matrixrtc";

  # Synapse's plain-HTTP listener, the one caddy fronts.
  synapseUrl = "http://127.0.0.1:${toString dnfConfig.network.ports.matrix}";
in
{
  config = lib.mkIf (cfg.enable && cfg.matrixRtc.enable) {

    # One shared secret for both daemons: the SFU validates the JWTs the
    # authorization service signs with it. LiveKit wants a `<key>: <secret>`
    # map, hence the template rather than a bare sops secret.
    sops.secrets.livekit-secret = { };
    sops.templates.livekit-keyfile = {
      content = "${livekitApiKey}: ${config.sops.placeholder.livekit-secret}";
      restartUnits = [
        "livekit.service"
        "lk-jwt-service.service"
      ];
    };

    # The JWT service as an appservice: authenticates its MSC4140 calls (restart,
    # send of a delegated leave) as the call member. Standalone, synapse answers
    # 401 and a crashed client stays a ghost member for the whole delay.
    sops.secrets.livekit-as-token = { };
    sops.secrets.livekit-hs-token = { };
    sops.templates.livekit-registration = {

      # JSON is valid YAML: no quoting pitfalls around the tokens.
      content = builtins.toJSON {
        id = "lk-jwt-service";
        as_token = config.sops.placeholder.livekit-as-token;
        hs_token = config.sops.placeholder.livekit-hs-token;
        sender_localpart = "_lk_jwt_service";

        # Every local user: membership checks and leaves on their behalf,
        # without joining any room. No event traffic, hence no url.
        namespaces.users = [
          {
            regex = ".*";
            exclusive = false;
          }
        ];
        url = null;
        "io.element.msc4502.scopes" = [ "urn:matrix:client:io.element.msc4502:rooms:is_joined" ];

        # Synapse forwards `/_matrix/*/rtc/livekit/*` (MSC4195) to the service.
        "io.element.msc4512.proxy_prefix" = "rtc/livekit";
        "io.element.msc4512.proxy_url" = "http://127.0.0.1:${toString livekitJwtPort}";
      };
      owner = "matrix-synapse";
      mode = "0400";
      restartUnits = [
        "matrix-synapse.service"
        "lk-jwt-service.service"
      ];
    };

    services.livekit = {
      enable = true;
      keyFile = config.sops.templates.livekit-keyfile.path;

      # Would publish the SFU's HTTP port, which only caddy may reach; the
      # media ports it does not cover are opened below.
      openFirewall = false;

      settings = {
        port = livekitPort;
        rtc = {

          # Media ports, one per participant. Deliberately clear of both
          # coturn's relay range and the kernel ephemeral range
          # (cf. config/network.nix).
          port_range_start = dnfConfig.network.ports.livekitRtcUdpStart;
          port_range_end = dnfConfig.network.ports.livekitRtcUdpEnd;
          tcp_port = dnfConfig.network.ports.livekitRtcTcp;

          # The host holds its public address directly, so candidates need no
          # STUN discovery. Behind NAT this must become true (cf. header).
          use_external_ip = false;

          # The tailnet address is a candidate no remote client can use:
          # advertising it only costs every call an ICE timeout.
          ips.excludes = [ dnfLib.constants.tailnetIpv4Cidr ];
        };

        # Rooms are created by the authorization service, which alone knows
        # whether the matrix user may open one. Left on (the default), any
        # JWT-less join would conjure a room.
        room.auto_create = false;

        # Tells the authorization service a participant left the SFU. Without
        # it, a delegated delayed leave is restarted forever: a crashed client
        # stays a ghost member and the room shows a call that no longer exists.
        webhook = {
          api_key = livekitApiKey;
          urls = [ "http://127.0.0.1:${toString livekitJwtPort}/sfu_webhook" ];
        };
      };
    };

    services.lk-jwt-service = {
      enable = true;
      port = livekitJwtPort;
      keyFile = config.sops.templates.livekit-keyfile.path;

      # Handed to clients as-is, so it must be the public websocket url and
      # not the loopback the SFU actually binds.
      livekitUrl = livekitSfuUrl;
    };

    # DynamicUser cannot read the synapse-owned registration: systemd hands it over.
    systemd.services.lk-jwt-service.serviceConfig.LoadCredential = [
      "as-registration:${config.sops.templates.livekit-registration.path}"
    ];

    systemd.services.lk-jwt-service.environment = {
      LIVEKIT_AS_REGISTRATION_FILE = "/run/credentials/lk-jwt-service.service/as-registration";
      LIVEKIT_HS_SERVER_NAME = srv.settings.server_name;

      # Loopback rather than `.well-known`: no DNS, TLS or hairpin on the path.
      LIVEKIT_CS_API_URL_OVERRIDES = "${srv.settings.server_name}=${synapseUrl}";

      # Who may have a livekit room created for them. The service defaults to
      # `*`: any federated server could then spend our SFU's resources. Remote
      # users keep joining rooms a local user opened.
      LIVEKIT_FULL_ACCESS_HOMESERVERS = srv.settings.server_name;

      # Fallback for a missed webhook (e.g. SFU restart): polls the SFU for
      # participants of delegated leaves.
      LIVEKIT_SANITY_CHECK_INTERVAL_SECONDS = "60";
    };

    # Media never goes through the reverse proxy: clients reach these
    # directly. TCP is the fallback for networks that drop UDP.
    networking.firewall = {
      allowedTCPPorts = [ dnfConfig.network.ports.livekitRtcTcp ];
      allowedUDPPortRanges = [
        {
          from = dnfConfig.network.ports.livekitRtcUdpStart;
          to = dnfConfig.network.ports.livekitRtcUdpEnd;
        }
      ];
    };

    # Transport discovery (MSC4143). Recent clients read it here first and
    # only fall back to the well-known, which is filled in too.
    # Synapse prerequisites from element-call `docs/self_hosting.md`.
    services.matrix-synapse.settings = {
      experimental_features = {
        msc4143_enabled = true;

        # Room summary API, knocking over federation.
        msc3266_enabled = true;

        # `state_after` in sync: clients track call membership reliably.
        msc4222_enabled = true;

        # Appservice scopes and request proxying, for the JWT service.
        msc4502_enabled = true;
        msc4512_enabled = true;
      };

      # Delayed events (MSC4140), off by default: no auto-leave, so a
      # crashed client stays a ghost member and `delegate_delayed_leave` fails.
      max_event_delay_duration = "24h";

      # E2EE media keys are bursty room events: the default (0.2/s, burst 10)
      # answers 429, peers never get the key and receive no audio/video.
      rc_message = {
        per_second = 0.5;
        burst_count = 30;
      };

      # Call heartbeat refreshes the delayed leave every 5 s.
      rc_delayed_event_mgmt = {
        per_second = 1;
        burst_count = 20;
      };

      app_service_config_files = [ config.sops.templates.livekit-registration.path ];

      matrix_rtc.transports = [
        {
          type = "livekit";
          livekit_service_url = livekitJwtUrl;
        }
      ];
    };
  };
}
