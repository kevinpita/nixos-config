import ../disko-btrfs.nix {
  device = "/dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_1TB_S6P7NJ0R822936L";
  swapSize = null;
  luks = false;
  automountBoot = false;
}
