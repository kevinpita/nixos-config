{
  flake.modules.nixos.productivity =
    { pkgs, username, ... }:
    {
      home-manager.users.${username} = {
        home.packages = [
          pkgs.heynote
          pkgs.obsidian
          pkgs.sioyek
          pkgs.whisp
        ];

        # Without a link to open, show the vault picker instead of the last vault.
        xdg.desktopEntries."md.obsidian.Obsidian" = {
          name = "Obsidian";
          comment = "Knowledge base";
          exec = "${pkgs.writeShellScript "obsidian-launcher" ''
            exec ${pkgs.lib.getExe pkgs.obsidian} "''${@:-obsidian://choose-vault}"
          ''} %u";
          icon = "obsidian";
          categories = [ "Office" ];
          mimeType = [ "x-scheme-handler/obsidian" ];
          settings.StartupWMClass = "md.obsidian.Obsidian";
        };

        xdg.mimeApps.defaultApplications = {
          "application/pdf" = "sioyek.desktop";
          "x-scheme-handler/notion" = "notion-app-enhanced.desktop";
        };
      };
    };
}
