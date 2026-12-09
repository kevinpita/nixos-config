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
        # The first host to log in registers the shared account. The unit
        # below accepts traffic only from the tailnet.
        openRegistration = true;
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
      # The pin is only for the time that nixpkgs is behind it. The cache
      # host sees this failure first, when it builds with updated inputs.
      assertions = [
        {
          assertion = lib.versionOlder pkgs.atuin.version pkgs.atuin-next.version;
          message = "nixpkgs has atuin ${pkgs.atuin.version}, so the atuin-next pin (${pkgs.atuin-next.version}) is obsolete. Delete packages/atuin, its entries in modules/packages.nix and scripts/pins.sh, and the `package` line and this assertion in modules/selfhosted/atuin.nix. Update flake.lock in the same commit, because the lock on main still has the older atuin.";
        }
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
          # `atuin resume` opens a thread on any host. Threads for the
          # Antigravity CLI need this package.
          package = pkgs.atuin-next;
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
