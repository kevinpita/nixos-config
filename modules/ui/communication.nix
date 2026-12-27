{
  flake.modules.nixos.communication =
    {
      pkgs,
      username,
      ...
    }:
    {
      home-manager.users.${username} = {
        home.packages = with pkgs; [
          fractal
          slack
          telegram-desktop
        ];

        xdg.mimeApps.defaultApplications = {
          "x-scheme-handler/matrix" = "org.gnome.Fractal.desktop";
          "x-scheme-handler/tg" = "org.telegram.desktop.desktop";
          "x-scheme-handler/tonsite" = "org.telegram.desktop.desktop";
        };
      };
    };
}
