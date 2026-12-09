{
  flake.modules.nixos.base =
    { username, ... }:
    {
      # The daily systemd-tmpfiles-clean user timer applies these rules. They
      # remove files that did not change for 30 days, and only in caches that
      # their programs rebuild. Other folders in ~/.cache hold data, for
      # example the local history of the JetBrains IDEs.
      home-manager.users.${username}.systemd.user.tmpfiles.rules =
        map (cache: "e %C/${cache} - - - 30d")
          [
            "BraveSoftware"
            "appimage-run"
            "epiphany"
            "go-build"
            "google-chrome"
            "mesa_shader_cache"
            "mozilla"
            "pip"
            "thumbnails"
            "tracker3"
          ];
    };

  flake.modules.nixos.workstation =
    { pkgs, username, ... }:
    {
      home-manager.users.${username}.systemd.user = {
        services.trash-empty = {
          Unit.Description = "Remove files that are in the Trash for 30 days";
          Service = {
            Type = "oneshot";
            ExecStart = "${pkgs.trash-cli}/bin/trash-empty -f 30";
          };
        };
        timers.trash-empty = {
          Unit.Description = "Remove old files from the Trash every week";
          Timer = {
            OnCalendar = "weekly";
            Persistent = true;
          };
          Install.WantedBy = [ "timers.target" ];
        };
      };
    };
}
