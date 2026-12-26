# Shared GPT layout with UEFI or BIOS boot and Btrfs subvolumes for
# root/home/nix plus an optional swapfile subvolume, optionally wrapped in LUKS.
{
  device,
  swapSize ? null,
  luks ? true,
  efi ? true,
  automountBoot ? true,
}:
let
  btrfs = {
    type = "btrfs";
    extraArgs = [ "-f" ];
    subvolumes = {
      "/root" = {
        mountpoint = "/";
        mountOptions = [
          "compress=zstd"
          "noatime"
        ];
      };
      "/home" = {
        mountpoint = "/home";
        mountOptions = [
          "compress=zstd"
          "noatime"
        ];
      };
      "/nix" = {
        mountpoint = "/nix";
        mountOptions = [
          "compress=zstd"
          "noatime"
        ];
      };
    }
    // (
      if swapSize != null then
        {
          "/swap" = {
            mountpoint = "/.swapvol";
            mountOptions = [ "noatime" ];
            swap.swapfile.size = swapSize;
          };
        }
      else
        { }
    );
  };
in
{
  disko.devices.disk.main = {
    type = "disk";
    inherit device;
    content = {
      type = "gpt";
      partitions =
        (
          if efi then
            {
              ESP = {
                size = "512M";
                type = "EF00";
                content = {
                  type = "filesystem";
                  format = "vfat";
                  mountpoint = "/boot";
                  mountOptions = [
                    "defaults"
                    "umask=0077"
                  ];
                };
              };
            }
          else
            {
              bios = {
                size = "1M";
                type = "EF02";
              };
            }
        )
        // (
          if luks then
            {
              luks = {
                size = "100%";
                content = {
                  type = "luks";
                  name = "crypted";
                  askPassword = true;
                  settings = {
                    allowDiscards = true;
                  };
                  content = btrfs;
                };
              };
            }
          else
            {
              root = {
                size = "100%";
                content = btrfs;
              };
            }
        );
    };
  };

  fileSystems = {
    # Mount alongside / and /nix in the initrd so stage 2 does not wait for udev
    # to re-probe the block device before reaching local-fs.target.
    "/home".neededForBoot = true;
  }
  // (
    if swapSize != null then
      {
        "/.swapvol".neededForBoot = true;
      }
    else
      { }
  )
  // (
    if efi then
      {
        # Skip boot-time fsck on the ESP, and optionally automount it on demand.
        "/boot" = {
          noCheck = true;
        }
        // (
          if automountBoot then
            {
              options = [
                "noauto"
                "x-systemd.automount"
                "x-systemd.idle-timeout=60"
              ];
            }
          else
            { }
        );
      }
    else
      { }
  );
}
