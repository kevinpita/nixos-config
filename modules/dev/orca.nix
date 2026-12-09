let
  port = 6768;
  common =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    {
      home-manager.users.${username}.home.file = lib.listToAttrs (
        map (
          name:
          lib.nameValuePair ".agents/skills/${name}" {
            source = "${pkgs.orca-agent-skills}/${name}";
          }
        ) pkgs.orca-agent-skills.skillNames
      );
      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        port
      ];
    };
in
{
  flake.modules.nixos.workstation =
    {
      config,
      hostname,
      hostsWithRole,
      lib,
      pkgs,
      tailnetDomain,
      username,
      ...
    }:
    let
      servers = map (name: "${name}.${tailnetDomain}") (
        lib.filter (name: name != hostname) (hostsWithRole "server")
      );
      linkServers = pkgs.writeShellApplication {
        name = "orca-link-servers";
        runtimeInputs = with pkgs; [
          jq
          netcat-openbsd
          nodejs_24
          openssh
        ];
        text = builtins.readFile ./orca-link-servers.sh;
      };
      # Compares the live configuration with orca/settings.json, or copies it there.
      settings = pkgs.writeShellApplication {
        name = "orca-settings";
        runtimeInputs = with pkgs; [
          diffutils
          jq
          sqlite
        ];
        text = ''
          repo=${lib.escapeShellArg config.programs.nh.flake}
          ${builtins.readFile ./orca-settings.sh}
        '';
      };
    in
    {
      imports = [ common ];

      environment.systemPackages = [
        pkgs.orca-desktop
        settings
      ];
      home-manager.users.${username} =
        { config, lib, ... }:
        {
          xdg.configFile."orca/nix-settings.json".source = ../../orca/settings.json;

          # Register the CLI the way Orca's "Install CLI & Skills" does, so the
          # feature tip and Settings see it as installed. Orca compares the
          # readlink target with its launcher, so home.file links through the
          # Nix store do not count. The skills come from the common module.
          home.activation.registerOrcaCli = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run mkdir -p $VERBOSE_ARG "${config.home.homeDirectory}/.local/bin"
            run ln -sfn $VERBOSE_ARG ${pkgs.orca-desktop.cliLauncher} \
              "${config.home.homeDirectory}/.local/bin/orca-ide"
          '';

          systemd.user.services.orca-link-servers = lib.mkIf (servers != [ ]) {
            Unit = {
              Description = "Pair Orca with NixOS servers over Tailscale SSH";
              StartLimitIntervalSec = 0;
            };
            Service = {
              Type = "oneshot";
              ExecStart = "${lib.getExe linkServers} ${pkgs.orca-desktop.cliEntry} ${username} ${toString port} ${lib.concatStringsSep " " servers}";
              Restart = "on-failure";
              RestartSec = "5min";
              TimeoutStartSec = "2min";
              UMask = "0077";
            };
            Install.WantedBy = [ "default.target" ];
          };
        };
    };

  flake.modules.nixos.server =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      serve = pkgs.writeShellApplication {
        name = "orca-serve-tailnet";
        runtimeInputs = [ config.services.tailscale.package ];
        text = ''
          address=$(tailscale ip -4)
          exec ${lib.getExe pkgs.orca-server} serve --supervise --no-pairing --refuse-public \
            --bind "$address" --port ${toString port}
        '';
      };
    in
    {
      imports = [ common ];

      environment.systemPackages = [ pkgs.orca-server ];
      systemd.user.services.orca-server = {
        description = "Headless Orca runtime on Tailscale";
        wantedBy = [ "default.target" ];
        unitConfig = {
          ConditionUser = username;
          StartLimitIntervalSec = 0;
        };
        serviceConfig = {
          ExecStart = lib.getExe serve;
          Restart = "on-failure";
          RestartSec = "15s";
          UMask = "0077";
        };
      };
    };
}
