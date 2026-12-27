{ config, inputs, ... }:
let
  fiumIloHost = config.flake.nixosConfigurations.fium.config.services.ilofan.settings.host;
  fiumGateway = config.flake.nixosConfigurations.fium.config.networking.defaultGateway.address;
in
{
  imports = [ inputs.nix-topology.flakeModule ];

  perSystem = _: {
    topology.modules = [
      (
        { config, ... }:
        let
          inherit (config.lib.topology)
            mkConnection
            mkDevice
            mkInternet
            mkRouter
            ;
        in
        {
          networks = {
            lan = {
              name = "Home LAN";
              cidrv4 = "192.168.1.0/24";
            };
            tailscale = {
              name = "Tailscale";
              cidrv4 = "100.64.0.0/10";
            };
          };

          nodes.internet = mkInternet {
            connections = mkConnection "router" "wan";
          };

          nodes.router = mkRouter "Router" {
            interfaceGroups = [
              [
                "lan1"
                "lan2"
                "lan3"
                "lan4"
                "lan5"
                "wifi"
              ]
              [ "wan" ]
            ];
            connections = {
              lan1 = mkConnection "fium" "eno1";
              lan2 = mkConnection "fium-ilo" "ilo";
              lan3 = mkConnection "minidesk" "enp2s0";
              lan4 = mkConnection "microg8" "lan";
              lan5 = mkConnection "amdep" "lan";
              wifi = mkConnection "t14g6" "wlp194s0";
            };
            interfaces.lan1 = {
              addresses = [ fiumGateway ];
              network = "lan";
            };
            interfaces.wifi = {
              type = "wifi";
              network = "lan";
            };
          };

          nodes.fium-ilo = mkDevice "fium iLO 4" {
            info = "ProLiant ML310e Gen8 v2 BMC";
            deviceIcon = "devices.nixos";
            interfaceGroups = [ [ "ilo" ] ];
            interfaces.ilo = {
              addresses = [ fiumIloHost ];
              network = "lan";
            };
          };
        }
      )
    ];
  };

  flake.modules.nixos = {
    base =
      { config, lib, ... }:
      {
        imports = [ inputs.nix-topology.nixosModules.default ];

        topology.self = {
          interfaces.tailscale0 = lib.mkIf config.services.tailscale.enable {
            network = "tailscale";
            type = "wireguard";
            virtual = true;
            renderer.hidePhysicalConnections = true;
          };

          services = {
            k3s = lib.mkIf config.services.k3s.enable {
              name = "K3s";
              icon = "devices.cloud-server";
              info = "Kubernetes server";
            };
            incus = lib.mkIf config.virtualisation.incus.enable {
              name = "Incus";
              icon = "devices.cloud";
              info = "Containers & VMs";
            };
          };
        };
      };

    server =
      { config, lib, ... }:
      {
        topology.self.services.comin = lib.mkIf config.services.comin.enable {
          name = "Comin";
          icon = "devices.nixos";
          info = "GitOps pull deployment";
        };
      };

    nix-cache-server =
      { config, lib, ... }:
      {
        topology.self.services.harmonia = lib.mkIf config.services.harmonia.cache.enable {
          icon = "devices.nixos";
          info = "Nix binary cache (:5000)";
        };
      };

    buildbot-ci =
      { config, lib, ... }:
      {
        topology.self.services.buildbot = lib.mkIf config.services.buildbotCi.enable {
          name = "Buildbot Nix";
          icon = "devices.nixos";
          info = "CI/CD (Tailscale UI + webhook tunnel)";
        };
      };

    ilofan =
      { config, lib, ... }:
      {
        topology.self.services.ilofan = lib.mkIf config.services.ilofan.enable {
          name = "ilofan";
          icon = "devices.nixos";
          info = "iLO 4 fan control";
        };
      };

    desktop =
      { lib, ... }:
      {
        # Beat nix-topology's mkDefault (1000) while letting laptop overrides (100) win.
        topology.self.deviceIcon = lib.mkOverride 900 "devices.desktop";
      };

    thinkpad-laptop = {
      topology.self.deviceIcon = "devices.laptop";
    };

    "hosts/fium" =
      { config, ... }:
      {
        topology.self = {
          hardware.info = "ProLiant ML310e Gen8 v2 · ZFS";
          interfaces = {
            eno1.network = "lan";
            tailscale0.addresses = [ config.selfhosted.web.tailscaleIPv4 ];
          };
        };
      };

    "hosts/minidesk" = {
      topology.self = {
        hardware.info = "Ryzen 7 5700G · Nix cache & dev";
        interfaces.enp2s0 = {
          network = "lan";
          type = "ethernet";
        };
      };
    };

    "hosts/microg8" = {
      topology.self = {
        hardware.info = "Btrfs server (powered off)";
        interfaces.lan = {
          network = "lan";
          type = "ethernet";
        };
      };
    };

    "hosts/amdep" = {
      topology.self = {
        hardware.info = "Hyprland desktop · dual-boot";
        interfaces.lan = {
          network = "lan";
          type = "ethernet";
        };
      };
    };

    "hosts/t14g6" = {
      topology.self = {
        hardware.info = "ThinkPad T14 Gen 6 AMD";
        interfaces.wlp194s0 = {
          network = "lan";
          type = "wifi";
        };
      };
    };
  };
}
