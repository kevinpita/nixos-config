{ config, ... }:
let
  lokiPort = 3100;
  hosts = config.flake.nixosConfigurations;
  lokiHosts = builtins.filter (host: host.config.services.loki.enable) (builtins.attrValues hosts);
in
{
  flake.modules.nixos.selfhosted =
    {
      config,
      ciMode,
      lib,
      pkgs,
      ...
    }:
    let
      securityRules = [
        {
          alert = "AuditPersistenceChange";
          expr = ''sum by (host) (count_over_time({job="audit"} |= "\"KEY\":\"persistence\"" [5m]))'';
          for = "0m";
          threshold = 0;
          labels.severity = "critical";
          annotations = {
            summary = "Persistence path modified on {{ $labels.host }}";
            description = "auditd recorded a write to an SSH, systemd user, autostart, or cron persistence path. Inspect the Security & audit dashboard in Grafana.";
          };
        }
        {
          alert = "AuditIdentityChange";
          expr = ''sum by (host) (count_over_time({job="audit"} |= "\"KEY\":\"identity\"" != "/nix/store/" [5m]))'';
          for = "0m";
          threshold = 0;
          labels.severity = "critical";
          annotations = {
            summary = "Identity or sudoers file modified outside NixOS on {{ $labels.host }}";
            description = "auditd recorded a write to /etc/passwd, /etc/shadow, /etc/group, or /etc/sudoers by a process outside /nix/store.";
          };
        }
        {
          alert = "AuditSopsKeyAccess";
          expr = ''sum by (host) (count_over_time({job="audit"} |= "\"KEY\":\"sops_key\"" != "sops-install-secrets" [5m]))'';
          for = "0m";
          threshold = 0;
          labels.severity = "critical";
          annotations = {
            summary = "Unexpected access to SOPS age key on {{ $labels.host }}";
            description = "A process other than sops-install-secrets accessed /var/lib/sops-nix/key.txt.";
          };
        }
        {
          alert = "AuditKernelModuleOutsideStore";
          expr = ''sum by (host) (count_over_time({job="audit"} |= "\"KEY\":\"kernel_modules\"" != "/nix/store/" [5m]))'';
          for = "0m";
          threshold = 0;
          labels.severity = "critical";
          annotations = {
            summary = "Kernel module loaded from outside /nix/store on {{ $labels.host }}";
            description = "init_module, finit_module, or delete_module was invoked by a binary outside /nix/store (rootkit indicator).";
          };
        }
        {
          alert = "SudoAuthFailureSpike";
          expr = ''sum by (host) (count_over_time({job="journal",unit=~"sudo.*|polkit.*|sshd.*|tailscaled.*"} |~ "(?i)(authentication failure|incorrect password attempts|NOT in sudoers|Failed password|Invalid user)" [5m]))'';
          for = "0m";
          threshold = 3;
          labels.severity = "warning";
          annotations = {
            summary = "Repeated authentication failures on {{ $labels.host }}";
            description = "More than 3 sudo, polkit, SSH, or Tailscale SSH auth failures occurred within 5 minutes.";
          };
        }
        {
          alert = "CloudflaredTunnelErrors";
          expr = ''sum by (host) (count_over_time({job="journal",unit=~"cloudflared-tunnel-.*"} |~ "(?i)(ERR |failed to|unauthorized|connection refused)" [5m]))'';
          for = "0m";
          threshold = 5;
          labels.severity = "warning";
          annotations = {
            summary = "Cloudflare tunnel errors on {{ $labels.host }}";
            description = "cloudflared logged repeated errors on the public webhook tunnel.";
          };
        }
      ];

      lokiRule = rule: {
        uid = "${rule.alert}-${rule.labels.severity}";
        title = "${rule.alert} (${rule.labels.severity})";
        condition = "B";
        inherit (rule) annotations labels for;
        noDataState = "OK";
        execErrState = "KeepLast";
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
              inherit (rule) expr;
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
                    params = [ (rule.threshold or 0) ];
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
      };
    in
    {
      assertions = [
        {
          assertion = config.services.tailscale.enable && config.networking.firewall.enable;
          message = "selfhosted Loki requires Tailscale and the host firewall.";
        }
      ];

      services.loki = {
        enable = true;
        configuration = {
          auth_enabled = false;
          analytics.reporting_enabled = false;
          server = {
            http_listen_address = "0.0.0.0";
            http_listen_port = lokiPort;
            grpc_listen_address = "127.0.0.1";
            grpc_listen_port = 9096;
            log_level = "warn";
          };
          common = {
            instance_addr = "127.0.0.1";
            path_prefix = "/var/lib/loki";
            replication_factor = 1;
            ring.kvstore.store = "inmemory";
            storage.filesystem = {
              chunks_directory = "/var/lib/loki/chunks";
              rules_directory = "/var/lib/loki/rules";
            };
          };
          schema_config.configs = [
            {
              from = "2026-01-01";
              store = "tsdb";
              object_store = "filesystem";
              schema = "v13";
              index = {
                prefix = "index_";
                period = "24h";
              };
            }
          ];
          compactor = {
            working_directory = "/var/lib/loki/compactor";
            compaction_interval = "10m";
            retention_enabled = true;
            retention_delete_delay = "2h";
            retention_delete_worker_count = 50;
            delete_request_store = "filesystem";
          };
          limits_config = {
            retention_period = "720h";
            reject_old_samples = true;
            reject_old_samples_max_age = "168h";
            allow_structured_metadata = true;
          };
          query_range.results_cache.cache.embedded_cache = {
            enabled = true;
            max_size_mb = 100;
          };
        };
      };

      systemd.services.loki = {
        after = [ "tailscaled.service" ];
        wants = [ "tailscaled.service" ];
        serviceConfig.RestrictNetworkInterfaces = [
          "lo"
          config.services.tailscale.interfaceName
        ];
      };

      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        lokiPort
      ];

      services.grafana = {
        declarativePlugins = [ pkgs.grafanaPlugins.loki ];
        provision = {
          datasources.settings.datasources = [
            {
              name = "Loki";
              uid = "loki";
              type = "loki";
              access = "proxy";
              url = "http://127.0.0.1:${toString lokiPort}";
              isDefault = false;
            }
          ];
          alerting.rules.settings.groups = lib.mkIf (!ciMode) [
            {
              orgId = 1;
              name = "security";
              folder = "Selfhosted";
              interval = "1m";
              rules = map lokiRule securityRules;
            }
          ];
        };
      };
    };

  # Ship systemd journal and Laurel audit logs from every host to Loki over Tailscale.
  flake.modules.nixos.base =
    {
      config,
      hostname,
      lib,
      tailnetDomain,
      ...
    }:
    let
      hasLoki = lokiHosts != [ ];
      lokiServer = builtins.head lokiHosts;
      lokiUrl =
        if config.services.loki.enable then
          "http://127.0.0.1:${toString lokiPort}/loki/api/v1/push"
        else
          "http://${lokiServer.config.networking.hostName}.${tailnetDomain}:${toString lokiPort}/loki/api/v1/push";
    in
    lib.mkIf hasLoki {
      services.alloy = {
        enable = true;
        extraFlags = [
          "--disable-reporting"
          "--server.http.listen-addr=127.0.0.1:12345"
        ];
      };

      systemd.services.alloy = {
        after = [
          "tailscaled.service"
          "auditd.service"
        ];
        wants = [ "tailscaled.service" ];
        serviceConfig.SupplementaryGroups = [ "audit-read" ];
      };

      environment.etc."alloy/config.alloy".text = ''
        loki.write "default" {
          endpoint {
            url = "${lokiUrl}"
          }
        }

        loki.relabel "journal" {
          forward_to = []

          rule {
            source_labels = ["__journal__systemd_unit"]
            target_label  = "unit"
          }

          rule {
            source_labels = ["__journal_priority_keyword"]
            target_label  = "level"
          }

          rule {
            source_labels = ["__journal__transport"]
            target_label  = "transport"
          }
        }

        loki.source.journal "systemd" {
          max_age       = "12h"
          relabel_rules = loki.relabel.journal.rules
          labels        = {
            host = "${hostname}",
            job  = "journal",
          }
          forward_to = [loki.write.default.receiver]
        }

        local.file_match "laurel" {
          path_targets = [{
            __path__ = "/var/log/laurel/audit.log",
            host     = "${hostname}",
            job      = "audit",
          }]
        }

        loki.source.file "laurel" {
          targets    = local.file_match.laurel.targets
          forward_to = [loki.write.default.receiver]
        }
      '';
    };
}
