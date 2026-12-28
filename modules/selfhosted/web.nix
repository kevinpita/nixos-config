{
  flake.modules.nixos.selfhosted-web =
    {
      config,
      lib,
      ciMode,
      ...
    }:
    let
      cfg = config.selfhosted.web;
      grafanaDomain = "grafana.${cfg.domain}";
      dnsDomain = "dns.${cfg.domain}";
      ingressChartVersion = "43.3.0";
      hostIPv4Addresses = lib.concatMap (
        interface: map (address: address.address) interface.ipv4.addresses
      ) (lib.attrValues config.networking.interfaces);
    in
    {
      options.selfhosted.web = {
        domain = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "Public DNS zone for the tailnet-only web services.";
        };
        tailscaleIPv4 = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "This host's registered Tailscale IPv4 address.";
        };
      };

      config = {
        assertions = [
          {
            assertion = config.services.tailscale.enable && config.networking.firewall.enable;
            message = "selfhosted-web requires Tailscale and the host firewall.";
          }
          {
            assertion = config.services.k3s.enable && config.services.k3s.role == "server";
            message = "selfhosted-web requires a K3s server with its default CoreDNS service.";
          }
          {
            assertion = config.services.grafana.enable;
            message = "selfhosted-web requires Grafana.";
          }
          {
            assertion = builtins.elem "traefik" config.services.k3s.disable;
            message = "selfhosted-web installs private-ingress; keep the packaged K3s Traefik disabled.";
          }
        ];

        security.acme = {
          acceptTerms = true;
          certs.${cfg.domain} = {
            domain = "*.${cfg.domain}";
            dnsProvider = "cloudflare";
            dnsResolver = "1.1.1.1:53";
            environmentFile =
              if ciMode then
                "/run/secrets/rendered/acme-cloudflare.env"
              else
                config.sops.templates."acme-cloudflare.env".path;
          };
        };

        services.caddy = {
          enable = true;
          openFirewall = false;
          globalConfig = ''
            admin unix//run/caddy/admin.sock
            default_bind ${cfg.tailscaleIPv4}
            auto_https disable_redirects
          '';
          virtualHosts = {
            "http://*.${cfg.domain}" = {
              logFormat = null;
              extraConfig = ''
                redir https://{host}{uri} permanent
              '';
            };
            "*.${cfg.domain}" = {
              useACMEHost = cfg.domain;
              extraConfig = ''
                @grafana host ${grafanaDomain}
                handle @grafana {
                  reverse_proxy 127.0.0.1:${toString config.services.grafana.settings.server.http_port}
                }

                @dns host ${dnsDomain}
                handle @dns {
                  reverse_proxy ${config.services.adguardhome.settings.http.address}
                }

                handle {
                  reverse_proxy {
                    dynamic a private-ingress.ingress.svc.cluster.local 80 {
                      resolvers 10.43.0.10:53
                      versions ipv4
                    }
                  }
                }
              '';
            };
          };
        };

        sops = lib.mkIf (!ciMode) {
          secrets.cloudflare-api-token = { };
          templates."acme-cloudflare.env".content =
            "CLOUDFLARE_DNS_API_TOKEN=${config.sops.placeholder.cloudflare-api-token}\n";
        };

        systemd.services.caddy = {
          after = [ "tailscaled.service" ];
          wants = [ "tailscaled.service" ];
          unitConfig.StartLimitIntervalSec = lib.mkForce 0;
          serviceConfig = {
            RestartPreventExitStatus = lib.mkForce [ ];
            RuntimeDirectory = "caddy";
            RuntimeDirectoryMode = "0700";
            ProtectSystem = "strict";
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            RemoveIPC = true;
            SystemCallArchitectures = "native";
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
              "AF_NETLINK"
            ];
          };
        };

        services.grafana.settings = {
          server = {
            http_addr = "127.0.0.1";
            domain = grafanaDomain;
            root_url = "https://${grafanaDomain}/";
            enforce_domain = true;
          };
          security.cookie_secure = true;
        };

        services.k3s.autoDeployCharts.private-ingress = {
          name = "traefik";
          repo = "https://traefik.github.io/charts";
          version = ingressChartVersion;
          hash = "sha256-pj7C16sGaKWxtAJx5+nPM/+HOrZ/PzL3CMzxFlz4TvA=";
          targetNamespace = "ingress";
          createNamespace = true;
          extraFieldDefinitions.spec.version = ingressChartVersion;
          values = {
            fullnameOverride = "private-ingress";
            service.spec.type = "ClusterIP";
            ingressClass = {
              name = "traefik";
              isDefaultClass = false;
            };
            providers = {
              kubernetesCRD.enabled = false;
              kubernetesIngress = {
                ingressClass = "traefik";
                publishedService.enabled = false;
                ingressEndpoint.ip = cfg.tailscaleIPv4;
              };
            };
            ports = {
              web = {
                asDefault = true;
                forwardedHeaders.trustedIPs = map (address: "${address}/32") (
                  [
                    "10.42.0.1"
                    cfg.tailscaleIPv4
                  ]
                  ++ hostIPv4Addresses
                );
              };
              websecure.expose.default = false;
            };
          };
        };

        networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
          allowedTCPPorts = [
            80
            443
          ];
          allowedUDPPorts = [ 443 ];
        };
      };
    };
}
