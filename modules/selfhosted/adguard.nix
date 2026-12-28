{ config, ... }:
let
  inherit (config.flake.modules.nixos) adguard-dns;
  hosts = config.flake.nixosConfigurations;
  mkClient = name: ip: {
    inherit name;
    ids = [ ip ];
    use_global_settings = true;
    use_global_blocked_services = true;
  };
in
{
  flake.modules.nixos = {
    adguard-dns =
      {
        config,
        hostname,
        lib,
        pkgs,
        ...
      }:
      let
        cfg = config.services.adguardDns;
        adguardPort = 3005;
        adguardQuerylogPerms = pkgs.writeShellApplication {
          name = "adguardhome-querylog-perms";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.inotify-tools
          ];
          text = ''
            data_dir="/var/lib/AdGuardHome/data"
            log_file="$data_dir/querylog.json"

            fix_perms() {
              chmod 0750 "$data_dir"
              if [ -f "$log_file" ]; then
                chmod 0640 "$log_file"
              fi
            }

            fix_perms

            LC_ALL=C inotifywait -m -e create -e moved_to --format '%f' "$data_dir" 2>&1 | while IFS= read -r line; do
              case "$line" in
                "Watches established.")
                  fix_perms
                  ;;
                "querylog.json")
                  chmod 0640 "$log_file" || true
                  ;;
              esac
            done
          '';
        };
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
            # Preserve undeclared UI state (rewrites, allowlists, blocked services) across restarts;
            # declared keys (including user_rules and clients.persistent) are managed in Nix.
            mutableSettings = true;
            settings = {
              http.address = "127.0.0.1:${toString adguardPort}";
              dns = {
                bind_hosts = [ cfg.bindAddress ];
                port = 53;
                allowed_clients = [
                  "100.64.0.0/10"
                  "127.0.0.0/8"
                  "::1"
                ];
                ratelimit = 0;
                upstream_dns = [
                  "https://dns10.quad9.net/dns-query"
                  "https://dns.cloudflare.com/dns-query"
                ];
                upstream_mode = "parallel";
                bootstrap_dns = [
                  "9.9.9.10"
                  "1.1.1.1"
                ];
                fallback_dns = [
                  "9.9.9.10"
                  "1.1.1.1"
                ];
                enable_dnssec = true;
                cache_size = 16777216;
                cache_ttl_min = 60;
                cache_optimistic = true;
              };
              filtering = {
                protection_enabled = true;
                filtering_enabled = true;
                safebrowsing_enabled = true;
                filters_update_interval = 12;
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
                  name = "HaGeZi Multi PRO++";
                  url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/pro.plus.txt";
                }
              ];
              # Trackers observed in query logs not covered by HaGeZi Multi PRO++.
              user_rules = [
                "||eu.i.posthog.com^"
                "||sofe.ebay.es^"
                "||backstory.ebay.es^"
                "||sponsored-ads.amazon.es^"
                "||aax-eu-zaz.amazon.es^"
                "||spade.twitch.tv^"
                "||alb.reddit.com^"
                "||sstats.adobe.com^"
                "||static-forms.klaviyo.com^"
              ];
              clients.persistent = [
                (mkClient "fium" hosts.fium.config.selfhosted.web.tailscaleIPv4)
                (mkClient "minidesk" hosts.minidesk.config.services.adguardDns.bindAddress)
                (mkClient "amdep" "100.91.128.11")
                (mkClient "t14g6" "100.73.180.37")
                (mkClient "Pixel 10 Pro" "100.65.1.47")
                (mkClient "windep" "100.67.108.96")
                (mkClient "microg8" "100.124.38.30")
                (mkClient "voron0" "100.112.22.3")
                (mkClient "voron24" "100.110.231.112")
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
            # Keep AdGuardHome.yaml 0600 (UMask=0077 from nixpkgs) so Alloy cannot read config/secrets,
            # while granting group read only to data/querylog.json.
            preStart = lib.mkAfter ''
              chmod 600 "$STATE_DIRECTORY/AdGuardHome.yaml"
              install -d -m 0750 "$STATE_DIRECTORY/data"
              if [ -f "$STATE_DIRECTORY/data/querylog.json" ]; then
                chmod 0640 "$STATE_DIRECTORY/data/querylog.json"
              fi
            '';
            serviceConfig = {
              DynamicUser = lib.mkForce false;
              User = "adguardhome";
              Group = "adguardhome";
              StateDirectoryMode = "0750";
            };
          };

          # AdGuard Home recreates querylog.json with 0600 on rotation; re-apply 0640 on create.
          systemd.services.adguardhome-querylog-perms = {
            description = "Keep AdGuard Home querylog readable by Alloy across rotations";
            after = [ "adguardhome.service" ];
            bindsTo = [ "adguardhome.service" ];
            wantedBy = [ "adguardhome.service" ];
            serviceConfig = {
              User = "adguardhome";
              Group = "adguardhome";
              ExecStart = lib.getExe adguardQuerylogPerms;
              Restart = "always";
              RestartSec = 2;
              NoNewPrivileges = true;
              ProtectSystem = "strict";
              ReadWritePaths = [ "/var/lib/AdGuardHome/data" ];
              ProtectHome = true;
              PrivateTmp = true;
              PrivateDevices = true;
              PrivateNetwork = true;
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
              CapabilityBoundingSet = "";
              SystemCallArchitectures = "native";
              SystemCallFilter = [
                "@system-service"
                "~@privileged"
                "~@resources"
              ];
            };
          };

          networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
            allowedTCPPorts = [ 53 ];
            allowedUDPPorts = [ 53 ];
          };

          # Ship AdGuard Home query logs to Loki via Alloy for dashboarding and threat alerts.
          systemd.services.alloy = {
            after = [ "adguardhome.service" ];
            serviceConfig.SupplementaryGroups = [ "adguardhome" ];
          };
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
                      expr = ''sum(count_over_time({job="adguard"} |~ "\"FilterListID\":1[,}]|\"Reason\":4[,}]" [5m]))'';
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
