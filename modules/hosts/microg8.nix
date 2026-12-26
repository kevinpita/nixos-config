{ config, ... }:
let
  inherit (config.flake.modules.nixos) server;
in
{
  flake.modules.nixos."hosts/microg8" =
    { config, pkgs, ... }:
    let
      smartSchedule = "-s (S/../.././01|L/../../3/02)";
    in
    {
      imports = [
        ../../hosts/microg8/disko-config.nix
        ../../hosts/microg8/hardware-configuration.nix
        server
      ];

      # Keep the host config intact while powered off, without scraping or alerting on it.
      host.monitored = false;

      boot.loader.grub = {
        efiSupport = false;
        theme = null;
      };
      boot.kernelPackages = pkgs.linuxPackages_latest;

      services.smartd = {
        defaults.monitored = smartSchedule;
        defaults.autodetected = "-a ${smartSchedule}";
        devices = [
          {
            device = config.disko.devices.disk.main.device;
            options = "-d sat -H -f -t -l selfteststs";
          }
        ];
      };

      networking = {
        networkmanager.enable = false;
        useDHCP = true;
      };
    };
}
