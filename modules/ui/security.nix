{
  flake.modules.nixos.security =
    { pkgs, username, ... }:
    {
      services.gnome.gcr-ssh-agent.enable = false;
      services.gnome.gnome-keyring.enable = true;

      nixpkgs.overlays = [
        (_final: prev: {
          gnome-keyring = prev.gnome-keyring.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [
              ../../packages/gnome-keyring/escape-multiline-secrets.patch
            ];
          });
        })
      ];

      home-manager.users.${username}.home.packages = with pkgs; [
        # Password managers
        proton-pass

        # Security keys
        yubikey-manager

        proton-vpn
      ];
    };
}
