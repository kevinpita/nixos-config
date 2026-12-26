{ config, ... }:
let
  inherit (config.flake.modules.nixos) server kubernetes-client;
in
{
  flake.modules.nixos.kubernetes-server =
    { config, tailnetDomain, ... }:
    {
      imports = [
        server
        kubernetes-client
      ];

      services.k3s = {
        enable = true;
        role = "server";
        disable = [
          "servicelb"
          "traefik"
        ];
        extraFlags = [
          "--tls-san=${config.networking.hostName}"
          "--tls-san=${config.networking.hostName}.${tailnetDomain}"
          "--write-kubeconfig-mode=0600"
        ];
        extraKubeletConfig = {
          failSwapOn = false;
          memorySwap.swapBehavior = "NoSwap";
        };
      };

      networking.nftables = {
        enable = true;
        # Trusted interfaces in nixos-fw accept before input-allow, so block
        # direct pod traffic to host loopback at a higher-priority hook.
        tables.k3s-loopback-guard = {
          family = "inet";
          content = ''
            chain input {
              type filter hook input priority filter - 5; policy accept;
              iifname { "cni0", "flannel.1" } ip daddr 127.0.0.0/8 ct status & dnat == 0 drop
              iifname { "cni0", "flannel.1" } ip6 daddr ::1 ct status & dnat == 0 drop
            }
          '';
        };
      };

      networking.firewall = {
        interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [ 6443 ];
        trustedInterfaces = [
          "cni0"
          "flannel.1"
        ];
      };
    };
}
