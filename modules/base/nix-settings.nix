{ inputs, ... }:
{
  flake.modules.nixos.base = {
    hardware.enableAllFirmware = true;
    system.stateVersion = "24.05";

    # When memory runs out, prefer a build as the victim over a service or the
    # desktop session.
    systemd.services.nix-daemon.serviceConfig.OOMScoreAdjust = 250;

    nix.settings = {
      min-free = 10 * 1024 * 1024 * 1024;
      max-free = 30 * 1024 * 1024 * 1024;
    };

    # Spread weekly store cleanups away from boot and avoid fleet-wide spikes.
    programs.nh.clean = {
      enable = true;
      dates = "Mon *-*-* 03:30:00";
      # GRUB lists 5 generations. Keep one root per direnv project, so its
      # environment is not rebuilt after each clean.
      extraArgs = "--keep 5 --keep-one";
    };

    systemd.services.nh-clean.serviceConfig = {
      IOSchedulingClass = "idle";
      Nice = 19;
    };

    systemd.timers.nh-clean.timerConfig.RandomizedDelaySec = "1h";
  };

  flake.modules.nixos.workstation = {
    # Builds yield to the desktop session. CPU weights apply between sibling
    # slices, so the daemon needs a slice next to user.slice.
    systemd.slices.nixbuild.sliceConfig.CPUWeight = 20;
    systemd.services.nix-daemon.serviceConfig.Slice = "nixbuild.slice";
  };

  flake.modules.nixos.cli = { pkgs, username, ... }: {
    imports = [ inputs.nix-index-database.nixosModules.default ];

    # Prebuilt index for nix-locate, the missing-command hint, and comma.
    programs.nix-index-database.comma.enable = true;

    environment.systemPackages = with pkgs; [
      devenv
      dix
      nix-fast-build
      nix-output-monitor
      nvd
    ];

    programs.nh = {
      enable = true;
      flake = "/home/${username}/nixos-config";
    };

    nix = {
      settings = {
        auto-optimise-store = true;
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        extra-substituters = [
          "https://kevinpita.cachix.org"
          "https://nix-community.cachix.org"
        ];
        extra-trusted-public-keys = [
          "kevinpita.cachix.org-1:Cu9UtCDSfDq3/WDnI7N1N/LzAh90SPS+1R+nWao/hz0="
          "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        ];
      };
    };

    time.timeZone = "Europe/Madrid";
    i18n.defaultLocale = "es_ES.UTF-8";

    console = {
      font = "Lat2-Terminus16";
      useXkbConfig = true;
    };
  };
}
