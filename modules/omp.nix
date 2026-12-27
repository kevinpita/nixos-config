{
  config,
  inputs,
  lib,
  ...
}:
let
  authBrokerPort = 8765;
  hosts = lib.attrValues config.flake.nixosConfigurations;
in
{
  flake.modules.nixos.ai =
    {
      config,
      lib,
      pkgs,
      username,
      tailnetDomain,
      ciMode,
      ...
    }:
    let
      repo = config.programs.nh.flake;
      userHome = config.users.users.${username}.home;
      system = pkgs.stdenv.hostPlatform.system;
      # The broker host owns the logins in its agent.db. Every other host
      # on the tailnet reads them from the broker. A host off the tailnet,
      # such as a sandbox VM, cannot reach the broker and gets no token.
      authBrokerHost = lib.findSingle (
        host: host.config.omp.authBroker.enable or false
      ) null (throw "Only one host can enable omp.authBroker.") hosts;
      authBrokerUrl =
        if config.omp.authBroker.enable then
          "http://127.0.0.1:${toString authBrokerPort}"
        else if authBrokerHost != null && config.services.tailscale.enable then
          "http://${authBrokerHost.config.networking.hostName}.${tailnetDomain}:${toString authBrokerPort}"
        else
          null;
      ompUsageDirectory = "omp-usage-tracking";
      # Work AWS credentials are present in the environment, model calls must
      # never be billed to that account through Bedrock.
      ompProviderPolicy = (pkgs.formats.yaml { }).generate "omp-provider-policy.yml" {
        disabledProviders = [
          "amazon-bedrock"
          "bedrock-mantle"
        ];
      };
      # omp asks before a cluster write or a push, and a headless subagent
      # gets a refusal. This is an approval policy, not containment: it does
      # not cover `eval` or a verb that is not listed. The leading * also
      # matches an environment prefix and a push inside `bash -c '...'`, and
      # the second form of each rule matches a flag before the verb, such as
      # `git -C dir push`. Globs cannot skip `stash` after such a flag, so
      # `git -C dir stash push` also asks.
      ompBashPolicy = (pkgs.formats.yaml { }).generate "omp-bash-policy.yml" {
        bash.patterns =
          let
            prompt = match: {
              inherit match;
              approval = "prompt";
            };
            writes =
              tool: verbs:
              lib.concatMap (verb: [
                (prompt "*${tool} ${verb} *")
                (prompt "*${tool} -* ${verb} *")
              ]) verbs;
          in
          writes "kubectl" [
            "apply"
            "create"
            "replace"
            "patch"
            "edit"
            "delete"
            "scale"
            "autoscale"
            "exec"
            "cp"
            "label"
            "annotate"
            "taint"
            "cordon"
            "uncordon"
            "drain"
            "set"
            "expose"
            "run"
            "attach"
            "debug"
            "certificate"
            "rollout restart"
            "rollout undo"
            "rollout pause"
            "rollout resume"
          ]
          ++ writes "helm" [
            "install"
            "upgrade"
            "uninstall"
            "delete"
            "rollback"
            "test"
            "push"
          ]
          ++ [
            (prompt "*git push*")
            (prompt "*git -* push*")
          ];
      };
      # A worker that the user tags with `^provider/model` has no model role,
      # so omp gives it the `default` fallback chain. The user chooses the
      # model, so this chain is empty: the worker retries its own model and
      # then fails with an error that names it. The main session uses the same
      # chain. The chains of the named roles stay in omp/config.yml.
      ompFallbackPolicy = (pkgs.formats.yaml { }).generate "omp-fallback-policy.yml" {
        retry.fallbackChains.default = [ ];
      };
      # The default preset with `status` and `token_rate` after `model`.
      # The provider-status extension renders the active provider id in
      # `status`.
      ompStatusLine = (pkgs.formats.yaml { }).generate "omp-status-line.yml" {
        statusLine = {
          preset = "custom";
          leftSegments = [
            "pi"
            "vim"
            "model"
            "status"
            "token_rate"
            "mode"
            "collab"
            "stream"
            "path"
            "git"
            "pr"
            "context_pct"
            "cost"
          ];
          rightSegments = [ "session_name" ];
          # Extension statuses already render in the `status` segment.
          showHookStatus = false;
          segmentOptions = {
            model.showThinkingLevel = true;
            path = {
              abbreviate = true;
              maxLength = 40;
              stripWorkPrefix = true;
            };
            git = {
              showBranch = true;
              showStaged = true;
              showUnstaged = true;
              showUntracked = true;
            };
          };
        };
      };
      # Nix owns the omp version, so `omp update` cannot apply.
      ompNoUpdateCheck = (pkgs.formats.yaml { }).generate "omp-no-update-check.yml" {
        startup.checkUpdate = false;
      };
      # Python eval needs an interpreter on every host, including servers
      # without the development aspect.
      ompPython = (pkgs.formats.yaml { }).generate "omp-python.yml" {
        python.interpreter = lib.getExe pkgs.python3;
      };
      # Upstream publishes the native addon with each release, so no host
      # compiles Rust for omp. omp/natives.json pins that addon, and
      # omp-pin-release keeps it on the release tag of the oh-my-pi input.
      # The addon replaces upstream's crane build, which its package reaches
      # only through craneLib.buildPackage.
      ompNatives = lib.importJSON ../omp/natives.json;
      ompBasePackage =
        assert lib.assertMsg (inputs.oh-my-pi.packages.${system}.default.version == ompNatives.version)
          "omp/natives.json pins omp ${ompNatives.version}, but the oh-my-pi input is another release. Run `update`.";
        (inputs.oh-my-pi.packages.${system}.default.override {
          craneLib.buildPackage =
            { passthru, ... }:
            pkgs.runCommand "omp-native-prebuilt-${ompNatives.version}"
              {
                src = pkgs.fetchurl {
                  url = "https://registry.npmjs.org/@oh-my-pi/pi-natives-linux-x64/-/pi-natives-linux-x64-${ompNatives.version}.tgz";
                  inherit (ompNatives) hash;
                };
                passthru = { inherit (passthru) platform; };
              }
              ''
                mkdir -p "$out/lib"
                tar -xzOf "$src" "package/${passthru.platform.addon}" \
                  > "$out/lib/${passthru.platform.nativeLibrary}"
              '';
        }).overrideAttrs
          (old: {
            # OpenCode Go uses an API key. The security auth gate accepts a
            # provider key only when the provider declares the APIs its transport
            # resolves, so add them to the auth rule and recompile the catalog.
            patches = (old.patches or [ ]) ++ [ ../omp/patches/security-opencode-go.patch ];
            # gen:compat loads pi_natives, which upstream prepares after preBuild.
            buildPhase =
              let
                compile = "BUN_COMPILE_EXECUTABLE_PATH=";
              in
              assert lib.assertMsg (lib.hasInfix compile old.buildPhase)
                "OMP build changed. Check where to regenerate the catalog before compilation.";
              lib.replaceString compile "(cd packages/catalog && bun run gen:compat)\n${compile}" old.buildPhase;
            # The smoke test gives its daemon 10 s to start, which a host busy
            # with parallel builds can miss. Retry only that timeout, so that a
            # crash still fails the build.
            installCheckPhase =
              let
                smokeTest = ''smokeOutput="$(HOME="$TMPDIR" "$out/bin/omp" --smoke-test)"'';
              in
              assert lib.assertMsg (lib.hasInfix smokeTest old.installCheckPhase)
                "OMP install check changed. Check where to retry the smoke test.";
              lib.replaceString smokeTest ''
                for attempt in 1 2 3 4 5; do
                  smokeStatus=0
                  smokeOutput="$(HOME="$TMPDIR" "$out/bin/omp" --smoke-test 2>"$TMPDIR/smoke-stderr")" || smokeStatus=$?
                  cat "$TMPDIR/smoke-stderr" >&2
                  if [ "$smokeStatus" -ne 1 ] || ! grep -q "The omp daemon did not answer at" "$TMPDIR/smoke-stderr"; then
                    break
                  fi
                done
                [ "$smokeStatus" -eq 0 ] || exit "$smokeStatus"
              '' old.installCheckPhase;
          });
      # pstack is a Claude Code plugin; omp loads that format through
      # --plugin-dir. Its poteto-mode scripts install commander into their own
      # directory on first run, which a store path cannot allow, so the
      # dependency is vendored here.
      pstackCommander = pkgs.fetchurl {
        url = "https://registry.npmjs.org/commander/-/commander-14.0.0.tgz";
        hash = "sha512-2uM9rYjPvyq39NwLRqaiLtWHyDC1FvryJDa2ATTVims5YAS4PupsEQsDvP14FqhFr0P49CYDugi59xaxJlTXRA==";
      };
      pstackPlugin = pkgs.runCommand "pstack-plugin" { } ''
        cp -r ${inputs.pstack}/plugins/pstack "$out"
        chmod -R u+w "$out"
        scripts="$out/skills/poteto-mode/scripts"
        if ! grep -qF '"commander": ["commander@14.0.0"' "$scripts/bun.lock"; then
          echo "pstack changed its commander version; update pstackCommander" >&2
          exit 1
        fi
        mkdir -p "$scripts/node_modules/commander"
        tar -xzf ${pstackCommander} -C "$scripts/node_modules/commander" --strip-components=1
        # bootstrap.ts skips `bun install` when this key matches.
        { cat "$scripts/package.json"; printf '\0'; cat "$scripts/bun.lock"; } \
          | sha256sum | cut -d' ' -f1 > "$scripts/node_modules/.poteto-mode-tools-install-key"
      '';
      # Antigravity bills plugin subagents at 4x quota (antigravity-cli#1890),
      # so omit agents/ and let pstack map them to built-in self/research.
      pstackPluginAgy = pkgs.runCommand "pstack-plugin-agy" { } ''
        cp -r ${pstackPlugin} "$out"
        chmod -R u+w "$out"
        rm -rf "$out/agents"
      '';
      # `omp --<name>` adds the plugin directory that omp.optInPluginDirs.<name>
      # names for that run. The wrapper removes the flag before omp parses it.
      # Arguments after `--` are message text and stay unchanged.
      ompPlugins = ''
        n=$#
        literal=
        for ((i = 0; i < n; i++)); do
          arg=$1
          shift
          if [ -n "$literal" ]; then
            set -- "$@" "$arg"
            continue
          fi
          case $arg in
          --) literal=1; set -- "$@" "$arg" ;;
          ${lib.concatLines (
            lib.mapAttrsToList (
              name: dir: "--${name}) set -- \"$@\" --plugin-dir ${dir} ;;"
            ) config.omp.optInPluginDirs
          )}
          *) set -- "$@" "$arg" ;;
          esac
        done
        if [ "''${OMP_EVAL_WORKER-}" != 1 ]; then
          set -- --plugin-dir ${pstackPlugin} "$@"
        fi
      '';
      # PI_CONFIG_FILES layers above ~/.omp/agent/config.yml, so runtime
      # settings edits cannot re-enable the providers or the update check, or
      # change the status line, the bash approval policy, or the empty default
      # fallback chain.
      # omp cannot see the outer terminal through herdr, so it shows image
      # placeholders. herdr forwards Kitty graphics to Ghostty. Unicode
      # placeholders stay off because herdr stretches them (herdr#4858).
      ompPackage = pkgs.symlinkJoin {
        name = "omp-${ompBasePackage.version}";
        paths = [ ompBasePackage ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram "$out/bin/omp" \
            --prefix PI_CONFIG_FILES : ${ompProviderPolicy} \
            --prefix PI_CONFIG_FILES : ${ompBashPolicy} \
            --prefix PI_CONFIG_FILES : ${ompFallbackPolicy} \
            --prefix PI_CONFIG_FILES : ${ompStatusLine} \
            --prefix PI_CONFIG_FILES : ${ompNoUpdateCheck} \
            --prefix PI_CONFIG_FILES : ${ompPython} \
            ${
              lib.optionalString (authBrokerUrl != null) "--set-default OMP_AUTH_BROKER_URL ${authBrokerUrl}"
            } \
            --run 'if [ "''${TERM_PROGRAM-}" = herdr ]; then export PI_FORCE_IMAGE_PROTOCOL="''${PI_FORCE_IMAGE_PROTOCOL-kitty}" PI_KITTY_PLACEHOLDERS="''${PI_KITTY_PLACEHOLDERS-0}"; fi' \
            --run ${lib.escapeShellArg ompPlugins}
        '';
      };
      prArtifactSkill = "${pkgs.gh-pr-artifact}/share/skills/gh-pr-artifact/gh-pr-artifact";
      withPackagedSkills =
        skills:
        pkgs.runCommand "agent-skills" { } ''
          mkdir "$out"
          for skill in ${skills}/*/; do
            [ -f "$skill/SKILL.md" ] && ln -s "''${skill%/}" "$out/"
          done
          ln -s \
            ${pkgs.forklab}/share/forklab/.agents/skills/forklab \
            ${prArtifactSkill} \
            "$out"/
        '';
      # impeccable's launcher runs the engine at scripts/bin/<os>-<arch>/ when
      # its version matches scripts/VERSION, and downloads it into ~/.impeccable
      # otherwise. The engine is pinned here with the digest from the skill's
      # own manifest, so updating the input updates both.
      impeccableSource = "${inputs.impeccable}/.pi/skills/impeccable";
      impeccableVersion = lib.fileContents "${impeccableSource}/scripts/VERSION";
      impeccableArch =
        {
          x86_64-linux = "x64";
          aarch64-linux = "arm64";
        }
        .${system};
      impeccableAsset = "impeccable-linux-${impeccableArch}";
      impeccableEngine = pkgs.fetchurl {
        url = "https://github.com/pbakaus/impeccable/releases/download/engine-v${impeccableVersion}/${impeccableAsset}";
        sha256 = lib.pipe "${impeccableSource}/scripts/engine-checksums.txt" [
          lib.fileContents
          (lib.splitString "\n")
          (lib.findFirst (lib.hasPrefix "${impeccableVersion} ${impeccableAsset} ") (
            throw "impeccable has no checksum for ${impeccableAsset} ${impeccableVersion}"
          ))
          (lib.splitString " ")
          lib.last
        ];
      };
      impeccableSkill =
        pkgs.runCommand "impeccable-skill" { nativeBuildInputs = [ pkgs.makeWrapper ]; }
          ''
            mkdir "$out"
            skill="$out/impeccable"
            cp -r ${impeccableSource} "$skill"
            chmod -R u+w "$skill"
            # The instructions call the launcher by its path in a project install.
            grep -rlF .pi/skills/impeccable/scripts "$skill" \
              | xargs sed -i "s|\.pi/skills/impeccable/scripts|$skill/scripts|g"
            install -Dm755 ${impeccableEngine} "$out/libexec/impeccable"
            # Updates come from the flake input. Live mode applies copy edits in
            # the chat session instead of starting codex or claude without a sandbox.
            makeWrapper "$out/libexec/impeccable" "$skill/scripts/bin/linux-${impeccableArch}/impeccable" \
              --set-default IMPECCABLE_NO_UPDATE_CHECK 1 \
              --set-default IMPECCABLE_NO_TELEMETRY 1 \
              --set-default IMPECCABLE_LIVE_COPY_AGENT chat
          '';
      # In nixpkgs, `obsidian` starts the desktop app and `obsidian-cli` is the CLI.
      obsidianCliSkill = pkgs.runCommand "obsidian-cli-skill" { } ''
        mkdir "$out"
        skill="$out/obsidian-cli"
        cp -r ${inputs.obsidian-skills}/plugins/obsidian/skills/obsidian-cli "$skill"
        chmod -R u+w "$skill"
        sed -i 's/\bobsidian\([ `]\)/obsidian-cli\1/g' "$skill/SKILL.md"
        substituteInPlace "$skill/SKILL.md" \
          --replace-fail 'Requires Obsidian to be open.' \
            'Requires Obsidian to be open. Never run `obsidian`: on this system it opens the desktop app.'
      '';
      withExternalSkills =
        skills:
        pkgs.runCommand "external-skills" { } ''
          mkdir "$out"
          ln -s ${skills}/* \
            ${impeccableSkill}/impeccable \
            ${inputs.unslop-ui}/skills/unslop-ui \
            ${inputs.mattpocock-skills}/skills/engineering/domain-modeling \
            ${inputs.mattpocock-skills}/skills/productivity/writing-for-agents \
            ${inputs.marekkirejczyk-skills}/skills/make-code-readable-again \
            ${inputs.marekkirejczyk-skills}/skills/refactor-tests \
            ${inputs.marekkirejczyk-skills}/skills/dont-repeat-yourself \
            ${inputs.marekkirejczyk-skills}/skills/self-documented-code \
            ${inputs.awesome-copilot}/skills/create-readme \
            ${inputs.awesome-copilot}/skills/github-actions-hardening \
            ${obsidianCliSkill}/obsidian-cli \
            ${inputs.obsidian-skills}/plugins/obsidian/skills/obsidian-markdown \
            ${inputs.grafana-skills}/skills/grafana-core/grafana-oss \
            ${inputs.gh-stack-skills}/skills/gh-stack \
            "$out"/
        '';
      agentSkills = withExternalSkills (withPackagedSkills ../agents/skills);
      sharedInstructions =
        builtins.readFile ../agents/AGENTS.md + "\n" + builtins.readFile ../agents/RULES.md;
    in
    {
      imports = [
        inputs.oh-my-pi.nixosModules.default
        {
          options.omp.authBroker.enable = lib.mkEnableOption "the omp auth broker for the other hosts on the tailnet";
          # Aspects add optional skills and MCP servers here. ~/.omp/agent/skills
          # is one read-only store link and mcp.json stays user-writable.
          options.omp.optInPluginDirs = lib.mkOption {
            type = lib.types.attrsOf lib.types.package;
            default = { };
            description = "Local plugin directories that `omp --<name>` passes to omp with --plugin-dir.";
          };
        }
      ];

      programs.nix-ld.enable = true;
      environment.systemPackages = [
        pkgs.codex
        (pkgs.symlinkJoin {
          name = pkgs.antigravity-cli.name;
          paths = [ pkgs.antigravity-cli ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram "$out/bin/agy" \
              --add-flags "--dangerously-skip-permissions" \
              --run 'if [ -f "$HOME/.gemini/gitconfig" ]; then export GIT_CONFIG_GLOBAL="$HOME/.gemini/gitconfig"; fi'
          '';
        })
        pkgs.ccusage
        (pkgs.writeShellApplication {
          name = "agyu";
          runtimeInputs = [
            pkgs.jq
            pkgs.util-linux
          ];
          text = ''
            export ANTIGRAVITY_DATA_DIR="$HOME/.gemini/antigravity-cli"
            ${lib.getExe pkgs.ccusage} antigravity daily --offline --json |
              jq -r '
                ["Date", "Model", "Input", "Output", "Cache write", "Cache read"],
                (.daily[] | .date as $date | .modelBreakdowns[] |
                  select(.modelName | startswith("gemini-")) |
                  [$date, .modelName, .inputTokens, .outputTokens, .cacheCreationTokens, .cacheReadTokens])
                | @tsv
              ' |
              column -t -s $'\t'
          '';
        })
      ]
      ++ lib.optional config.omp.authBroker.enable (
        pkgs.writeShellScriptBin "omp-usage-report" ''
          exec ${lib.getExe pkgs.python3} ${../omp/usage/track.py} \
            --state-dir /var/lib/${ompUsageDirectory} report "$@"
        ''
      );

      programs.omp = {
        enable = true;
        package = ompPackage;
      };

      services.prometheus.exporters.node.extraFlags = lib.mkIf config.omp.authBroker.enable [
        "--collector.textfile.directory=/var/lib/${ompUsageDirectory}"
      ];

      systemd.services.omp-usage-tracking = lib.mkIf config.omp.authBroker.enable {
        description = "Collect OMP subscription quotas and broker usage";
        wants = [ "omp-auth-broker.service" ];
        after = [ "omp-auth-broker.service" ];
        environment.HOME = userHome;
        serviceConfig = {
          Type = "oneshot";
          User = username;
          StateDirectory = ompUsageDirectory;
          StateDirectoryMode = "0755";
          TimeoutStartSec = "1min";
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          LockPersonality = true;
          CapabilityBoundingSet = "";
          ReadWritePaths = [ "${userHome}/.omp" ];
        };
        script = ''
          exec ${lib.getExe pkgs.python3} ${../omp/usage/track.py} --state-dir "$STATE_DIRECTORY" collect \
            --omp ${ompPackage}/bin/omp --db "$HOME/.omp/agent/agent.db" \
            --hostname ${lib.escapeShellArg config.networking.hostName}
        '';
      };

      systemd.timers.omp-usage-tracking = lib.mkIf config.omp.authBroker.enable {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnUnitActiveSec = "5min";
          AccuracySec = "10s";
        };
      };

      # Runs as the user so it serves the logins in ~/.omp/agent/agent.db.
      # It listens on loopback only. Tailscale Serve publishes the port to the
      # tailnet and sends the peer address in X-Forwarded-For. The bearer token
      # in the sops secret below protects every route except the health check.
      systemd.tmpfiles.rules = lib.mkIf config.omp.authBroker.enable [
        "d ${userHome}/.omp 0755 ${username} ${config.users.users.${username}.group} -"
        "d ${userHome}/.omp/agent 0700 ${username} ${config.users.users.${username}.group} -"
      ];

      systemd.services.omp-auth-broker = lib.mkIf config.omp.authBroker.enable {
        description = "omp auth broker";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        environment.HOME = userHome;
        serviceConfig = {
          User = username;
          ExecStart = "${ompPackage}/bin/omp auth-broker serve --bind=127.0.0.1:${toString authBrokerPort} --trust-proxy-headers";
          Restart = "on-failure";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          CapabilityBoundingSet = "";
          ReadWritePaths = [ "${userHome}/.omp/agent" ];
          ReadOnlyPaths = [
            "-${userHome}/.omp/auth-broker.token"
            "-/run/secrets/omp-auth-broker-token"
          ];
        };
      };

      # Serve matches the Host header, so clients must use the MagicDNS name.
      # nixpkgs services.tailscale.serve configures Tailscale Services, which
      # need a tagged node, so this sets a plain node Serve instead.
      systemd.services.omp-auth-broker-serve = lib.mkIf config.omp.authBroker.enable {
        description = "Publish the omp auth broker on the tailnet";
        wantedBy = [ "multi-user.target" ];
        after = [
          "tailscaled.service"
          "tailscaled-autoconnect.service"
          "tailscaled-set.service"
        ];
        wants = [ "tailscaled.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${lib.getExe config.services.tailscale.package} serve --bg --http=${toString authBrokerPort} http://127.0.0.1:${toString authBrokerPort}";
          ExecStop = "${lib.getExe config.services.tailscale.package} serve --http=${toString authBrokerPort} off";
          # tailscaled can start before the node is logged in.
          Restart = "on-failure";
          RestartSec = "30s";
        };
      };

      # sops-nix creates missing parents of the token path as root. Create
      # ~/.omp first so a fresh host does not get a root-owned omp directory.
      system.activationScripts = lib.mkIf (!ciMode && authBrokerUrl != null) {
        ompConfigDir = lib.stringAfter [ "users" "groups" ] ''
          if [ ! -e ${userHome}/.omp ]; then
            install -d -o ${username} -g ${config.users.users.${username}.group} ${userHome}/.omp
          fi
        '';
        setupSecrets.deps = [ "ompConfigDir" ];
      };

      # The broker and its clients read the shared bearer token from the
      # default token path.
      sops.secrets = lib.optionalAttrs (!ciMode && authBrokerUrl != null) {
        "omp-auth-broker-token" = {
          sopsFile = "${inputs.nixos-secrets}/secrets/common.yaml";
          owner = username;
          mode = "0600";
          path = "${userHome}/.omp/auth-broker.token";
          restartUnits = lib.optional config.omp.authBroker.enable "omp-auth-broker.service";
        };
      };

      home-manager.users.${username} =
        { config, lib, ... }:
        {
          # Direct symlinks to repo paths so omp settings edits on any host
          # land in the working tree as a git diff. Logins stay in
          # ~/.omp/agent/agent.db on the auth broker host, or on each host
          # when no host runs the broker. mkOutOfStoreSymlink does not
          # work here: it links through the Nix store, and an in-place
          # rewrite next to the first hop fails with EROFS.
          home.activation.linkOmpConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run ln -sfn $VERBOSE_ARG \
              "${repo}/omp/config.yml" \
              "${config.home.homeDirectory}/.omp/agent/config.yml"
            run ln -sfn $VERBOSE_ARG \
              "${repo}/omp/WATCHDOG.yml" \
              "${config.home.homeDirectory}/.omp/agent/WATCHDOG.yml"
          '';

          # Direct symlink to the repo file so agy settings stay shared and
          # editable on every host. agy writes settings atomically, so an
          # in-TUI edit can replace the symlink until the next switch.
          home.activation.linkAgyConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run mkdir -p $VERBOSE_ARG "${config.home.homeDirectory}/.gemini/antigravity-cli"
            run ln -sfn $VERBOSE_ARG \
              "${repo}/agy/settings.json" \
              "${config.home.homeDirectory}/.gemini/antigravity-cli/settings.json"
          '';

          home.file = {
            ".claude/CLAUDE.md".text = sharedInstructions;
            ".claude/skills/gh-pr-artifact".source = prArtifactSkill;
            ".codex/AGENTS.md".text = sharedInstructions;
            # Codex manages .system alongside these catalogs. Orca installs its
            # own skills in ~/.agents/skills, which Codex also reads.
            ".codex/skills/shared".source = agentSkills;
            ".codex/skills/pstack".source = "${pstackPlugin}/skills";

            ".gemini/config/AGENTS.md".text = sharedInstructions;
            ".gemini/config/skills.json".text = builtins.toJSON {
              entries = [ { path = "${agentSkills}"; } ];
            };
            ".gemini/config/plugins/pstack".source = pstackPluginAgy;
            ".gemini/config/pstack-models.md".text = ''
              # pstack model configuration

              feature, refactoring: inherit-parent
              bug-fix: inherit-parent
              perf-issue: inherit-parent
              hillclimb: inherit-parent
              judgment and prose: inherit-parent
              strongest judgment: inherit-parent
              arena runners: inherit-parent
              arena cross-judge pool: inherit-parent
              swarm workers: inherit-parent
              interrogate reviewers: inherit-parent
              thermos reviewers: inherit-parent
              no-comments reviewer: inherit-parent

              default effort: session
              session hook: off
            '';
            # Strip difftastic so agy's internal worktree patch replay (`git diff`
            # -> `git apply`) produces standard unified diffs on dirty repos.
            ".gemini/gitconfig" = lib.mkIf config.programs.git.enable {
              source = pkgs.runCommand "agy-gitconfig" { } ''
                sed '/external = .*difft/d' ${config.xdg.configFile."git/config".source} > "$out"
              '';
            };

            ".omp/agent/AGENTS.md".text =
              builtins.readFile ../agents/AGENTS.md + "\n" + builtins.readFile ../omp/AGENTS.md;
            # Task subagents get RULES.md, but not AGENTS.md.
            ".omp/agent/RULES.md".source = ../agents/RULES.md;
            ".omp/agent/skills".source = agentSkills;
            # File-based slash commands, for example /pre-pr.
            ".omp/agent/commands".source = ../omp/commands;
            ".omp/agent/extensions/emphasis".source = ../omp/extensions/emphasis;
            # kubectl context and namespace, for kubie sessions.
            ".omp/agent/extensions/k8s-status.ts".source = ../omp/extensions/k8s-status.ts;
            # ##name completes a git branch in the prompt.
            ".omp/agent/extensions/branch-ref.ts".source = ../omp/extensions/branch-ref.ts;
            # /preset switches model presets for one session.
            ".omp/agent/extensions/model-preset.ts".source = ../omp/extensions/model-preset.ts;
            # omp has no model-change event, so poll the live model to keep
            # the status line current after /model switches.
            ".omp/agent/extensions/provider-status.ts".text = ''
              export default function (pi) {
                let shown;
                const update = (ctx) => {
                  const provider = ctx.models.current()?.provider;
                  if (provider === shown) return;
                  shown = provider;
                  ctx.ui.setStatus("provider", provider);
                };
                pi.on("session_start", async (_event, ctx) => {
                  update(ctx);
                  ctx.setInterval(() => update(ctx), 1000);
                });
              }
            '';

            # Hosts without a desktop show catppuccin-mocha. Desktop hosts link the
            # theme that theme-set selects instead.
            ".omp/agent/themes/desktop.json".source = lib.mkDefault (
              (pkgs.formats.json { }).generate "desktop.json" (
                let
                  desktopThemes = import ./_desktop-themes.nix { inherit inputs lib; };
                in
                desktopThemes.ompTheme (desktopThemes.paletteOf "catppuccin-mocha")
              )
            );

            # Reports omp agent state to herdr. Same file that
            # `herdr integration install omp` writes, pinned to the package.
            ".omp/agent/extensions/herdr-omp-agent-state.ts" = lib.mkIf config.programs.herdr.enable {
              source = "${config.programs.herdr.package}/share/herdr/integrations/omp/herdr-agent-state.ts";
            };
          };
        };
    };
}
