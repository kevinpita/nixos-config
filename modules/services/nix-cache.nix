{ config, lib, ... }:
let
  port = 5000;
  hosts = config.flake.nixosConfigurations;
  # Hosts that serve their store, and workstations that switch from it.
  cacheHosts = lib.filter (host: host.config.services.harmonia.cache.enable) (lib.attrValues hosts);
  prebuildHosts = lib.attrNames (
    lib.filterAttrs (_: host: host.config.nixCache.prebuild or false) hosts
  );
  updateHosts = lib.attrNames (
    lib.filterAttrs (
      _: host:
      (host.config.nixCache.prebuild or false)
      || (host.config.services.comin.enable or false)
      || lib.elem "server" (host.config.host.roles or [ ])
    ) hosts
  );
  selectHosts =
    names:
    let
      attrs = lib.concatMapStringsSep " " (h: "${lib.strings.escapeNixIdentifier h} = null;") names;
    in
    "cfgs: builtins.mapAttrs (_: c: c.config.system.build.toplevel) (builtins.intersectAttrs { ${attrs} } cfgs)";
in
{
  flake.modules.nixos.nix-cache-server =
    {
      config,
      lib,
      pkgs,
      ciMode,
      username,
      ...
    }:
    let
      stateDirectory = "/var/lib/nix-cache-prebuild";
      repository = "https://github.com/kevinpita/nixos-config.git";
      serviceDefaults = {
        after = [
          "network-online.target"
          "sops-nix.service"
        ];
        wants = [ "network-online.target" ];
        environment = {
          HOME = "/root";
          # Reuse Comin's GitHub identity for the private flake inputs.
          inherit (config.systemd.services.comin.environment) GIT_SSH_COMMAND;
        };
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "nix-cache-prebuild";
          MemoryHigh = "12G";
          MemoryMax = "16G";
          Nice = 10;
        };
      };
      script =
        name: text:
        lib.getExe (
          pkgs.writeShellApplication {
            inherit name text;
            runtimeInputs = [
              config.nix.package
              pkgs.coreutils
              pkgs.git
              pkgs.nix-fast-build
              pkgs.openssh
              pkgs.util-linux
            ];
          }
        );
      prebuildSelect = selectHosts prebuildHosts;
      updateSelect = selectHosts updateHosts;
    in
    {
      options.nixCache.publicKey = lib.mkOption {
        type = lib.types.nonEmptyStr;
        example = "cache-1:AAAA…=";
        description = "Public half of this host's cache signing key, trusted by workstations.";
      };

      config = {
        services.harmonia = {
          cache = {
            enable = true;
            settings.bind = "[::]:${toString port}";
            signKeyPaths = [
              (
                if ciMode then
                  "/run/secrets/nix-cache-signing-key"
                else
                  config.sops.secrets.nix-cache-signing-key.path
              )
            ];
          };
        };

        sops.secrets = lib.mkIf (!ciMode) {
          nix-cache-signing-key.restartUnits = [ "harmonia.service" ];
        };

        assertions = [
          {
            assertion = config.services.tailscale.enable && config.networking.firewall.enable;
            message = "Harmonia Nix cache requires Tailscale and the host firewall.";
          }
        ];

        networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
          port
        ];

        services.prometheus.exporters.node.extraFlags = [
          "--collector.textfile.directory=${stateDirectory}"
        ];

        # Build each workstation from the newest main commit. The out-links are
        # GC roots, so harmonia keeps serving the latest closures.
        systemd.services.nix-cache-prebuild = lib.recursiveUpdate serviceDefaults {
          description = "Prebuild workstation systems for the Nix cache";
          serviceConfig.ExecStart = script "nix-cache-prebuild" ''
            revision=$(git ls-remote ${repository} refs/heads/main | cut -f1)
            [[ -n "$revision" ]] || { echo "Could not resolve main" >&2; exit 1; }
            # Publish main, so Grafana can compare the revision of each host with it.
            {
              printf '# HELP nix_cache_main_revision_info Newest commit of main that the cache host resolved.\n'
              printf '# TYPE nix_cache_main_revision_info gauge\n'
              printf 'nix_cache_main_revision_info{revision="%s"} 1\n' "$revision"
            } > ${stateDirectory}/.main.prom.tmp
            mv -f ${stateDirectory}/.main.prom.tmp ${stateDirectory}/main.prom
            if [[ "$(cat ${stateDirectory}/revision 2>/dev/null || true)" == "$revision" ]]; then
              exit 0
            fi

            echo "Building prebuild hosts at $revision"
            nix-fast-build --no-nom \
              --eval-workers 2 --eval-max-memory-size 4096 \
              --out-link "${stateDirectory}/host" \
              --flake "git+${repository}?rev=$revision#nixosConfigurations" \
              --select ${lib.escapeShellArg prebuildSelect}

            # Remove legacy per-host symlinks from before nix-fast-build's host-<name> naming.
            for host in ${lib.escapeShellArgs prebuildHosts}; do
              rm -f "${stateDirectory}/$host"
            done
            echo "$revision" > ${stateDirectory}/revision
          '';
        };

        # Update flake inputs on top of main, build every workstation and server
        # with the result, and push the update to main only when all builds pass.
        # With input arguments, check those inputs before updating them all.
        # Workstations then pull a lock whose closures are cached.
        # Comin also deploys this commit to the servers. The checkout always
        # follows the remote main, including force pushes. The update also moves
        # omp, orca, and exrpd to their newest releases, which changes flake.nix,
        # omp/natives.json, orca/release.json, and exrpd/releases.json.
        systemd.services.nix-cache-update = lib.recursiveUpdate serviceDefaults {
          description = "Prebuild workstation and server systems with updated flake inputs";
          serviceConfig.ExecStart = script "nix-cache-update" ''
            # The daily and the 2-hour update share the checkout, so one
            # waits for the other.
            exec 9>${stateDirectory}/update.lock
            flock 9
            checkout=${stateDirectory}/update-checkout
            if [[ ! -d "$checkout/.git" ]]; then
              git clone --quiet ${repository} "$checkout"
            fi
            cd "$checkout"
            sync_main() {
              git fetch --quiet origin main
              git reset --quiet --hard origin/main
              git clean --quiet -fd
            }
            files=(flake.lock flake.nix omp/natives.json orca/release.json exrpd/releases.json)
            is_update_commit() {
              git rev-parse --verify --quiet HEAD^ >/dev/null || return 1
              [[ "$(git log -1 --format=%s HEAD)" == "chore: update flake.lock" ]] || return 1
              local changed f allowed
              while IFS= read -r changed; do
                [[ -n "$changed" ]] || continue
                allowed=0
                for f in "''${files[@]}"; do
                  if [[ "$changed" == "$f" ]]; then
                    allowed=1
                    break
                  fi
                done
                (( allowed )) || return 1
              done < <(git diff-tree --no-commit-id --name-only -r HEAD)
            }
            # Comin deploys only commits signed by an allowed key.
            # Amend when HEAD is already an update commit so consecutive updates squash into one.
            commit_lock() {
              if is_update_commit && git diff --quiet HEAD^ -- "''${files[@]}"; then
                git reset --quiet --hard HEAD^
                return 0
              fi
              local -a commit_args=(
                --quiet
                --gpg-sign
                --message "chore: update flake.lock"
              )
              if is_update_commit; then
                commit_args=(--amend --reset-author "''${commit_args[@]}")
              fi
              git -c user.name="Kevin Pita" -c user.email=gitkevin@pm.me \
                -c gpg.format=ssh -c user.signingkey=/home/${username}/.ssh/id_ed25519_sign \
                commit "''${commit_args[@]}" -- "''${files[@]}"
            }

            sync_main
            base=$(git rev-parse HEAD)
            ${lib.getExe pkgs.omp-pin-release}
            if (( $# > 0 )); then
              nix flake update "$@" --flake "git+file://$checkout"
              if git diff --quiet -- "''${files[@]}"; then
                echo "No new omp or herdr release"
                exit 0
              fi
            fi
            ${lib.getExe pkgs.orca-pin-release}
            ${lib.getExe pkgs.exrpd-pin-release}
            nix flake update --flake "git+file://$checkout"
            if git diff --quiet -- "''${files[@]}"; then
              echo "Inputs are already current"
              exit 0
            fi
            commit_lock
            updated=$(git rev-parse HEAD)

            echo "Building workstation and server hosts with updated inputs"
            nix-fast-build --no-nom \
              --eval-workers 2 --eval-max-memory-size 4096 \
              --out-link "${stateDirectory}/update" \
              --flake "git+file://$checkout#nixosConfigurations" \
              --select ${lib.escapeShellArg updateSelect}

            # If main moved during the builds, put the built update on the new
            # main. If the new main changed one of the updated files, keep
            # that change and discard this update.
            for _ in 1 2 3; do
              git fetch --quiet origin main
              if ! git diff --quiet "$base" origin/main -- "''${files[@]}"; then
                echo "main changed ''${files[*]} during the builds, discarding this update"
                sync_main
                exit 0
              fi
              if [[ "$(git rev-parse origin/main)" != "$base" ]]; then
                sync_main
                base=$(git rev-parse HEAD)
                git checkout --quiet "$updated" -- "''${files[@]}"
                commit_lock
              fi
              if git push --quiet --force-with-lease="refs/heads/main:$base" git@github.com:kevinpita/nixos-config.git HEAD:refs/heads/main; then
                exit 0
              fi
            done
            echo "Could not push the updated lock" >&2
            exit 1
          '';
        };

        # Check for new omp and herdr releases every 2 hours.
        systemd.services.nix-cache-update-fast = lib.recursiveUpdate serviceDefaults {
          description = "Prebuild workstation systems with new omp and herdr releases";
          serviceConfig.ExecStart = "${config.systemd.services.nix-cache-update.serviceConfig.ExecStart} oh-my-pi herdr-nix";
        };

        systemd.timers.nix-cache-prebuild = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "5min";
            OnUnitInactiveSec = "10min";
          };
        };

        systemd.timers.nix-cache-update = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "daily";
            Persistent = true;
            RandomizedDelaySec = "1h";
          };
        };

        systemd.timers.nix-cache-update-fast = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "5min";
            OnUnitInactiveSec = "2h";
          };
        };
      };
    };

  flake.modules.nixos.workstation =
    { lib, ... }:
    {
      options.nixCache.prebuild = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether cache hosts prebuild this host's system.";
      };
    };

  # Every host downloads from the cache hosts. A cache host skips itself.
  flake.modules.nixos.base =
    {
      config,
      lib,
      tailnetDomain,
      ...
    }:
    let
      otherCacheHosts = lib.filter (
        host: host.config.networking.hostName != config.networking.hostName
      ) cacheHosts;
    in
    {
      nix.settings = {
        extra-substituters = map (
          host: "http://${host.config.networking.hostName}.${tailnetDomain}:${toString port}"
        ) otherCacheHosts;
        extra-trusted-public-keys = map (host: host.config.nixCache.publicKey) otherCacheHosts;
        connect-timeout = 5;
        fallback = true;
      };
    };
}
