{ config, ... }:
{
  flake.modules.nixos.base = {
    imports = [ config.flake.modules.nixos.cli ];
  };

  flake.modules.nixos.workstation = {
    services.fwupd.enable = true;
  };

  # The command-line environment of every host. It holds no secret, no
  # tailnet access, and no hardware setting, so the `ephemeral` role imports
  # it without `base`.
  flake.modules.nixos.cli =
    { pkgs, ... }:
    {
      imports = with config.flake.modules.nixos; [
        ai
        git
      ];

      programs.ssh.startAgent = true;

      wrappers.neovim.enable = true;
      environment.variables.EDITOR = "nvim";

      environment.systemPackages = with pkgs; [
        # Archives and compression
        lz4
        unzip
        zip

        # Files and search
        bast
        bat
        fzf
        ink
        lazyrsync
        moreutils
        rclone
        ripgrep
        tree

        # Hardware and system monitoring
        btop
        dmidecode
        dysk
        fastfetch
        gdu
        i2c-tools
        lm_sensors
        lsof
        pciutils
        smartmontools

        # Scripting and structured data
        jq
        just
        yq-go

        # Security
        apacheHttpd # Provides htpasswd
        openssl

        # Terminals
        screen
      ];
    };
}
