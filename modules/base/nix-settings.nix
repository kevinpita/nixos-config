{ inputs, ... }:
{
  flake.modules.nixos.base = {
    hardware.enableAllFirmware = true;
    system.stateVersion = "24.05";
  };

  flake.modules.nixos.cli = { pkgs, username, ... }: {
    imports = [ inputs.nix-index-database.nixosModules.default ];

    # Prebuilt index for nix-locate, the missing-command hint, and comma.
    programs.nix-index-database.comma.enable = true;

    environment.systemPackages = with pkgs; [
      devenv
      dix
      nix-output-monitor
      nvd
    ];

    programs.nh = {
      enable = true;
      clean = {
        enable = true;
        # GRUB lists 5 generations. Keep one root per direnv project, so its
        # environment is not rebuilt after each clean.
        extraArgs = "--keep 5 --keep-one";
      };
      flake = "/home/${username}/nixos-config";
    };

    nix = {
      settings = {
        auto-optimise-store = true;
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        extra-substituters = [ "https://kevinpita.cachix.org" ];
        extra-trusted-public-keys = [
          "kevinpita.cachix.org-1:Cu9UtCDSfDq3/WDnI7N1N/LzAh90SPS+1R+nWao/hz0="
        ];
        trusted-users = [ "@wheel" ];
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
