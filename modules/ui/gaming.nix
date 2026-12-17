{
  flake.modules.nixos.gaming =
    {
      pkgs,
      username,
      ...
    }:
    {
      programs.steam.enable = true;

      home-manager.users.${username} =
        { config, lib, ... }:
        {
          home.packages = [
            pkgs.pcsx2
            (pkgs.makeDesktopItem {
              name = "pcsx2-big-picture";
              desktopName = "Juegos PS2";
              exec = "${lib.getExe pkgs.pcsx2} -bigpicture -fullscreen";
              icon = "PCSX2";
              categories = [
                "Game"
                "Emulator"
              ];
            })
          ];

          xdg.configFile."PCSX2/patches" = {
            source = ../../pcsx2/patches;
            recursive = true;
          };

          home.activation.installPCSX2Profiles = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            for profile in ${../../pcsx2/gamesettings}/*.ini; do
              target="${config.xdg.configHome}/PCSX2/gamesettings/''${profile##*/}"
              [ -e "$target" ] || run install -D -m 644 "$profile" "$target"
            done
          '';
        };
    };
}
