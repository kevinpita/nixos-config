{
  # `sandbox-vm` starts a throwaway VM for one repository, for an agent that
  # runs without supervision. The VM reaches the internet, and no service of
  # the workstation, the local network, or the tailnet. The guest image is
  # the `sandbox` host. Workstations that import the Incus aspect get it.
  flake.modules.nixos.workstation =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      subnet = "10.199.77";
      gatewayPort = 8767;
      flake = config.programs.nh.flake;
      incus = config.virtualisation.incus.package;
      omp = config.programs.omp.package;
    in
    lib.mkIf config.virtualisation.incus.enable {
      # QEMU runs in the cgroup of incus.service. In its own slice, the VMs
      # keep the CPUs that sandbox-vm-cpus takes from system.slice.
      systemd.slices.incus.description = "Incus and its instances";
      systemd.services.incus.serviceConfig.Slice = "incus.slice";

      # It reads the reserved CPUs from Incus and takes no argument.
      systemd.services.sandbox-vm-cpus = {
        description = "Keep the host off the CPUs of the running sandbox VMs";
        path = [
          incus
          pkgs.jq
        ];
        environment.INCUS_CONF = "/run/sandbox-vm-cpus";
        serviceConfig = {
          Type = "oneshot";
          RuntimeDirectory = "sandbox-vm-cpus";
        };
        script = ''
          reserved=$(incus list '^sbx-' --format json |
            jq --raw-output '[.[] | select(.status == "Running") | .config["limits.cpu"]] | join(",")' |
            sed 's/-[0-9]*//g')
          [[ $reserved =~ ^[0-9,]*$ ]]
          allowed=()
          for path in /sys/devices/system/cpu/cpu[0-9]*; do
            [[ ,$reserved, == *,''${path##*cpu},* ]] || allowed+=("''${path##*cpu}")
          done
          # An empty value removes the limit.
          value=""
          if [[ -n $reserved ]]; then
            value=$(IFS=, && echo "''${allowed[*]}")
          fi
          for unit in init.scope system.slice user.slice; do
            systemctl set-property --runtime "$unit" AllowedCPUs="$value"
          done
        '';
      };

      # sandbox-vm starts the unit through polkit. sudo does not work in an
      # agent shell, which sets the no-new-privileges flag.
      security.polkit.extraConfig = ''
        polkit.addRule(function (action, subject) {
          if (
            action.id == "org.freedesktop.systemd1.manage-units" &&
            action.lookup("unit") == "sandbox-vm-cpus.service" &&
            action.lookup("verb") == "start" &&
            subject.user == "${username}"
          ) {
            return polkit.Result.YES;
          }
        });
      '';

      home-manager.users.${username} =
        { config, ... }:
        let
          state = "${config.xdg.stateHome}/sandbox-vm";
          # One token for all the VMs. The gateway file holds its digest.
          gatewayToken = pkgs.writeShellScript "sandbox-vm-gateway-token" ''
            umask 077
            mkdir -p ${state}
            cd ${state}
            [ -s gateway.token ] || ${lib.getExe pkgs.openssl} rand -hex 32 | tr -d '\n' > gateway.token
            printf '{"sandbox":{"tokenSha256":"%s"}}\n' "$(sha256sum < gateway.token | cut -d' ' -f1)" > gateway-clients.json
          '';
        in
        {
          home.packages = [
            (pkgs.writeShellApplication {
              name = "sandbox-vm";
              runtimeInputs = with pkgs; [
                coreutils
                gawk
                git
                gnugrep
                gnused
                incus
                jq
                openssh
              ];
              text = ''
                flake=${lib.escapeShellArg flake}
                state=${lib.escapeShellArg state}
                user=${lib.escapeShellArg username}
                subnet=${subnet}
                gateway_port=${toString gatewayPort}
              ''
              + builtins.readFile ./sandbox-vm.sh;
            })
          ];

          # The VMs use the logins of the auth broker through this gateway,
          # so no VM holds a credential. The gateway listens on loopback, and
          # each VM reaches it through the tunnel below.
          systemd.user.services.sandbox-vm-gateway = {
            Unit.Description = "omp auth gateway for the sandbox VMs";
            Service = {
              ExecStartPre = gatewayToken;
              ExecStart = "${omp}/bin/omp auth-gateway serve --bind=127.0.0.1:${toString gatewayPort} --clients=${state}/gateway-clients.json";
              Restart = "on-failure";
              RestartSec = "10s";
            };
          };

          # The workstation opens the connection, so the VM needs no route
          # to it. %i is the SSH alias that sandbox-vm writes.
          systemd.user.services."sandbox-vm-tunnel@" = {
            Unit.Description = "Reach the omp auth gateway from %i";
            Service = {
              ExecStart = "${lib.getExe pkgs.openssh} -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 -R 127.0.0.1:${toString gatewayPort}:127.0.0.1:${toString gatewayPort} %i";
              Restart = "always";
              RestartSec = "5s";
            };
          };
        };
    };
}
