{ config, ... }:
{
  flake.modules.nixos."hosts/amdep" =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    let
      # Bulk folders that do not need the speed of the NVMe.
      datosDirs = {
        download = "/storage/datos/Downloads";
        music = "/storage/datos/Music";
        videos = "/storage/datos/Videos";
      };
    in
    {
      imports = [
        ../../hosts/amdep/disko-config.nix
        ../../hosts/amdep/hardware-configuration.nix

        config.flake.modules.nixos.desktop
        config.flake.modules.nixos.herdr-ssh-client
        config.flake.modules.nixos.qemu
        config.flake.modules.nixos.reverse-engineering
      ];

      environment.etc."crypttab".text = ''
        datos /dev/disk/by-id/ata-ST2000DM008-2FR102_WFL3CGKJ-part1 none luks,nofail,x-systemd.device-timeout=15s
      '';

      fileSystems."/storage/datos" = {
        device = "/dev/mapper/datos";
        fsType = "btrfs";
        options = [
          "nofail"
          "noatime"
          "compress=zstd"
        ];
      };

      # The disk is optional at boot, so set up its folders only when it is
      # mounted. A tmpfiles rule would create them on the root disk without it.
      systemd.services.datos-user-dirs = {
        description = "Give ${username} /storage/datos and its user folders";
        wantedBy = [ "multi-user.target" ];
        after = [ "storage-datos.mount" ];
        unitConfig.ConditionPathIsMountPoint = "/storage/datos";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = [
            # The whole disk belongs to the user.
            "${lib.getExe' pkgs.coreutils "install"} -d -m 0755 -o ${username} -g users /storage/datos"
            # Private, like the home folder that held them.
            "${lib.getExe' pkgs.coreutils "install"} -d -m 0700 -o ${username} -g users ${lib.concatStringsSep " " (lib.attrValues datosDirs)}"
          ];
        };
      };

      home-manager.users.${username} = {
        xdg.userDirs = datosDirs // {
          # Home Manager cannot create folders on the disk, and must not fail when it is absent.
          createDirectories = lib.mkForce false;
        };

        # Some applications use paths under $HOME instead of the XDG user directories.
        systemd.user.tmpfiles.rules = [
          "L %h/Downloads - - - - ${datosDirs.download}"
          "L %h/Music - - - - ${datosDirs.music}"
        ];
      };

      hardware.bluetooth.enable = true;

      boot.kernelPackages = pkgs.linuxPackages_latest;

      boot.loader.grub.useOSProber = true;

      # A short press of the case power button does nothing. A long press
      # still cuts the power in firmware.
      services.logind.settings.Login.HandlePowerKey = "ignore";
    };
}
