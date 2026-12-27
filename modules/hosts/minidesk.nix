{ config, ... }:
{
  flake.modules.nixos."hosts/minidesk" =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    let
      herdrAutoTabs = pkgs.writeShellApplication {
        name = "herdr-auto-tabs";
        runtimeInputs = with pkgs; [
          herdr-core
          jq
        ];
        text = ''
          hc events --json | jq --unbuffered -r '
            if has("terminals") then "ready"
            elif .method == "event" and .params.type == "created" then
              .params
              | select(.terminal | contains("/") | not)
              | select((.data.labels["herdr.space"] // "") == "")
              | .terminal
            else empty end
          ' | while IFS= read -r address; do
            if [[ "$address" == ready ]]; then
              echo "Watching new local Herdr terminals"
            else
              hc label "$address" herdr.space=sp-hc "herdr.tab=tb-hc-$address" >/dev/null || continue
            fi
          done
        '';
      };
    in
    {
      imports = [
        ../../hosts/minidesk/disko-config.nix

        config.flake.modules.nixos.adguard-dns
        config.flake.modules.nixos.aws
        config.flake.modules.nixos.buildbot-ci
        config.flake.modules.nixos.development
        config.flake.modules.nixos.herdr-ssh-client
        config.flake.modules.nixos.incus
        config.flake.modules.nixos.kubernetes-client
        config.flake.modules.nixos.nix-cache-server
        config.flake.modules.nixos.server
        config.flake.modules.nixos.work-cloud
        config.flake.modules.nixos.work-github
      ];

      hardware.facter.reportPath = ../../hosts/minidesk/facter.json;

      home-manager.users.${username}.systemd.user.services.herdr-auto-tabs = {
        Unit.Description = "Place new Herdr Core terminals in desktop tabs";
        Service = {
          ExecStart = lib.getExe herdrAutoTabs;
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = [ "default.target" ];
      };

      # Rakazo needs Docker API 1.45+ for volume subpaths. Keep Podman running,
      # but let Docker own its CLI name. Clients select the engine by socket.
      virtualisation.podman.dockerCompat = lib.mkForce false;
      virtualisation.docker.rootless.enable = true;

      # The other hosts read their omp logins from this host.
      omp.authBroker.enable = true;

      nixCache.publicKey = "minidesk-cache-1:Q0NVmlTFd/tgNBsgCvIbMDu0YbyTwljuAStnX5d005s=";

      # Secondary tailnet DNS server (pairs with fium for zero-downtime failover).
      services.adguardDns.bindAddress = "100.107.75.102";

      services.buildbotCi = {
        enable = true;
        githubAppId = 6411795;
        webhookDomain = "buildbot-webhook.kevinpita.com";
        cloudflareTunnelId = "f3090965-fc4a-41df-bdbb-46d076a76d2b";
      };

      # Load the motherboard Super I/O sensor driver for fan/temperature telemetry.
      boot = {
        kernelModules = [ "nct6775" ];
        # Tune virtual memory for zram-only swap: prefer compressing anonymous
        # pages over evicting page cache, disable swap readahead, and keep
        # background reclamation smooth.
        kernel.sysctl = {
          "vm.swappiness" = 150;
          "vm.page-cluster" = 0;
          "vm.watermark_boost_factor" = 0;
          "vm.watermark_scale_factor" = 125;
        };
      };

      zramSwap = {
        enable = true;
        memoryPercent = 50;
        algorithm = "zstd";
      };
    };
}
