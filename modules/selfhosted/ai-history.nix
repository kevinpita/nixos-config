{ config, lib, ... }:
let
  port = 8767;
  hosts = config.flake.nixosConfigurations;
  hostWith =
    predicate:
    lib.findSingle (
      name: predicate hosts.${name}.config
    ) (throw "Missing AI usage host") (throw "Multiple AI usage hosts") (lib.attrNames hosts);
  server = hostWith (host: host.aiHistory.server or false);
  broker = hostWith (host: host.omp.authBroker.enable or false);
  history =
    pkgs:
    "${pkgs.python3.withPackages (ps: [ ps.aiohttp ])}/bin/python3 -Es ${../../omp/usage}/history.py";
in
{
  flake.modules.nixos.selfhosted =
    {
      config,
      pkgs,
      hostsWithRole,
      tailnetDomain,
      ...
    }:
    let
      peers = lib.genAttrs (hostsWithRole "workstation" ++ hostsWithRole "server") (
        name: if name == server then "127.0.0.1" else "${name}.${tailnetDomain}"
      );
    in
    {
      aiHistory.server = true;
      assertions = [
        {
          assertion = config.services.tailscale.enable && config.networking.firewall.enable;
          message = "AI history requires Tailscale and the host firewall.";
        }
      ];
      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        port
      ];
      users.groups.ai-history = { };
      users.users.ai-history = {
        isSystemUser = true;
        group = "ai-history";
      };
      systemd.services.grafana = {
        after = [ "ai-history.service" ];
        serviceConfig.SupplementaryGroups = [ "ai-history" ];
      };
      services.grafana = {
        declarativePlugins = [ pkgs.grafanaPlugins.frser-sqlite-datasource ];
        provision.datasources.settings.datasources = [
          {
            name = "AI history";
            uid = "ai-history";
            type = "frser-sqlite-datasource";
            access = "proxy";
            editable = false;
            jsonData = {
              path = "/var/lib/ai-history/history.db";
              pathOptions = "mode=ro&_pragma=query_only(1)";
              attachLimit = 0;
            };
          }
        ];
      };
      systemd.services.ai-history = {
        description = "Store daily AI token counts and weekly quota samples";
        wantedBy = [ "multi-user.target" ];
        after = [ "tailscaled.service" ];
        wants = [ "tailscaled.service" ];
        serviceConfig = {
          User = "ai-history";
          Group = "ai-history";
          StateDirectory = "ai-history";
          StateDirectoryMode = "0750";
          UMask = "0027";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          PrivateTmp = true;
          ProtectHome = true;
          PrivateDevices = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          CapabilityBoundingSet = "";
          LockPersonality = true;
          # Python's asyncio event loop requires AF_UNIX for its wakeup self-pipe.
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
          RestrictNetworkInterfaces = [
            "lo"
            config.services.tailscale.interfaceName
          ];
          ExecStart = "${history pkgs} serve --port ${toString port} --db /var/lib/ai-history/history.db --broker ${broker} --peers ${lib.escapeShellArg (builtins.toJSON peers)}";
          Restart = "on-failure";
        };
      };
    };

  flake.modules.nixos.base =
    {
      config,
      pkgs,
      username,
      hostname,
      tailnetDomain,
      ...
    }:
    let
      address = if hostname == server then "127.0.0.1" else "${server}.${tailnetDomain}";
    in
    {
      options.aiHistory = {
        server = lib.mkEnableOption "the private AI history service";
        url = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          default = "http://${address}:${toString port}/v1/history/${hostname}";
          description = "AI history endpoint for this machine.";
        };
      };
      config = {
        systemd.services.ai-history-sync = {
          description = "Sync local AI usage with the private history service";
          after = [
            "tailscaled.service"
          ]
          ++ lib.optional config.omp.authBroker.enable "omp-usage-tracking.service"
          ++ lib.optional config.aiHistory.server "ai-history.service";
          environment.HOME = config.users.users.${username}.home;
          serviceConfig = {
            Type = "oneshot";
            User = username;
            Nice = 10;
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ReadWritePaths = [ "-${config.users.users.${username}.home}/.omp" ];
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            PrivateTmp = true;
            # Python's asyncio event loop requires AF_UNIX for its wakeup self-pipe.
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
            ];
            TimeoutStartSec = "4min";
            ExecStart =
              "${history pkgs} sync --url ${config.aiHistory.url} --omp ${lib.getExe' config.programs.omp.package "omp"} --ccusage ${lib.getExe pkgs.ccusage}"
              + lib.optionalString config.omp.authBroker.enable " --quota-file /var/lib/omp-usage-tracking/usage.json";
          };
        };
        systemd.timers.ai-history-sync = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "90s";
            OnUnitActiveSec = "5min";
            AccuracySec = "10s";
          };
        };
      };
    };
}
