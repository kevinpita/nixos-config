{ inputs, ... }:
{
  flake.modules.nixos.hyprland =
    {
      pkgs,
      username,
      ...
    }:
    let
      dankCalendarAgendaSource = pkgs.fetchFromGitHub {
        owner = "arqueon";
        repo = "dms-dankcalendar";
        rev = "287c09577471564400532e8eea4f081afe3d0ea7";
        hash = "sha256-6TFzJjyj4QbBg3D/Q9LCADTJkfF/JNFyxzQPP4g96e4=";
      };
      dankCalendarAgenda = pkgs.applyPatches {
        name = "dms-dankcalendar";
        src = dankCalendarAgendaSource;
        patches = [ ../../hyprland/patches/dank-calendar-hide-tooltip-on-click.patch ];
      };
    in
    {
      programs.nixos-hyprland.dmsPlugins.dankCalendarAgenda = dankCalendarAgenda;

      home-manager.sharedModules = [ inputs.dankcalendar.homeModules.default ];

      home-manager.users.${username} = {
        programs.dank-calendar = {
          enable = true;
          package = pkgs.dux-calendar;
          systemd = {
            enable = true;
            target = "graphical-session.target";
          };
        };

        home.packages = [ pkgs.jq ];

        systemd.user.services.dms.Unit = {
          After = [ "dcal.service" ];
          Wants = [ "dcal.service" ];
        };
      };
    };
}
