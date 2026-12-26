{
  flake.modules.nixos.base = {
    # Every host has a Btrfs root from hosts/disko-btrfs.nix. NixOS scrubs each
    # Btrfs device in fileSystems once, so subvolume mounts add no extra scrub.
    services.btrfs.autoScrub = {
      enable = true;
      interval = "Sat *-*-* 03:00:00";
    };

    # Stagger weekly TRIM away from btrfs-scrub and nh-clean.
    services.fstrim = {
      enable = true;
      interval = "Tue *-*-* 03:00:00";
    };
    systemd.services.fstrim.serviceConfig = {
      IOSchedulingClass = "idle";
      Nice = 19;
    };
  };

  # Keep an overdue weekly run out of the first minutes after boot. The key is
  # the template: a "btrfs-scrub@-" timer would replace it, not extend it.
  flake.modules.nixos.workstation = {
    systemd.timers."btrfs-scrub@".timerConfig.RandomizedDelaySec = "1h";
  };
}
