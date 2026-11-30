# Printers and scanners.
#
# CUPS on desktop hosts. Network printers announced over mDNS show up on their
# own, but only on their LAN: mDNS does not cross zones nor the tailnet.
#
# #### Network printers
#
# `networkPrinters` creates the CUPS queue on every host with printing
# enabled, whatever its zone: IPP goes through the zone subnet routes.
#
# ```nix
# darkone.service.printing.networkPrinters = [
#   {
#     name = "Epson-ET-8550";
#     description = "Epson ET-8550";
#     location = "Office";
#     uri = "ipp://10.0.3.10/ipp/print";
#     driver = pkgs.epson-escpr2;
#     model = "epson-inkjet-printer-escpr2/Epson-ET-8550_Series-epson-escpr2-en.ppd";
#   }
# ];
# ```
#
# :::caution[Driverless queue]
# `model = "everywhere"` needs no driver but queries the printer when CUPS
# starts: a printer switched off or out of reach fails `cups.service`. A PPD
# shipped by `driver` (under `share/cups/model/`) is static.
# :::
#
# :::note[Personal devices]
# Zone hosts and admin stations reach the printer as is. Devices logged in
# through the tailnet need a rule on port 631 in
# `darkone.service.headscale.policy.extraAcls`.
# :::

{
  lib,
  config,
  pkgs,
  pkgs-stable,
  ...
}:
let
  cfg = config.darkone.service.printing;
  all-users = builtins.attrNames config.users.users;
  normal-users = builtins.filter (user: config.users.users.${user}.isNormalUser) all-users;

  # Stable: the plugin makes it unfree, so built here on every nixpkgs bump;
  # stable moves far less. Unstable 3.26.4 also fails (makeCWrapper argument).
  hplip = pkgs-stable.hplipWithPlugin;

  # Several queues may share one driver package.
  networkPrinterDrivers = lib.unique (
    lib.filter (driver: driver != null) (map (printer: printer.driver) cfg.networkPrinters)
  );
in
{
  options = {
    darkone.service.printing.enable = lib.mkEnableOption "Default useful packages";
    darkone.service.printing.loadAll = lib.mkEnableOption "Full printers and scanners";
    darkone.service.printing.enableScanners = lib.mkEnableOption "Enable scanners";
    darkone.service.printing.enableHpPrinters = lib.mkEnableOption "HP printers only";
    darkone.service.printing.enableManualInstall = lib.mkEnableOption "Manual drivers installation";
    darkone.service.printing.networkPrinters = lib.mkOption {
      description = "Network printers declared on every host, whatever its zone (no mDNS needed)";
      default = [ ];
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              example = "Epson-ET-8550";
              description = "CUPS queue name, without space, `/` or `#`";
            };
            description = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "Epson ET-8550";
              description = "Name shown in print dialogs";
            };
            location = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "Office";
              description = "Location shown in print dialogs";
            };
            uri = lib.mkOption {
              type = lib.types.str;
              example = "ipp://10.0.3.10/ipp/print";
              description = "Device URI (`lpinfo -v` lists the schemes)";
            };
            driver = lib.mkOption {
              type = lib.types.nullOr lib.types.package;
              default = null;
              description = "Package shipping the PPD, added to the CUPS drivers";
            };
            model = lib.mkOption {
              type = lib.types.str;
              example = "epson-inkjet-printer-escpr2/Epson-ET-8550_Series-epson-escpr2-en.ppd";
              description = "PPD path under `share/cups/model/` of the driver, or `everywhere` (driverless)";
            };
          };
        }
      );
    };
  };

  config = lib.mkIf cfg.enable {

    # Printing service configuration
    services.printing = {
      enable = true;
      startWhenNeeded = true;
      drivers =
        with pkgs;
        (
          if cfg.loadAll then
            [
              brgenml1cupswrapper
              brgenml1lpr
              brlaser
              cnijfilter2
              epkowa
              gutenprint
              gutenprintBin
              samsung-unified-linux-driver
              splix
            ]
          else
            [ ]
        )
        ++ (

          # `hplipWithPlugin` is `hplip.override { withPlugin = true; }`: both
          # ship the same PPDs, buildEnv would keep one at random.
          if cfg.loadAll || cfg.enableHpPrinters then [ hplip ] else [ ]
        )
        ++ networkPrinterDrivers;
    };

    # Created by the `cups.service` postStart; never deleted when removed here.
    hardware.printers.ensurePrinters = map (printer: {
      inherit (printer)
        name
        description
        location
        model
        ;
      deviceUri = printer.uri;
    }) cfg.networkPrinters;

    # To install printers manually
    programs.system-config-printer = lib.mkIf cfg.enableManualInstall { enable = true; };

    # Enable autodiscovery
    services.avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
    };

    # Who can print?
    users.groups.lp = {
      members = normal-users;
    };

    # systemd.services.cups-browsed.enable = false;
    hardware.sane = lib.mkIf cfg.enableScanners {
      enable = true;
      extraBackends = [
        hplip
        pkgs.sane-airscan
        pkgs.epkowa
        pkgs.utsushi
      ];
    };
    services.udev.packages = lib.mkIf cfg.enableScanners [
      pkgs.sane-airscan
      pkgs.utsushi
    ];

    # add all users to group scanner and lp
    users.groups.scanner = lib.mkIf cfg.enableScanners { members = normal-users; };
  };
}
