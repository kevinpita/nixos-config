{
  flake.modules.nixos.cli =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        curl
        ethtool
        nmap
        tcpdump
        wget
      ];
    };

  flake.modules.nixos.base =
    {
      config,
      hostname,
      lib,
      username,
      ...
    }:
    {
      users.users.${username}.extraGroups = lib.mkIf config.networking.networkmanager.enable [
        "networkmanager"
      ];

      # Host and role modules own networking; keep facter from enabling per-interface DHCP.
      hardware.facter.detected.dhcp.enable = lib.mkDefault false;

      networking = {
        hostName = hostname;
        networkmanager = {
          enable = lib.mkDefault true;
          settings.connectivity = {
            enabled = lib.mkDefault true;
            uri = "http://nmcheck.gnome.org/check_network_status.txt";
            interval = 300;
          };
        };
        nameservers = [
          "1.1.1.1"
          "1.0.0.1"
        ];
      };
    };

  flake.modules.nixos.server =
    { lib, ... }:
    {
      networking = {
        # Servers do not need NetworkManager's periodic GNOME connectivity probe.
        networkmanager.settings.connectivity.enabled = false;
        # Servers are wired-only; override NetworkManager's default wpa_supplicant.
        wireless.enable = lib.mkForce false;
      };

      boot.kernel.sysctl = {
        "net.ipv4.conf.all.secure_redirects" = 0;
        "net.ipv4.conf.default.secure_redirects" = 0;
        "net.ipv4.conf.all.log_martians" = 1;
      };
    };

  # Don't block boot on Wi-Fi: a slow or failing association otherwise delays
  # network-online.target (and everything ordered after it, e.g. incus).
  flake.modules.nixos.workstation = {
    systemd.services.NetworkManager-wait-online.enable = false;
  };
}
