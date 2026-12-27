{
  flake.modules.nixos.base =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:
    {
      boot = {
        loader = {
          # Keep the menu up long enough to pick another OS on dual-boot hosts.
          # Single-boot hosts only need it for rollbacks.
          timeout = lib.mkDefault (if config.boot.loader.grub.useOSProber then 5 else 1);
          efi.canTouchEfiVariables = config.boot.loader.grub.efiSupport;
          grub = {
            configurationLimit = 5;
            default = if config.boot.loader.grub.useOSProber then "saved" else "0";
            # BIOS hosts get their disk from disko's EF02 partition.
            devices = lib.mkIf config.boot.loader.grub.efiSupport [ "nodev" ];
            efiSupport = lib.mkDefault true;
            enable = lib.mkDefault true;
            theme = lib.mkDefault inputs.nixos-grub-themes.packages.${pkgs.stdenv.hostPlatform.system}.nixos;
          };
        };
        # /tmp is scratch space, not storage.
        tmp.cleanOnBoot = true;

        # Lock down kernel pointer/dmesg leaks, unprivileged eBPF, and world-writable FIFO/file tricks.
        kernel.sysctl = {
          "kernel.kptr_restrict" = 2;
          "kernel.dmesg_restrict" = 1;
          "kernel.unprivileged_bpf_disabled" = 1;
          "fs.protected_fifos" = 2;
          "fs.protected_regular" = 2;
        };
      };

    };

  # Graphical splash that also asks for the LUKS passphrase. On dual-boot hosts
  # it continues the GRUB theme layout so leaving the boot menu looks like one
  # screen.
  flake.modules.nixos.workstation =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      boot = {
        # Single-boot UEFI workstations use systemd-boot with timeout 0 for
        # fast boots (hold Space for the menu). Dual-boot hosts keep GRUB for
        # os-prober.
        loader = lib.mkIf (!config.boot.loader.grub.useOSProber) {
          timeout = 0;
          grub.enable = false;
          systemd-boot = {
            enable = true;
            configurationLimit = 5;
          };
        };

        plymouth = {
          enable = true;
          theme = "nixos-grub";
          themePackages = [
            pkgs.plymouth-nixos-grub
          ];
          font = "${pkgs.ubuntu-classic}/share/fonts/truetype/Ubuntu-R.ttf";
        };

        # Keep kernel and systemd status messages from drawing over the splash.
        consoleLogLevel = 3;
        kernelParams = [
          "quiet"
          "udev.log_level=3"
          "rd.udev.log_level=3"
          "systemd.show_status=auto"
          "rd.systemd.show_status=auto"
          # Draw on the framebuffer GRUB leaves behind instead of waiting for
          # the GPU driver. Plymouth moves to the GPU once it has loaded.
          "plymouth.use-simpledrm"
        ];
      };

      # Leave the last splash frame on screen until the compositor draws.
      systemd.services.plymouth-quit.serviceConfig.ExecStart = [
        ""
        "-${config.boot.plymouth.package}/bin/plymouth quit --retain-splash"
      ];

      # Cap shutdown waits so hung desktop apps or services do not stall poweroff.
      systemd.settings.Manager.DefaultTimeoutStopSec = "5s";
      systemd.user.settings.Manager.DefaultTimeoutStopSec = "5s";
    };
}
