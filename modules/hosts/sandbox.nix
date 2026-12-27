{ config, ... }:
let
  aspects = config.flake.modules.nixos;
  sandbox = config.flake.nixosConfigurations.sandbox.config;
in
{
  # Guest image of the VMs that `sandbox-vm` starts on a workstation. omp
  # reaches its models through the auth gateway of the workstation.
  flake.modules.nixos."hosts/sandbox" =
    {
      config,
      lib,
      modulesPath,
      pkgs,
      ...
    }:
    {
      imports = [
        "${modulesPath}/virtualisation/incus-virtual-machine.nix"
        aspects.ephemeral
      ];

      # repart copies the store paths without their database entries, which
      # nix and Home Manager need.
      image.repart.partitions.root.contents."/nix-path-registration".source = "${
        pkgs.closureInfo { rootPaths = [ config.system.build.toplevel ]; }
      }/registration";
      boot.postBootCommands = ''
        if [ -f /nix-path-registration ]; then
          ${lib.getExe' config.nix.package.out "nix-store"} --load-db < /nix-path-registration
          rm /nix-path-registration
        fi
      '';
      # The image has no channel to register.
      system.installer.channel.enable = false;

      networking = {
        hostName = "sandbox";
        # The sandbox bridge serves neither DHCP nor DNS.
        useDHCP = false;
        nameservers = [
          "1.1.1.1"
          "1.0.0.1"
        ];
      };

      # `sandbox-vm` stores the address in the instance config. The Incus
      # agent serves that config on /dev/incus/sock.
      systemd.services.sandbox-network = {
        description = "Set the address that sandbox-vm assigned to this VM";
        wantedBy = [ "multi-user.target" ];
        after = [ "incus-agent.service" ];
        # The socket appears a moment after the agent starts.
        unitConfig.StartLimitIntervalSec = 0;
        path = with pkgs; [
          coreutils
          curl
          iproute2
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = "1s";
        };
        script = ''
          setting() {
            curl --silent --fail --unix-socket /dev/incus/sock "http://incus/1.0/config/user.sandbox.$1"
          }
          address=$(setting address)
          gateway=$(setting gateway)
          set -- /sys/class/net/*/device
          [ -e "$1" ] || { echo "No network interface found" >&2; exit 1; }
          device=$(basename "$(dirname "$1")")
          ip link set "$device" up
          ip address replace "$address" dev "$device"
          ip route replace default via "$gateway"
        '';
      };

      services.openssh.settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
      };

      system.stateVersion = "26.05";
    };

  perSystem =
    { pkgs, ... }:
    {
      packages.sandbox-vm-image = pkgs.runCommand "sandbox-vm-image" { } ''
        mkdir "$out"
        ln -s ${sandbox.system.build.metadata}/tarball/*.tar.xz "$out/metadata.tar.xz"
        ln -s ${sandbox.system.build.repartImage}/*.qcow2 "$out/disk.qcow2"
      '';
    };
}
