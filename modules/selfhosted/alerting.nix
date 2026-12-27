{ config, ... }:
let
  hosts = config.flake.nixosConfigurations;
in
{
  flake.modules.nixos.selfhosted =
    {
      config,
      ciMode,
      hostsWithRole,
      lib,
      pkgs,
      ...
    }:
    let
      matrixEnabled = !ciMode;
      servers = lib.concatStringsSep "|" (
        lib.filter (name: hosts.${name}.config.host.monitored) (hostsWithRole "server")
      );
      serverReporting = ''up{host=~"${servers}"} == 1'';
      # Report pod restarts, replaced pods, and image changes of the local cluster.
      podWatch = matrixEnabled && config.services.k3s.enable;
      credentials = "/run/credentials/matrix-notifier.service";
      webhookTokenFile = "/var/lib/matrix-notifier-webhook/token";
      storageHost = "fium";
      filesystemAvailable = ''
        node_filesystem_avail_bytes{job="node",fstype!~"tmpfs|devtmpfs|overlay|squashfs|ramfs|nsfs"}
        / node_filesystem_size_bytes
      '';
      scrubFresh = ''time() - node_zfs_scrub_collection_timestamp_seconds{job="node",host="${storageHost}"} < 1800'';
      rules = [
        {
          alert = "FilesystemSpaceLow";
          expr = "(${filesystemAvailable}) < 0.10 and node_filesystem_readonly == 0 and node_filesystem_size_bytes > 0";
          for = "15m";
          labels.severity = "warning";
          annotations = {
            summary = "Low filesystem space on {{ $labels.host }}";
            description = "{{ $labels.mountpoint }} has less than 10% space available for 15 minutes.";
          };
        }
        {
          alert = "FilesystemSpaceLow";
          expr = "(${filesystemAvailable}) < 0.05 and node_filesystem_readonly == 0 and node_filesystem_size_bytes > 0";
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Low filesystem space on {{ $labels.host }}";
            description = "{{ $labels.mountpoint }} has less than 5% space available for 5 minutes.";
          };
        }
        {
          alert = "MemoryAvailableLow";
          expr = ''node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes < 0.10'';
          for = "10m";
          labels.severity = "warning";
          annotations = {
            summary = "Low memory on {{ $labels.host }}";
            description = "Less than 10% memory is available for 10 minutes.";
          };
        }
        {
          alert = "MemoryAvailableLow";
          expr = ''node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes < 0.05'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Low memory on {{ $labels.host }}";
            description = "Less than 5% memory is available for 5 minutes.";
          };
        }
        {
          alert = "ZfsPoolSpaceLow";
          expr = ''zfs_pool_allocated_bytes{job="zfs"} / zfs_pool_size_bytes > 0.80'';
          for = "15m";
          labels.severity = "warning";
          annotations = {
            summary = "Low ZFS pool space on {{ $labels.host }}";
            description = "Pool {{ $labels.pool }} is more than 80% full for 15 minutes.";
          };
        }
        {
          alert = "ZfsPoolSpaceLow";
          expr = ''zfs_pool_allocated_bytes{job="zfs"} / zfs_pool_size_bytes > 0.90'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Low ZFS pool space on {{ $labels.host }}";
            description = "Pool {{ $labels.pool }} is more than 90% full for 5 minutes.";
          };
        }
        {
          alert = "ZfsPoolUnhealthy";
          expr = ''zfs_pool_health{job="zfs"} != 0'';
          for = "2m";
          labels.severity = "critical";
          annotations = {
            summary = "ZFS pool fault on {{ $labels.host }}";
            description = "Pool {{ $labels.pool }} is not ONLINE. Check zpool status.";
          };
        }
        {
          alert = "SmartHealthFailed";
          expr = ''smartctl_device_smart_status{job="smartctl",host=~"${servers}"} == 0'';
          for = "2m";
          labels.severity = "critical";
          annotations = {
            summary = "SMART health failed on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} reports failed overall health. Check smartctl.";
          };
        }
        {
          alert = "SmartDrivesUnreported";
          expr = ''(smartctl_devices{job="smartctl",host=~"${servers}"} - on(host,instance) (count by(host,instance) (smartctl_device{job="smartctl",host=~"${servers}"}) or on(host,instance) (0 * smartctl_devices{job="smartctl",host=~"${servers}"}))) > 0'';
          for = "10m";
          labels.severity = "critical";
          annotations = {
            summary = "SMART data missing on {{ $labels.host }}";
            description = "The exporter discovered more drives than it could read. Check device permissions and exporter logs.";
          };
        }
        {
          alert = "SmartReadStale";
          expr = ''(smartctl_device_smart_status{job="smartctl",host=~"${servers}"} unless on(host,instance,device) (time() - smartctl_device_smart_status_read_time_seconds{job="smartctl",host=~"${servers}"} < 600)) and on(host,instance) (up{job="smartctl",host=~"${servers}"} == 1)'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "SMART data stale on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} has not had a fresh SMART health read for over 10 minutes. Cached metrics may hide drive failures.";
          };
        }
        {
          alert = "SmartSectorsUnreadable";
          # Match by ID. Vendors name attribute 197 differently.
          expr = ''smartctl_device_attribute{job="smartctl",host=~"${servers}",attribute_id=~"197|198",attribute_value_type="raw"} > 0'';
          for = "15m";
          labels.severity = "warning";
          annotations = {
            summary = "Unreadable sectors on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} reports {{ $labels.attribute_name }} above 0. Check smartctl. The count stays until the drive rewrites or remaps the sectors.";
          };
        }
        {
          alert = "SmartSelfTestFailed";
          expr = ''smartctl_device_self_test_result{job="smartctl",host=~"${servers}",result="Failed"} == 1'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "SMART self-test failed on {{ $labels.host }}";
            description = "The latest self-test of drive {{ $labels.device }} failed. Check smartctl.";
          };
        }
        {
          alert = "SmartNvmeMediaErrors";
          expr = ''smartctl_device_media_errors{job="smartctl",host=~"${servers}"} > 0'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "NVMe media errors on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} reports unrecovered media errors. Check smartctl. The counter stays for the life of the drive.";
          };
        }
        {
          alert = "SmartNvmeCriticalWarning";
          expr = ''smartctl_device_critical_warning{job="smartctl",host=~"${servers}"} > 0'';
          for = "2m";
          labels.severity = "critical";
          annotations = {
            summary = "NVMe critical warning on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} reports a nonzero NVMe critical warning bitmask. Check smartctl.";
          };
        }
        {
          alert = "SmartNvmeWearHigh";
          expr = ''smartctl_device_percentage_used{job="smartctl",host=~"${servers}"} >= 80'';
          for = "15m";
          labels.severity = "warning";
          annotations = {
            summary = "NVMe endurance wear high on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} has used at least 80% of its rated endurance. Plan a replacement.";
          };
        }
        {
          alert = "SmartNvmeSpareLow";
          expr = ''smartctl_device_available_spare{job="smartctl",host=~"${servers}"} <= smartctl_device_available_spare_threshold{job="smartctl",host=~"${servers}"}'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "NVMe spare capacity low on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} available spare is at or below its threshold. Check smartctl and replace the drive.";
          };
        }
        {
          alert = "SmartNvmeTempHigh";
          expr = ''smartctl_device_temperature{job="smartctl",host=~"${servers}",device=~"nvme.*",temperature_type="current"} >= 75'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "High NVMe temperature on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} temperature is at or above 75 C for 5 minutes. Check cooling and airflow.";
          };
        }
        {
          alert = "SmartDriveTempHigh";
          expr = ''smartctl_device_temperature{job="smartctl",host=~"${servers}",device!~"nvme.*",temperature_type="current"} >= 55'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "High drive temperature on {{ $labels.host }}";
            description = "Drive {{ $labels.device }} temperature is at or above 55 C for 5 minutes. Check cooling and airflow.";
          };
        }
        {
          alert = "ZfsScrubMissing";
          expr = ''(last_over_time(node_zfs_pool_last_scrub_timestamp_seconds{job="node",host="${storageHost}"}[15m]) == bool 0) and on(instance,host) (time() - last_over_time(node_zfs_scrub_collection_timestamp_seconds{job="node",host="${storageHost}"}[15m]) < 1800)'';
          for = "10d";
          noDataState = "KeepLast";
          threshold = 0;
          labels.severity = "warning";
          annotations = {
            summary = "No completed ZFS scrub on {{ $labels.host }}";
            description = "Pool {{ $labels.pool }} has no recorded completed scrub after 10 days.";
          };
        }
        {
          alert = "ZfsScrubOverdue";
          expr = ''(time() - (node_zfs_pool_last_scrub_timestamp_seconds{job="node",host="${storageHost}"} > 0) > 10 * 24 * 60 * 60) and on(instance,host) (${scrubFresh})'';
          for = "30m";
          labels.severity = "warning";
          annotations = {
            summary = "ZFS scrub overdue on {{ $labels.host }}";
            description = "Pool {{ $labels.pool }} has not completed a scrub in over 10 days.";
          };
        }
        {
          alert = "ZfsScrubCollectionStale";
          expr = ''(up{job="node",host="${storageHost}"} == 1) unless on(instance,host) (${scrubFresh})'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "ZFS scrub metrics stale on {{ $labels.host }}";
            description = "The scrub metadata collector has not reported fresh data for over 30 minutes.";
          };
        }
        {
          alert = "BtrfsDeviceErrors";
          expr = ''node_btrfs_device_errors_total{job="node"} > 0'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Btrfs device errors on {{ $labels.host }}";
            description = "Device {{ $labels.device }} has {{ $labels.type }} errors. Check btrfs device stats. The counter stays until it is reset.";
          };
        }
        {
          alert = "BtrfsScrubFailed";
          expr = ''node_systemd_unit_state{job="node",name=~"btrfs-scrub@.+[.]service",state="failed"} == 1'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Btrfs scrub failed on {{ $labels.host }}";
            description = "{{ $labels.name }} failed. The scrub found uncorrectable errors or could not finish. Check btrfs scrub status.";
          };
        }
        {
          alert = "BtrfsScrubMissing";
          expr = ''last_over_time(node_systemd_timer_last_trigger_seconds{job="node",host=~"${servers}",name=~"btrfs-scrub@.+[.]timer"}[15m]) == bool 0'';
          for = "10d";
          noDataState = "KeepLast";
          threshold = 0;
          labels.severity = "warning";
          annotations = {
            summary = "No Btrfs scrub started on {{ $labels.host }}";
            description = "{{ $labels.name }} has not started a scrub after 10 days.";
          };
        }
        {
          alert = "BtrfsScrubOverdue";
          expr = ''time() - (node_systemd_timer_last_trigger_seconds{job="node",host=~"${servers}",name=~"btrfs-scrub@.+[.]timer"} > 0) > 10 * 24 * 60 * 60'';
          for = "30m";
          labels.severity = "warning";
          annotations = {
            summary = "Btrfs scrub overdue on {{ $labels.host }}";
            description = "{{ $labels.name }} has not started a scrub in over 10 days.";
          };
        }
        {
          alert = "IloFanControlFault";
          expr = ''ilofan_control_fault{job="ilofan"} == 1'';
          for = "2m";
          labels.severity = "critical";
          annotations = {
            summary = "Fan control fault on {{ $labels.host }}";
            description = "ilofan could not confirm a fan write for 2 minutes. The fans may not follow the curve. Check ilofan status.";
          };
        }
        {
          alert = "IloFanThermalDanger";
          expr = ''ilofan_level{job="ilofan"} == 2'';
          for = "1m";
          labels.severity = "critical";
          annotations = {
            summary = "Thermal danger on {{ $labels.host }}";
            description = "A sensor is at its danger threshold, missing, unhealthy, or unreadable. ilofan requests 100 % fans.";
          };
        }
        {
          alert = "IloFanThermalWarning";
          expr = ''ilofan_level{job="ilofan"} == 1'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "Thermal warning on {{ $labels.host }}";
            description = "A sensor has been above its warning threshold for 5 minutes. ilofan keeps raising the fans.";
          };
        }
        {
          alert = "IloFanReadStale";
          expr = ''time() - ilofan_last_read_timestamp_seconds{job="ilofan"} > 120'';
          for = "2m";
          labels.severity = "critical";
          annotations = {
            summary = "No iLO sensor reads on {{ $labels.host }}";
            description = "ilofan has not read the iLO sensors for over 2 minutes. Fan control is acting on danger defaults.";
          };
        }
        {
          alert = "MonitoringHostDown";
          expr = ''(up{job="node",host=~"${servers}"} == 0) unless on(host) (${serverReporting})'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Server unreachable from monitoring: {{ $labels.host }}";
            description = "Prometheus cannot scrape any exporter on this server for 5 minutes. Check power and network connectivity.";
          };
        }
        {
          alert = "MonitoringExporterDown";
          expr = ''
            (up{job=~"node|smartctl|podman|comin",host=~"${servers}"} == 0 or up{job=~"zfs|ilofan",host="${storageHost}"} == 0)
            and on(host) (${serverReporting})
          '';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Exporter unavailable on {{ $labels.host }}";
            description = "Prometheus cannot collect {{ $labels.job }} metrics from {{ $labels.instance }} for 5 minutes.";
          };
        }
        {
          alert = "ZfsCollectionFailed";
          expr = ''zfs_scrape_collector_success{job="zfs"} == 0'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "ZFS collection failed on {{ $labels.host }}";
            description = "The {{ $labels.collector }} collector has failed for 5 minutes. Pool values can be stale.";
          };
        }
        {
          alert = "CominDeploymentFailed";
          expr = lib.concatStringsSep " or " (
            lib.mapAttrsToList
              (
                metric: stage:
                ''label_replace(comin_last_${metric}_failed{job="comin"} == 1, "stage", "${stage}", "", "")''
              )
              {
                eval = "evaluation";
                build = "build";
                deployment = "activation";
              }
          );
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "Comin deployment failed on {{ $labels.host }}";
            description = "The last {{ $labels.stage }} of main failed. The host keeps its previous system. Check journalctl -u comin.";
          };
        }
        {
          alert = "CominFetchFailed";
          expr = ''comin_last_fetch_failed{job="comin"} == 1'';
          for = "30m";
          labels.severity = "warning";
          annotations = {
            summary = "Comin cannot fetch on {{ $labels.host }}";
            description = "The last fetch of {{ $labels.remote_name }} has failed for 30 minutes. The host does not receive new commits. Check journalctl -u comin.";
          };
        }
        {
          alert = "NixCacheUpdateFailed";
          # The 10-minute update retries on each run. The range keeps the
          # alert active while a retry runs.
          expr = ''max_over_time(node_systemd_unit_state{job="node",name=~"nix-cache-update(-fast)?[.]service",state="failed"}[30m]) == 1'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "Flake input update failed on {{ $labels.host }}";
            description = "{{ $labels.name }} did not push its input update. A workstation build failed with the new inputs, or the push failed. Check journalctl -u {{ $labels.name }}.";
          };
        }
        {
          alert = "NixCachePrebuildFailed";
          # The timer retries a failed build every 10 minutes. The range keeps
          # the alert active while a retry runs.
          expr = ''max_over_time(node_systemd_unit_state{job="node",name="nix-cache-prebuild.service",state="failed"}[30m]) == 1'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "Workstation prebuild failed on {{ $labels.host }}";
            description = "The cache host could not build a workstation from main. Workstations build that commit locally. Check journalctl -u nix-cache-prebuild.";
          };
        }
        {
          alert = "AtuinServerFailed";
          expr = ''node_systemd_unit_state{job="node",name="atuin.service",state="failed"} == 1'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "Shell history sync server failed on {{ $labels.host }}";
            description = "atuin.service has failed. Hosts keep their local history and sync again when it runs. Check journalctl -u atuin.";
          };
        }
        {
          alert = "SystemdUnitFailed";
          # Exclude units that have dedicated alerts above.
          expr = ''node_systemd_unit_state{job="node",host=~"${servers}",state="failed",name!~"(btrfs-scrub@.+|nix-cache-update(-fast)?|nix-cache-prebuild|atuin)[.]service"} == 1'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "Systemd unit failed on {{ $labels.host }}";
            description = "{{ $labels.name }} has failed for 5 minutes. Check journalctl -u {{ $labels.name }}.";
          };
        }
        {
          alert = "NixOSRebootRequired";
          expr = ''time() - (nixos_reboot_required_since_seconds{job="node",host=~"${servers}"} > 0) > 14 * 24 * 60 * 60'';
          for = "30m";
          labels.severity = "warning";
          annotations = {
            summary = "Reboot pending on {{ $labels.host }}";
            description = "{{ $labels.host }} has a newer kernel, initrd, or kernel modules than the booted system for 14 days. Reboot when convenient.";
          };
        }
      ];
      grafanaRule = rule: {
        uid = "${rule.alert}-${rule.labels.severity}";
        title = "${rule.alert} (${rule.labels.severity})";
        condition = "B";
        inherit (rule) annotations labels;
        inherit (rule) for;
        noDataState = rule.noDataState or "OK";
        # Evaluation failures are monitoring errors, not evidence of a host fault.
        # Preserve existing alerts until a successful evaluation updates them.
        execErrState = "KeepLast";
        data = [
          {
            refId = "A";
            datasourceUid = "prometheus";
            relativeTimeRange = {
              from = 600;
              to = 0;
            };
            model = {
              datasource = {
                type = "prometheus";
                uid = "prometheus";
              };
              editorMode = "code";
              inherit (rule) expr;
              instant = true;
              range = false;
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
                    params = [ (rule.threshold or (-1)) ];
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
      config = {
        services.grafana.provision.alerting = lib.mkIf matrixEnabled {
          rules.settings.groups = [
            {
              orgId = 1;
              name = "selfhosted";
              folder = "Selfhosted";
              interval = "1m";
              rules = map grafanaRule rules;
            }
          ];
          contactPoints.settings.contactPoints = [
            {
              orgId = 1;
              name = "matrix";
              receivers = [
                {
                  uid = "matrix-webhook";
                  type = "webhook";
                  disableResolveMessage = false;
                  settings = {
                    url = "http://127.0.0.1:9187/grafana";
                    httpMethod = "POST";
                    authorization_scheme = "Bearer";
                    authorization_credentials = "$__file{${webhookTokenFile}}";
                  };
                }
              ];
            }
          ];
          policies.settings.policies = [
            {
              orgId = 1;
              receiver = "matrix";
              group_by = [
                "alertname"
                "host"
                "instance"
              ];
              group_wait = "30s";
              group_interval = "5m";
              repeat_interval = "4h";
            }
          ];
        };

        sops.secrets = lib.mkIf matrixEnabled (
          lib.mkMerge [
            {
              matrix.restartUnits = [ "matrix-notifier.service" ];
              "matrix-chat".restartUnits = [ "matrix-notifier.service" ];
            }
            (lib.mkIf podWatch {
              "matrix-kubernetes-token".restartUnits = [ "matrix-notifier.service" ];
            })
          ]
        );

        systemd.services.matrix-notifier-webhook-token = lib.mkIf matrixEnabled {
          description = "Generate the shared Grafana to Matrix webhook token";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Group = "grafana";
            StateDirectory = "matrix-notifier-webhook";
            StateDirectoryMode = "0750";
            UMask = "0027";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            CapabilityBoundingSet = "";
            RestrictAddressFamilies = "none";
            LockPersonality = true;
          };
          script = ''
            if [ ! -s "$STATE_DIRECTORY/token" ]; then
              ${lib.getExe pkgs.openssl} rand -hex 32 > "$STATE_DIRECTORY/token.tmp"
              mv "$STATE_DIRECTORY/token.tmp" "$STATE_DIRECTORY/token"
            fi
          '';
        };

        systemd.services.grafana = lib.mkIf matrixEnabled {
          after = [ "matrix-notifier-webhook-token.service" ];
          requires = [ "matrix-notifier-webhook-token.service" ];
        };

        systemd.services.matrix-notifier = lib.mkIf matrixEnabled {
          description = "Deliver Grafana alerts, Comin deployments, and Kubernetes pod changes to Matrix";
          wantedBy = [ "multi-user.target" ];
          after = [
            "network-online.target"
            "prometheus.service"
            "matrix-notifier-webhook-token.service"
          ]
          ++ lib.optional podWatch "k3s.service";
          requires = [ "matrix-notifier-webhook-token.service" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "simple";
            DynamicUser = true;
            StateDirectory = "matrix-notifier";
            LoadCredential = [
              "matrix:${config.sops.secrets.matrix.path}"
              "matrix-chat:${config.sops.secrets."matrix-chat".path}"
              "webhook-token:${webhookTokenFile}"
            ]
            ++ lib.optionals podWatch [
              # The token of the read-only ServiceAccount that flux-config declares.
              "kubernetes-token:${config.sops.secrets."matrix-kubernetes-token".path}"
              "kubernetes-ca:/var/lib/rancher/k3s/server/tls/server-ca.crt"
            ];
            ExecStart =
              "${lib.getExe pkgs.python3} -Es ${./matrix-notifier.py} ${credentials}/matrix ${credentials}/matrix-chat ${credentials}/webhook-token /var/lib/matrix-notifier ${lib.escapeShellArg servers}"
              + lib.optionalString podWatch " ${credentials}/kubernetes-token ${credentials}/kubernetes-ca";
            Restart = "on-failure";
            RestartSec = "10s";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            CapabilityBoundingSet = "";
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
            ];
            LockPersonality = true;
            UMask = "0077";
          };
        };
      };
    };
}
