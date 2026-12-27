{ config, ... }:
let
  inherit (config.flake.modules.nixos) adguard-dns;
in
{
  flake.modules.nixos = {
    adguard-dns =
      {
        config,
        hostname,
        lib,
        ...
      }:
      let
        cfg = config.services.adguardDns;
        adguardPort = 3005;
      in
      {
        options.services.adguardDns.bindAddress = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "Tailscale IPv4 address for AdGuard Home DNS.";
        };

        config = {
          assertions = [
            {
              assertion = config.services.tailscale.enable && config.networking.firewall.enable;
              message = "adguard-dns requires Tailscale and the host firewall.";
            }
          ];

          users.groups.adguardhome = { };
          users.users.adguardhome = {
            description = "AdGuard Home DNS server";
            isSystemUser = true;
            group = "adguardhome";
            home = "/var/lib/AdGuardHome";
          };

          services.adguardhome = {
            enable = true;
            openFirewall = false;
            # Keep custom allow/block rules edited in the web UI across restarts.
            mutableSettings = true;
            settings = {
              http.address = "127.0.0.1:${toString adguardPort}";
              dns = {
                bind_hosts = [ cfg.bindAddress ];
                port = 53;
                upstream_dns = [
                  "https://dns.cloudflare.com/dns-query"
                  "https://dns.quad9.net/dns-query"
                ];
                bootstrap_dns = [
                  "1.1.1.1"
                  "9.9.9.9"
                ];
                enable_dnssec = true;
                cache_size = 4194304;
              };
              filtering = {
                protection_enabled = true;
                filtering_enabled = true;
                safebrowsing_enabled = true;
                filters_update_interval = 24;
              };
              filters = [
                {
                  id = 1;
                  enabled = true;
                  name = "HaGeZi Threat Intelligence Feeds";
                  url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/tif.txt";
                }
                {
                  id = 2;
                  enabled = true;
                  name = "HaGeZi Multi Normal";
                  url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/multi.txt";
                }
                {
                  id = 3;
                  enabled = true;
                  name = "AdGuard DNS filter";
                  url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
                }
              ];
              querylog = {
                enabled = true;
                file_enabled = true;
                interval = "168h";
                size_memory = 1000;
                anonymize_client_ip = false;
              };
              statistics = {
                enabled = true;
                interval = "168h";
              };
            };
          };

          systemd.services.adguardhome = {
            after = [ "tailscaled.service" ];
            wants = [ "tailscaled.service" ];
            serviceConfig = {
              DynamicUser = lib.mkForce false;
              User = "adguardhome";
              Group = "adguardhome";
              StateDirectoryMode = "0750";
              UMask = lib.mkForce "0027";
            };
          };

          networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
            allowedTCPPorts = [ 53 ];
            allowedUDPPorts = [ 53 ];
          };

          # Ship AdGuard Home query logs to Loki via Alloy for dashboarding and threat alerts.
          systemd.services.alloy.serviceConfig.SupplementaryGroups = [ "adguardhome" ];
          environment.etc."alloy/adguard.alloy".text = ''
            local.file_match "adguard" {
              path_targets = [{
                __path__ = "/var/lib/AdGuardHome/data/querylog.json",
                host     = "${hostname}",
                job      = "adguard",
              }]
            }

            loki.source.file "adguard" {
              targets    = local.file_match.adguard.targets
              forward_to = [loki.write.default.receiver]
            }
          '';
        };
      };

    selfhosted =
      {
        config,
        ciMode,
        lib,
        ...
      }:
      let
        cfg = config.selfhosted.web;
      in
      {
        imports = [ adguard-dns ];

        services.adguardDns.bindAddress = cfg.tailscaleIPv4;

        # Alert on malware/phishing/C2 DNS hits (HaGeZi TIF id=1 or Safe Browsing) without ad-block spam.
        services.grafana.provision.alerting.rules.settings.groups = lib.mkIf (!ciMode) [
          {
            orgId = 1;
            name = "dns-security";
            folder = "Selfhosted";
            interval = "1m";
            rules = [
              {
                uid = "AdGuardThreatBlocked-warning";
                title = "AdGuardThreatBlocked (warning)";
                condition = "B";
                for = "0m";
                noDataState = "OK";
                execErrState = "KeepLast";
                labels.severity = "warning";
                annotations = {
                  summary = "Malware or C2 DNS query blocked by AdGuard Home";
                  description = "AdGuard Home blocked a domain matching HaGeZi Threat Intelligence Feeds or Safe Browsing. Check https://dns.${cfg.domain} or the Security & audit dashboard.";
                };
                data = [
                  {
                    refId = "A";
                    datasourceUid = "loki";
                    relativeTimeRange = {
                      from = 600;
                      to = 0;
                    };
                    model = {
                      datasource = {
                        type = "loki";
                        uid = "loki";
                      };
                      editorMode = "code";
                      expr = ''sum(count_over_time({job="adguard"} |~ "\"FilterId\":1|\"Reason\":\"FilteredSafeBrowsing\"" [5m]))'';
                      queryType = "instant";
                      intervalMs = 1000;
                      maxDataPoints = 43200;
                      refId = "A";
                    };
                  }
                  {
                    refId = "B";
                    datasourceUid = "__expr__";
                    relativeTimeRange = {
                      from = 0;
                      to = 0;
                    };
                    model = {
                      datasource = {
                        type = "__expr__";
                        uid = "__expr__";
                      };
                      expression = "A";
                      type = "threshold";
                      conditions = [
                        {
                          evaluator = {
                            type = "gt";
                            params = [ 0 ];
                          };
                          operator.type = "and";
                          query.params = [ "A" ];
                          reducer = {
                            type = "last";
                            params = [ ];
                          };
                          type = "query";
                        }
                      ];
                      intervalMs = 1000;
                      maxDataPoints = 43200;
                      refId = "B";
                    };
                  }
                ];
              }
            ];
          }
        ];
      };
  };
}
