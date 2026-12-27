{ config, ... }:
let
  inherit (config.flake.modules.nixos)
    hermes-vm
    ilofan
    kubernetes-server
    selfhosted
    selfhosted-secrets
    ;
in
{
  flake.modules.nixos."hosts/fium" =
    { lib, pkgs, ... }:
    {
      imports = [
        ../../hosts/fium/disko-config.nix
        hermes-vm
        ilofan
        kubernetes-server
        selfhosted
        selfhosted-secrets
      ];

      hardware.facter.reportPath = ../../hosts/fium/facter.json;

      # iLO 4 of this ProLiant ML310e Gen8 v2. Both keys are public.
      services.ilofan.settings = {
        host = "192.168.1.148";
        username = "Administrator";
        hostKey = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDR2h9lzGl0uVI/iXmxkc3i3oLWgEoc/Y62Lo2vtKpFKkVv8H6GdEPAfJLtbrrOvWauhjMbY8OsFiHsrFFPTe5ukQS437DT8369y87GmjYPo8295dDh5c+4oLo0YBhUOq9HlmGHHv7jv9r3LGCgKT+L0AmsNxxotMxJaa6enAugQrWzepyrbKHwFOGrk+lo4HPX/h0/dAvFE97Gv++j80HdpXM0nRg2u3w2B+6zS3ZY7BrX/xXDZ49ANkVWhgdxnG80VFP2VxcNWsYTI0XWA+e48g6OzGIizd3tGsE774pxumkvNGjslgR0lf7w5/rjBEhKQbIonWqciT7Uyd39Xly/";
        tlsFingerprint = "2D:F7:54:F6:D9:2D:2E:DC:41:18:FB:0D:B8:B8:0F:9D:39:AC:8F:72:EA:E0:C0:98:8D:18:72:3B:69:7F:F0:FF";
        mode = "control";
        # Very quiet: hold the 9 % floor until the CPU or inlet gets warm.
        # Warning and danger thresholds still raise the fans.
        curves = {
          "02-CPU" = [
            {
              temp = 50;
              percent = 9;
            }
            {
              temp = 54;
              percent = 15;
            }
            {
              temp = 58;
              percent = 30;
            }
          ];
          "01-Inlet Ambient" = [
            {
              temp = 28;
              percent = 9;
            }
            {
              temp = 31;
              percent = 15;
            }
            {
              temp = 34;
              percent = 30;
            }
          ];
        };
      };

      selfhosted.web = {
        domain = "kevinpita.com";
        tailscaleIPv4 = "100.85.41.60";
      };

      services.healthcheckPing.enable = true;

      boot.loader.grub = {
        efiSupport = false;
        theme = null;
      };

      services.zfs.autoScrub = {
        enable = true;
        interval = "Sun *-*-* 04:00:00";
        # An empty list includes every imported pool.
        pools = [ ];
      };
      services.zfs.trim.enable = false;

      # Cap ZFS ARC at 4 GiB, enable compressed swap in RAM, and lower swappiness.
      boot.extraModprobeConfig = "options zfs zfs_arc_max=4294967296";
      boot.kernelParams = [
        "zswap.enabled=1"
        "zswap.compressor=zstd"
        "zswap.max_pool_percent=20"
        "zswap.shrinker_enabled=1"
      ];
      boot.kernel.sysctl."vm.swappiness" = 10;

      # The root SSD runs on SATA IDE; disable inline discard and rely on weekly fstrim.
      fileSystems = lib.genAttrs [ "/" "/home" "/nix" "/.swapvol" ] (_: {
        options = [ "nodiscard" ];
      });

      # Keep hermes VM memory out of swap and cap interactive user sessions so
      # systemd-oomd can reclaim runaway user processes before services starve.
      systemd.services.incus.serviceConfig.MemoryLow = "8G";
      systemd.slices.user.sliceConfig.MemoryHigh = "16G";

      systemd.services.eno1-tuning = {
        description = "Tune eno1 offload features and RX ring size";
        after = [
          "sys-subsystem-net-devices-eno1.device"
          "network-addresses-eno1.service"
        ];
        wants = [ "sys-subsystem-net-devices-eno1.device" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          ${lib.getExe pkgs.ethtool} -K eno1 rx-udp-gro-forwarding on rx-gro-list off
          rc=0
          ${lib.getExe pkgs.ethtool} -G eno1 rx 1024 || rc=$?
          # ethtool exits 80 when the ring size is already set to the requested value.
          if [ "$rc" -ne 0 ] && [ "$rc" -ne 80 ]; then
            exit "$rc"
          fi
        '';
      };

      # Add weekly extended tests to the shared daily short tests.
      # Keep extended tests away from the Sunday ZFS scrub.
      services.smartd.defaults.monitored = "-a -s (S/../.././01|L/../../3/02)";

      boot.supportedFilesystems = [ "zfs" ];
      boot.zfs = {
        devNodes = "/dev/disk/by-id";
        extraPools = [
          "downloads"
          "seagate3x4"
        ];
        forceImportAll = false;
        forceImportRoot = false;
      };
      networking = {
        hostId = "44dc8051";
        networkmanager.enable = false;
        useDHCP = false;
        interfaces.eno1.ipv4.addresses = [
          {
            address = "192.168.1.110";
            prefixLength = 24;
          }
        ];
        defaultGateway = "192.168.1.1";
      };
    };
}
