{
  flake.modules.nixos.incus =
    { username, ... }:
    {
      virtualisation.incus.enable = true;

      # Incus drives its managed bridge (incusbr0) via nftables; pair the host
      # firewall with the nftables backend and allow only DNS and DHCP/DHCPv6
      # on the bridge instead of trusting it for all host ports.
      networking.nftables.enable = true;
      networking.firewall.interfaces.incusbr0 = {
        allowedTCPPorts = [ 53 ];
        allowedUDPPorts = [
          53
          67
          547
        ];
      };

      users.users.${username}.extraGroups = [ "incus-admin" ];
    };

  # Start incus on first use instead of during boot. Workstations run no
  # autostart instances. Servers keep starting it at boot for theirs.
  flake.modules.nixos.workstation = {
    virtualisation.incus.socketActivation = true;
  };
}
