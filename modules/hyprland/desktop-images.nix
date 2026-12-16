{
  flake.modules.nixos.hyprland =
    {
      pkgs,
      username,
      ...
    }:
    let
      nixosWallpapers = pkgs.symlinkJoin {
        name = "nixos-wallpapers";
        paths = with pkgs.nixos-artwork.wallpapers; [
          catppuccin-mocha
          dracula
          gradient-grey
          moonscape
          mosaic-blue
          nineish-dark-gray
          waterfall
          watersplash
        ];
      };
      profileImages = pkgs.runCommand "profile-images" { } ''
        mkdir -p "$out"
        cp ${pkgs.gnome-control-center}/share/pixmaps/faces/* "$out/"
      '';
    in
    {
      home-manager.users.${username} =
        { lib, ... }:
        {
          # Pictures can point to an optional disk. Do not create it on the root filesystem.
          home.activation.linkDesktopImages = lib.hm.dag.entryAfter [ "linkUserDirs" ] ''
            if [[ -d "$HOME/Pictures" ]]; then
              run mkdir -p "$HOME/Pictures/Wallpapers"
              if [[ -L "$HOME/Pictures/Avatars" || ! -e "$HOME/Pictures/Avatars" ]]; then
                run ln -sfT "${profileImages}" "$HOME/Pictures/Avatars"
              fi
              if [[ -L "$HOME/Pictures/Wallpapers/NixOS" || ! -e "$HOME/Pictures/Wallpapers/NixOS" ]]; then
                run ln -sfT "${nixosWallpapers}/share/backgrounds/nixos" "$HOME/Pictures/Wallpapers/NixOS"
              fi
            fi
          '';
        };
    };
}
