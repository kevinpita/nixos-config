{ config, inputs, ... }:
{
  flake.modules.nixos."hosts/t14g6" = { lib, pkgs, ... }: {
    imports = [
      ../../hosts/t14g6/disko-config.nix
      ../../hosts/t14g6/laptop.nix

      inputs.nixos-hardware.nixosModules.lenovo-thinkpad-t14-amd-gen6
      config.flake.modules.nixos.thinkpad-laptop

      config.flake.modules.nixos.desktop
      config.flake.modules.nixos.dni
      config.flake.modules.nixos.herdr-ssh-client
      config.flake.modules.nixos.incus
      config.flake.modules.nixos.reverse-engineering
    ];

    hardware.facter.reportPath = ../../hosts/t14g6/facter.json;

    boot.kernelPackages = pkgs.linuxPackages_latest;

    # Allow typing the LUKS passphrase on a keyboard attached to the Thunderbolt
    # dock. Thunderbolt security is set to "user", and the initrd has no boltd, so
    # authorize Thunderbolt devices there to bring up the dock's USB controller.
    # (The needed usbhid/hid/xhci/thunderbolt modules are already in the initrd.)
    boot.initrd.services.udev.rules = ''
      ACTION=="add", SUBSYSTEM=="thunderbolt", ATTR{authorized}=="0", ATTR{authorized}="1"
    '';

    # Prefer an enrolled FIDO2/YubiKey for unlocking LUKS, then fall back to the
    # normal passphrase if no token is present after 5 seconds.
    boot.initrd.luks.devices.crypted.crypttabExtraOpts = [
      "fido2-device=auto"
      "token-timeout=5s"
    ];

    # Use the Bluetooth headset mic in calls: switch to the headset profile while
    # an app records, then return to A2DP.
    services.pipewire.wireplumber.extraConfig."51-bluetooth-a2dp"."wireplumber.settings"."bluetooth.autoswitch-to-headset-profile" =
      lib.mkForce true;
  };
}
