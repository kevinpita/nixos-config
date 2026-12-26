{ config, lib, ... }:
let
  # Every host syncs its shell history with the host that runs the server.
  server =
    (lib.findFirst (
      host: host.config.services.atuin.enable
    ) (throw "No host runs the atuin sync server.") (lib.attrValues config.flake.nixosConfigurations))
    .config;
in
{
  flake.modules.nixos.selfhosted =
    { config, ... }:
    {
      assertions = [
        {
          assertion = config.services.tailscale.enable && config.networking.firewall.enable;
          message = "The atuin sync server requires Tailscale and the host firewall.";
        }
      ];

      services.atuin = {
        enable = true;
        host = "0.0.0.0";
        # The shared account is already registered. Keep registration closed.
        openRegistration = false;
        database = {
          createLocally = false;
          uri = "sqlite:///var/lib/atuin/atuin.db";
        };
      };

      systemd.services.atuin = {
        # Start after tailscaled creates the tailnet interface.
        after = [ "tailscaled.service" ];
        wants = [ "tailscaled.service" ];
        serviceConfig = {
          StateDirectory = "atuin";
          # The firewall trusts the cluster interfaces for every port, so
          # the port rule alone does not keep pods out.
          RestrictNetworkInterfaces = [
            "lo"
            config.services.tailscale.interfaceName
          ];
        };
      };

      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        config.services.atuin.port
      ];
    };

  flake.modules.nixos.base =
    {
      config,
      inputs,
      lib,
      pkgs,
      ciMode,
      tailnetDomain,
      username,
      ...
    }:
    let
      login = pkgs.writeShellApplication {
        name = "atuin-login";
        runtimeInputs = [
          config.home-manager.users.${username}.programs.atuin.package
          pkgs.hostname
        ];
        text = builtins.readFile ./atuin-login.sh;
      };
      secret = {
        sopsFile = "${inputs.nixos-secrets}/secrets/common.yaml";
        owner = username;
      };
    in
    {
      # Disable Btrfs copy-on-write on the local Atuin SQLite directory so
      # frequent history and thread writes do not amplify SSD wear.
      systemd.tmpfiles.rules = [
        "h /home/${username}/.local/share/atuin - - - - +C"
      ];

      # The account password and the encryption key that every host shares.
      sops.secrets = lib.mkIf (!ciMode) {
        atuin-password = secret;
        atuin-key = secret;
      };

      home-manager.users.${username} = {
        programs.atuin = {
          # The daemon records the sessions of the coding agents as threads,
          # with their tool calls, and syncs them like the shell history.
          # `atuin resume` opens a thread on any host.
          daemon.enable = true;
          settings = {
            sync_address = "http://${server.networking.hostName}.${tailnetDomain}:${toString server.services.atuin.port}";
            threads.enabled = true;
          };
        };

        systemd.user.services.atuin-login = lib.mkIf (!ciMode) {
          Unit = {
            Description = "Log atuin in to the sync server";
            StartLimitIntervalSec = 0;
          };
          Service = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${lib.getExe login} ${username} ${config.sops.secrets.atuin-password.path} ${config.sops.secrets.atuin-key.path}";
            Restart = "on-failure";
            RestartSec = "5min";
            TimeoutStartSec = "5min";
          };
          Install.WantedBy = [ "default.target" ];
        };
      };
    };
}
