{
  flake.modules.nixos.qemu =
    { pkgs, username, ... }:
    {
      virtualisation.libvirtd = {
        enable = true;
        qemu = {
          package = pkgs.qemu_kvm;
          runAsRoot = false;
          swtpm.enable = true;
          # virtiofs shared folders: libvirt needs the virtiofsd binary.
          vhostUserPackages = [ pkgs.virtiofsd ];
        };
        onBoot = "ignore";
        onShutdown = "shutdown";
      };

      # With the nftables firewall backend (enabled alongside incus), libvirt's
      # NAT bridge is untrusted by default. Open only guest DNS and DHCP on
      # virbr0 instead of trusting all host ports on the bridge.
      networking.firewall.interfaces.virbr0 = {
        allowedTCPPorts = [ 53 ];
        allowedUDPPorts = [
          53
          67
          547
        ];
      };

      users.users.${username}.extraGroups = [
        "libvirtd"
        "kvm"
      ];

      environment.systemPackages = with pkgs; [
        # Networking
        dnsmasq
        netcat-openbsd
        vde2

        # Virtual machines, firmware, and TPM
        OVMF
        qemu
        swtpm
      ];
    };

  flake.modules.nixos.workstation =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    # GUI additions belong to workstation hosts that also import the QEMU aspect.
    # Libvirtd is enabled exactly by that aspect, so it remains the feature gate.
    lib.mkIf config.virtualisation.libvirtd.enable {
      virtualisation.spiceUSBRedirection.enable = true;

      programs.dconf.enable = true;
      programs.virt-manager.enable = true;

      environment.systemPackages = with pkgs; [
        spice-gtk
        virtio-win
      ];

      home-manager.users.${username} = {
        home.packages = with pkgs; [
          virt-viewer
        ];

        dconf.settings = {
          "org/virt-manager/virt-manager/connections" = {
            autoconnect = [ "qemu:///system" ];
            uris = [ "qemu:///system" ];
          };
        };
      };
    };
}
