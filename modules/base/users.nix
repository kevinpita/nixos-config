{
  flake.modules.nixos.base =
    {
      lib,
      username,
      config,
      ciMode,
      ...
    }:
    {
      # Keep users immutable on real hosts; ciMode omits the sops password file.
      users.mutableUsers = ciMode;

      users.users.${username} = lib.optionalAttrs (!ciMode) {
        hashedPasswordFile = config.sops.secrets."user-password".path;
      };

      # Restrict execution of the setuid sudo wrapper to @wheel.
      security.sudo.execWheelOnly = true;
    };

  flake.modules.nixos.cli =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      hmHome = config.home-manager.users.${username}.home;
      checkHmGeneration = pkgs.writeShellScript "check-hm-generation" ''
        current=$(${lib.getExe' pkgs.coreutils "readlink"} -e -- ${lib.escapeShellArg "${hmHome.homeDirectory}/.local/state/home-manager/gcroots/current-home"} 2>/dev/null || true)
        [ "$current" != ${lib.escapeShellArg (toString hmHome.activationPackage)} ]
      '';
    in
    {
      users.users.${username} = {
        useDefaultShell = true;
        isNormalUser = true;
        extraGroups = [ "wheel" ];
      };

      # Skip re-running Home Manager on boot when the current generation is
      # already active so it does not block login. Switches and rollbacks change
      # activationPackage and still run normally.
      systemd.services."home-manager-${username}".serviceConfig.ExecCondition = "${checkHmGeneration}";

      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        backupFileExtension = "bak";
        users.${username} =
          {
            config,
            lib,
            pkgs,
            ...
          }:
          {
            home = {
              username = "${username}";
              homeDirectory = "/home/${username}";
              stateVersion = "26.05";
            };
            programs.home-manager.enable = true;

            programs.ssh = {
              enable = true;
              enableDefaultConfig = false;
              includes = [ "config.d/*.conf" ];
              settings = {
                "github.com" = {
                  IdentityFile = "~/.ssh/id_ed25519";
                  IdentitiesOnly = true;
                };
              };
            };

            # OpenSSH rejects store files when a sandbox does not map the store owner's UID.
            home.file.".ssh/config".enable = false;
            home.activation.installSshConfig =
              let
                installConfig = pkgs.writeShellScript "install-ssh-config" ''
                  set -e
                  install -d -m 700 -- "$1"
                  tmp=$(mktemp -- "$1/.config.XXXXXX")
                  trap 'rm -f -- "$tmp"' EXIT
                  install -m 600 -- ${lib.escapeShellArg config.home.file.".ssh/config".source} "$tmp"
                  mv -fT -- "$tmp" "$1/config"
                '';
              in
              lib.hm.dag.entryAfter [ "linkGeneration" ] ''
                run ${installConfig} "$HOME/.ssh"
              '';
          };
      };
    };
}
