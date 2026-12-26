{
  flake.modules.nixos.tailscale =
    {
      username,
      ...
    }:
    {
      services.tailscale = {
        enable = true;
        openFirewall = true;
        # Avoid uploading telemetry logs during shutdown, which stalls poweroff.
        extraDaemonFlags = [ "--no-logs-no-support" ];
        extraSetFlags = [
          "--operator=${username}"
          "--ssh"
          "--accept-routes"
        ];
      };
    };

  flake.modules.nixos.workstation = {
    services.tailscale.useRoutingFeatures = "client";
  };

  flake.modules.nixos.server =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      services.tailscale = {
        authKeyFile = "/var/lib/tailscale/bootstrap-auth-key";
        useRoutingFeatures = "both";
        extraSetFlags = lib.mkAfter [ "--advertise-exit-node" ];
        # `tailscale up` rejects omitting non-default prefs, so re-authentication must repeat them.
        extraUpFlags = config.services.tailscale.extraSetFlags;
      };

      systemd.services.tailscaled-autoconnect = {
        unitConfig.ConditionPathExists = config.services.tailscale.authKeyFile;
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = "30s";
          TimeoutStartSec = "120s";
        };
        postStart = ''
          tailscale status --json --peers=false | jq -e '.BackendState == "Running"' > /dev/null
          ${pkgs.coreutils}/bin/rm -f -- ${lib.escapeShellArg config.services.tailscale.authKeyFile}
        '';
      };

      # Enable UDP GRO forwarding on the default route interface for exit-node
      # throughput (https://tailscale.com/kb/1320/performance-best-practices).
      systemd.services.tailscale-udp-gro = {
        description = "Enable UDP GRO forwarding on the default network interface for Tailscale";
        wantedBy = [ "multi-user.target" ];
        after = [
          "network-online.target"
          "tailscaled.service"
        ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe (
            pkgs.writeShellApplication {
              name = "tailscale-udp-gro";
              runtimeInputs = [
                pkgs.ethtool
                pkgs.gawk
                pkgs.iproute2
              ];
              text = ''
                dev=$(
                  { ip -o route show default || true; ip -6 -o route show default || true; } \
                    | awk -v ts=${lib.escapeShellArg config.services.tailscale.interfaceName} \
                      'dev == "" { for (i = 1; i < NF; i++) if ($i == "dev" && $(i + 1) != ts) { dev = $(i + 1); break } } END { print dev }'
                )
                if [[ -z "$dev" ]]; then
                  echo "No default route interface found; skipping UDP GRO configuration"
                  exit 0
                fi
                ethtool -K "$dev" rx-udp-gro-forwarding on rx-gro-list off || \
                  echo "UDP GRO forwarding offload not supported on $dev; ignoring"
              '';
            }
          );
        };
      };
    };
}
