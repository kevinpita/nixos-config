{
  flake.modules.nixos.podman =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    {
      virtualisation.podman = {
        enable = true;
        dockerCompat = true;
      };

      # The NixOS Podman module enables both system and user sockets by default.
      systemd.services.podman.enable = false;
      systemd.sockets.podman.enable = false;

      # Prune rootless storage weekly without touching volumes. NixOS's
      # virtualisation.podman.autoPrune targets the root daemon disabled above.
      systemd.user.services.podman-prune = {
        description = "Prune rootless Podman resources";
        unitConfig.ConditionUser = username;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${lib.getExe config.virtualisation.podman.package} system prune -f --all --filter=until=168h";
          IOSchedulingClass = "idle";
          Nice = 19;
        };
      };

      systemd.user.timers.podman-prune = {
        description = "Weekly rootless Podman prune";
        wantedBy = [ "timers.target" ];
        unitConfig.ConditionUser = username;
        timerConfig = {
          OnCalendar = "weekly";
          Persistent = true;
          RandomizedDelaySec = "30m";
        };
      };

      users.users.${username}.linger = true;

      home-manager.users.${username}.home.sessionVariables.DOCKER_HOST =
        "unix://\${XDG_RUNTIME_DIR}/podman/podman.sock";

      environment.systemPackages = with pkgs; [
        lazydocker
        podman-compose
      ];
    };
}
