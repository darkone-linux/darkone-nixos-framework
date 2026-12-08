# Service test: the Caddy forward-auth gate of a protected service.
#
# Coverage, on the homepage protected and anchoring the login flow (the
# hardest vhost: `/oauth2/*` open, everything else gated):
#   - an anonymous visitor is redirected to `/oauth2/start`, back URL kept
#   - forged `X-Auth-Request-*` headers do not open the gate
#   - the login endpoints stay reachable without a session
#   - a session reaches the backend, the `allowed_groups` SPN passed along
#
# oauth2-proxy is a stub on its port: the Caddyfile under test is the one
# `system/services/caddy.nix` generates, Kanidm is out of scope.

{ pkgs, inputs }:
let
  fqdn = "homepage.z1.test.local";

  # `/oauth2/auth`: 202 + identity for the `dnf-test=ok` cookie with the
  # `users` group SPN in the query, 401 otherwise. Any other path: 200.
  stub = pkgs.writeText "oauth2-proxy-stub.py" ''
    import http.server, sys

    class Stub(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path.startswith("/oauth2/auth"):
                ok = "dnf-test=ok" in (self.headers.get("Cookie") or "")
                ok = ok and "allowed_groups=users%40test.local" in self.path
                self.send_response(202 if ok else 401)
                if ok:
                    self.send_header("X-Auth-Request-User", "darkone")
                    self.send_header("X-Auth-Request-Email", "darkone@test.local")
            else:
                self.send_response(200)
            self.end_headers()

    http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), Stub).serve_forever()
  '';
in
(import ../../lib/mkNodeTest.nix { inherit pkgs inputs; }) {
  name = "node-gateway-sso";
  workspace = ../../workspaces/node/configs/gateway-sso;
  host = "gw1";

  testModule = { lib, dnfConfig, ... }: {
    darkone.service.homepage.protect = true;

    # LAN and WAN NICs stay IP-less: lan0 and networkd own them.
    virtualisation.interfaces = {
      eth1 = {
        vlan = 1;
        assignIP = false;
      };
      eth2 = {
        vlan = 2;
        assignIP = false;
      };
    };

    # The unit as the framework wires it, the binary swapped for the stub;
    # no issuer gate, there is no Kanidm to wait for.
    systemd.services.oauth2-proxy.serviceConfig = {
      ExecStartPre = lib.mkForce [ ];
      ExecStart = lib.mkForce "${pkgs.python3}/bin/python3 ${stub} ${toString dnfConfig.network.ports.oauth2Proxy}";
    };
  };

  testScript = ''
    def get(path, *opts):
        return gw1.succeed(
            "curl -s -o /dev/null -w '%{http_code} %{redirect_url}' "
            "--resolve ${fqdn}:80:127.0.0.1 " + " ".join(opts) + f" http://${fqdn}{path}"
        ).strip()

    start_all()
    for unit in ["caddy.service", "oauth2-proxy.service", "homepage-dashboard.service"]:
        gw1.wait_for_unit(unit)
    gw1.wait_for_open_port(80)

    with subtest("an anonymous visitor is sent to the login flow"):
        got = get("/")
        assert got.startswith("302 https://${fqdn}/oauth2/start?rd="), got

    with subtest("forged identity headers do not open the gate"):
        got = get(
            "/",
            "-H 'X-Auth-Request-User: darkone'",
            "-H 'X-Auth-Request-Email: darkone@test.local'",
            "-H 'X-Auth-Request-Groups: users@test.local'",
        )
        assert got.startswith("302 "), got

    with subtest("the login endpoints stay reachable without a session"):
        got = get("/oauth2/start")
        assert got == "200", got

    with subtest("a session of the allowed group reaches the dashboard"):
        gw1.wait_until_succeeds(
            "curl -s -o /dev/null -w '%{http_code}' -b dnf-test=ok "
            "--resolve ${fqdn}:80:127.0.0.1 http://${fqdn}/ | grep -qx 200",
            timeout=120,
        )
  '';
}
