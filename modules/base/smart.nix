{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      services.smartd = {
        enable = true;
        autodetect = true;
        # Prometheus and Grafana handle SMART alerting. Disabling wall avoids
        # NixOS repeating -m/-M on both DEFAULT and DEVICESCAN.
        notifications.wall.enable = false;
        # Short tests are inexpensive. Missed tests run after the next startup
        # or resume, once the drive is available. Unsupported drives are skipped.
        defaults = {
          monitored = lib.mkDefault "-a -s S/../.././01";
          # DEVICESCAN inherits DEFAULT. Leaving it empty avoids repeating
          # directives that NixOS already emits on DEFAULT.
          autodetected = lib.mkDefault "";
        };
        extraOptions = [
          "--savestates=/var/lib/smartd/"
          "--interval=600"
        ];
      };

      systemd.services.smartd.serviceConfig.StateDirectory = "smartd";
    };

  flake.modules.nixos.server =
    { lib, ... }:
    {
      # Add weekly extended tests to the shared daily short tests.
      # Keep extended tests away from Sunday scrubs. Priority 900 overrides
      # base's mkDefault (1000) while letting host configs override normally (100).
      services.smartd.defaults.monitored = lib.mkOverride 900 "-a -s (S/../.././01|L/../../3/02)";
    };
}
