import ../disko-btrfs.nix {
  device = "/dev/nvme0n1";
  swapSize = null;
  luks = false;
  automountBoot = false;
}
