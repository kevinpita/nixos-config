let
  port = 6768;
  skillNames = [
    "orca-cli"
    "orca-computer-use"
    "orchestration"
  ];
  skillAgents = [
    "claude"
    "antigravity"
    "omp"
  ];
  common =
    orcaCli:
    {
      config,
      pkgs,
      username,
      ...
    }:
    {
      home-manager.users.${username} =
        { config, lib, ... }:
        {
          # Orca checks ~/.agents/skills/<name> with lstat and readdir, so a
          # home.file symlink into the Nix store fails its check ("Review skill").
          # Delegate to Orca's own installer so the shared copies, digests, and
          # per-agent links match what Orca expects.
          home.activation.installOrcaSkills = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run env -u ORCA_CLI_COMMAND HOME=${lib.escapeShellArg config.home.homeDirectory} \
              ${orcaCli pkgs} skills install \
              ${lib.concatMapStringsSep " " (name: "--skill ${lib.escapeShellArg name}") skillNames} \
              --agent ${lib.escapeShellArg (lib.concatStringsSep "," skillAgents)} \
              --force
          '';
        };
      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        port
      ];
    };
in
{
  flake.modules.nixos.workstation =
    {
      config,
      hostname,
      hostsWithRole,
      lib,
      pkgs,
      tailnetDomain,
      username,
      ...
    }:
    let
      servers = map (name: "${name}.${tailnetDomain}") (
        lib.filter (name: name != hostname) (hostsWithRole "server")
      );
      linkServers = pkgs.writeShellApplication {
        name = "orca-link-servers";
        runtimeInputs = with pkgs; [
          jq
          netcat-openbsd
          nodejs_24
          openssh
        ];
        text = builtins.readFile ./orca-link-servers.sh;
      };
      repo = config.programs.nh.flake;
      # Syncs the live configuration with orca/settings.json, see orca-settings.sh.
      settings = pkgs.writeShellApplication {
        name = "orca-settings";
        runtimeInputs = with pkgs; [
          diffutils
          git
          jq
          sqlite
        ];
        text = ''
          repo=${lib.escapeShellArg repo}
          ${builtins.readFile ./orca-settings.sh}
        '';
      };
    in
    {
      imports = [ (common (pkgs: pkgs.orca-desktop.cliLauncher)) ];

      environment.systemPackages = [
        pkgs.orca-desktop
        settings
      ];
      home-manager.users.${username} =
        { config, lib, ... }:
        {
          # A direct link to the repo file. Orca applies edits of the file at once
          # and writes its own changes back through orca-settings, so both show up
          # in the working tree as a git diff, without a switch.
          home.activation.linkOrcaSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run mkdir -p $VERBOSE_ARG "${config.xdg.configHome}/orca"
            run ln -sfn $VERBOSE_ARG \
              "${repo}/orca/settings.json" \
              "${config.xdg.configHome}/orca/nix-settings.json"
          '';

          # Register the CLI the way Orca's "Install CLI & Skills" does, so the
          # feature tip and Settings see it as installed. Orca compares the
          # readlink target with its launcher, so home.file links through the
          # Nix store do not count. The skills come from the common module.
          home.activation.registerOrcaCli = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run mkdir -p $VERBOSE_ARG "${config.home.homeDirectory}/.local/bin"
            run ln -sfn $VERBOSE_ARG ${pkgs.orca-desktop.cliLauncher} \
              "${config.home.homeDirectory}/.local/bin/orca-ide"
          '';

          systemd.user.services.orca-link-servers = lib.mkIf (servers != [ ]) {
            Unit = {
              Description = "Pair Orca with NixOS servers over Tailscale SSH";
              StartLimitIntervalSec = 0;
            };
            Service = {
              Type = "oneshot";
              ExecStart = "${lib.getExe linkServers} ${pkgs.orca-desktop.cliEntry} ${username} ${toString port} ${lib.concatStringsSep " " servers}";
              Restart = "on-failure";
              RestartSec = "5min";
              TimeoutStartSec = "2min";
              UMask = "0077";
            };
            Install.WantedBy = [ "default.target" ];
          };
        };
    };

  flake.modules.nixos.server =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      serve = pkgs.writeShellApplication {
        name = "orca-serve-tailnet";
        runtimeInputs = [ config.services.tailscale.package ];
        text = ''
          address=$(tailscale ip -4)
          exec ${lib.getExe pkgs.orca-server} serve --supervise --no-pairing --refuse-public \
            --bind "$address" --port ${toString port}
        '';
      };
    in
    {
      imports = [ (common (pkgs: lib.getExe pkgs.orca-server)) ];

      environment.systemPackages = [ pkgs.orca-server ];
      systemd.user.services.orca-server = {
        description = "Headless Orca runtime on Tailscale";
        wantedBy = [ "default.target" ];
        unitConfig = {
          ConditionUser = username;
          StartLimitIntervalSec = 0;
        };
        serviceConfig = {
          ExecStart = lib.getExe serve;
          Restart = "on-failure";
          RestartSec = "15s";
          UMask = "0077";
        };
      };
    };
}
