# DNF Modules registry
#
# Default values:
# {
#   reverseProxy = true;
#   uniquePerZone = false;
#   externalAccess = false;
# };
#
# :::caution[Literal values only]
# `dnf-generator` reads this file as source text, never evaluated: no `let`,
# function, `//`, `inherit` or interpolation. It refuses what it cannot read.
# :::

{
  nix-cache = {
    reverseProxy = false;
    uniquePerZone = true;
    description = "";
  };
  adguardhome = {
    uniquePerZone = true;
    activation.profiles.gateway.triggers.keys.adguardhome = [ "enable" ];
  };
  audio = {
    reverseProxy = false;
    activation.profiles.desktop.triggers.always = [ "enable" ];
  };
  harmonia = {
    reverseProxy = false;
    activation.profiles.minimal.triggers.keys.harmonia = [ "enable" ];
  };
  headscale = {
    reverseProxy = false;
    externalAccess = true;
    activation.profiles.hcs.triggers.always = [ "enable" ];
  };
  homepage = {
    uniquePerZone = true;
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.homepage = [ "enable" ];
  };
  idm = {
    reverseProxy = false;
    activation.profiles = {
      gateway.triggers.keys.idm = [ "enable" ];
      hcs.triggers.keys.idm = [ "enable" ];
    };
  };
  luanti = {
    reverseProxy = false;
    uniquePerZone = true;
    activation.profiles.minimal.triggers.keys.luanti = [ "enable" ];
  };

  # Web map of the `luanti` world: HTTP behind the gateway, while the game
  # name `luanti.<zone>` keeps pointing at the host for UDP.
  luanti-map = {
    uniquePerZone = true;
    require = [ "luanti" ];
    activation.profiles.minimal.triggers.keys.luanti-map = [ "enable" ];
  };

  # Claude connector (MCP) to the `luanti` world, behind the gateway.
  luanti-mcp = {
    uniquePerZone = true;
    require = [ "luanti" ];
    activation.profiles.minimal.triggers.keys.luanti-mcp = [ "enable" ];
  };
  nfs = {
    reverseProxy = false;
  };
  # Laptops inherit `enable` from desktop. No driver bundle by default: it
  # builds hplip and pulls unfree drivers; `darkone.service.printing.loadAll`
  # per host.
  printing = {
    reverseProxy = false;
    activation.profiles = {
      desktop.triggers.always = [ "enable" ];
    };
  };
  stk = {
    reverseProxy = false;
  };
  restic = {
    reverseProxy = false;
    activation.profiles.minimal.triggers.keys = {
      restic = [
        "enable"
        "enableServer"
      ];
      backuped = [ "enable" ];
    };
  };
  searx = {
    reverseProxy = false;
    activation.profiles.minimal.triggers.keys.searx = [ "enable" ];
  };
  turn = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.turn = [ "enable" ];
  };
  ai = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.ai = [ "enable" ];
  };
  docs = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.docs = [ "enable" ];
  };
  element = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.element = [ "enable" ];
  };
  forgejo = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.forgejo = [ "enable" ];
  };
  garage = {
    activation.profiles.minimal.triggers.keys.garage = [ "enable" ];
  };
  geneweb = {
    activation.profiles.minimal.triggers.keys.geneweb = [ "enable" ];
  };
  immich = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.immich = [ "enable" ];
  };
  jellyfin = {
    activation.profiles.minimal.triggers.keys.jellyfin = [ "enable" ];
  };
  jitsi-meet = {
    activation.profiles.minimal.triggers.keys.jitsi-meet = [ "enable" ];
  };
  matrix = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.matrix = [ "enable" ];
  };
  matrix-admin = {

    # No `externalAccess`: the module binds its vhost to the LAN + tailnet
    # (`proxy.isInternal`), and the two are mutually exclusive (assertion).
    activation.profiles.minimal.triggers.keys.matrix-admin = [ "enable" ];
  };
  mealie = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.mealie = [ "enable" ];
  };
  monitoring = {

    # Grafana needs a Prometheus on the same host; the generator errors out if a
    # node enables `monitoring` without `prometheus`.
    require = [ "prometheus" ];
    activation.profiles.minimal.triggers.keys.monitoring = [ "enable" ];
  };
  prometheus = {
    activation.profiles.minimal.triggers.keys.prometheus = [ "enable" ];
  };
  nextcloud = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.nextcloud = [ "enable" ];
  };
  openclaw = {
    activation.profiles.minimal.triggers.keys.openclaw = [ "enable" ];
  };
  outline = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.outline = [ "enable" ];
  };
  oxicloud = {
    externalAccess = true;
    activation.profiles.minimal.triggers.keys.oxicloud = [ "enable" ];
  };
  vaultwarden = {

    # No `externalAccess`: zones and tailnet must resolve it to the HCS tailnet
    # IP, the only path `/admin` accepts (LAN + tailnet). Public clients reach
    # it anyway through `global`.
    activation.profiles.minimal.triggers.keys.vaultwarden = [ "enable" ];
  };
  dnsmasq = {
    activation.profiles.gateway.triggers.always = [ "enable" ];
  };
  fail2ban = {
    activation.profiles = {
      gateway.triggers.always = [ "enable" ];
      hcs.triggers.always = [ "enable" ];
    };
  };
}
