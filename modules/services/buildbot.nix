{
  config,
  inputs,
  lib,
  ...
}:
let
  ciHosts = lib.filterAttrs (
    _: host: lib.elem "workstation" host.config.host.roles || lib.elem "server" host.config.host.roles
  ) config.flake.nixosConfigurations;
in
{
  flake.hydraJobs.x86_64-linux =
    (lib.mapAttrs (_: host: host.config.system.build.toplevel) ciHosts)
    // {
      inherit (config.flake.checks.x86_64-linux) formatting;
    };

  flake.modules.nixos.buildbot-ci =
    {
      config,
      ciMode,
      hostname,
      lib,
      pkgs,
      tailnetDomain,
      ...
    }:
    let
      cfg = config.services.buildbotCi;
      secretPath = name: if ciMode then "/run/secrets/${name}" else config.sops.secrets.${name}.path;
      workersFile =
        if ciMode then
          "/run/secrets/rendered/buildbot-workers.json"
        else
          config.sops.templates."buildbot-workers.json".path;
    in
    {
      imports = [
        inputs.buildbot-nix.nixosModules.buildbot-master
        inputs.buildbot-nix.nixosModules.buildbot-worker
      ];

      options.services.buildbotCi = {
        enable = lib.mkEnableOption "Buildbot Nix CI on this host";

        githubAppId = lib.mkOption {
          type = lib.types.int;
          description = "Numeric GitHub App ID used by buildbot-nix.";
        };

        webhookDomain = lib.mkOption {
          type = lib.types.nonEmptyStr;
          example = "buildbot-webhook.kevinpita.com";
          description = "Public hostname exposed via Cloudflare Tunnel strictly for /change_hook/github.";
        };

        cloudflareTunnelId = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "Cloudflare Tunnel UUID routing GitHub webhooks to buildbot-master.";
        };

        workerCores = lib.mkOption {
          type = lib.types.ints.positive;
          default = 4;
          description = "Number of concurrent buildbot-worker slots on this host.";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = config.services.tailscale.enable && config.networking.firewall.enable;
            message = "buildbot-ci expects Tailscale and the host firewall so the web UI stays tailnet-only.";
          }
        ];

        sops = lib.mkIf (!ciMode) {
          secrets = {
            "buildbot-github-app-key" = { };
            "buildbot-github-webhook-secret" = { };
            "buildbot-worker-password" = { };
            "buildbot-cloudflared-credentials" = { };
            # Reuse this host's GitHub auth key so buildbot-worker can fetch private flake inputs.
            "buildbot-ssh-auth-key" = {
              key = "ssh-auth-key";
              owner = "buildbot-worker";
              mode = "0400";
            };
          };

          templates."buildbot-workers.json".content = builtins.toJSON [
            {
              name = hostname;
              pass = config.sops.placeholder."buildbot-worker-password";
              cores = cfg.workerCores;
            }
          ];
        };

        services.buildbot-nix = {
          # Upstream passes the wrapper flags as one string, which makeWrapper now rejects.
          # Remove this override when buildbot-nix splits them.
          packages.buildbot-effects =
            (config.services.buildbot-nix.packages.python.pkgs.callPackage
              "${inputs.buildbot-nix}/packages/buildbot-effects.nix"
              { }
            ).overridePythonAttrs
              {
                makeWrapperArgs = [
                  "--prefix"
                  "PATH"
                  ":"
                  (lib.makeBinPath [ pkgs.bubblewrap ])
                ];
              };

          master = {
            enable = true;
            # Web UI stays on the tailnet; only /change_hook/github goes through Cloudflare Tunnel.
            domain = "${hostname}.${tailnetDomain}";
            webhookBaseUrl = "https://${cfg.webhookDomain}/";
            authBackend = "none";
            allowUnauthenticatedControl = true;
            admins = [ "kevinpita" ];
            inherit workersFile;
            evalWorkerCount = 2;
            evalMaxMemorySize = 4096;
            showTrace = true;
            github = {
              enable = true;
              appId = cfg.githubAppId;
              appSecretKeyFile = secretPath "buildbot-github-app-key";
              webhookSecretFile = secretPath "buildbot-github-webhook-secret";
              userAllowlist = [ "kevinpita" ];
              repoAllowlist = [ "kevinpita/nixos-config" ];
              topic = null;
            };
          };

          worker = {
            enable = true;
            workers = cfg.workerCores;
            workerPasswordFile = secretPath "buildbot-worker-password";
          };
        };

        # Let buildbot-worker fetch private git+ssh flake inputs (nixos-secrets, nixos-work)
        # using the host's pinned GitHub known_hosts entry.
        systemd.services.buildbot-master.after = [ "sops-nix.service" ];
        systemd.services.buildbot-worker = {
          after = [ "sops-nix.service" ];
          environment.GIT_SSH_COMMAND =
            "${pkgs.openssh}/bin/ssh -F /dev/null"
            + " -i ${secretPath "buildbot-ssh-auth-key"}"
            + " -o IdentitiesOnly=yes -o BatchMode=yes"
            + " -o StrictHostKeyChecking=yes"
            + " -o UserKnownHostsFile=/dev/null"
            + " -o GlobalKnownHostsFile=/etc/ssh/ssh_known_hosts";
        };

        # Expose Buildbot's web UI only over Tailscale.
        networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
          80
        ];

        # Route only GitHub webhooks through Cloudflare Tunnel; reject every other path.
        services.cloudflared = {
          enable = true;
          tunnels.${cfg.cloudflareTunnelId} = {
            credentialsFile = secretPath "buildbot-cloudflared-credentials";
            default = "http_status:404";
            ingress.${cfg.webhookDomain} = {
              path = "^/change_hook/github$";
              service = "http://127.0.0.1:${toString config.services.buildbot-master.port}";
            };
          };
        };
      };
    };
}
