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
      users.users.${username} = lib.optionalAttrs (!ciMode) {
        hashedPasswordFile = config.sops.secrets."user-password".path;
      };
    };

  flake.modules.nixos.cli =
    { username, ... }:
    {
      users.users.${username} = {
        useDefaultShell = true;
        isNormalUser = true;
        extraGroups = [ "wheel" ];
      };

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
              enableNixpkgsReleaseCheck = false;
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
