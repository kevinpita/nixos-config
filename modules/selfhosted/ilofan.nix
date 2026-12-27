{ inputs, ... }:
{
  flake.modules.nixos.ilofan =
    {
      config,
      lib,
      pkgs,
      ciMode,
      username,
      ...
    }:
    let
      metricsPort = 9877;
    in
    {
      imports = [ inputs.ilofan.nixosModules.default ];

      assertions = [
        {
          assertion = config.services.tailscale.enable && config.networking.firewall.enable;
          message = "ilofan requires Tailscale and the host firewall.";
        }
      ];

      sops.secrets = lib.mkIf (!ciMode) {
        ilofan-password.restartUnits = [ "ilofan.service" ];
      };

      services.ilofan = {
        enable = true;
        package = inputs.ilofan.packages.${pkgs.stdenv.hostPlatform.system}.default;
        passwordFile =
          if ciMode then "/run/secrets/ilofan-password" else config.sops.secrets.ilofan-password.path;
        settings.metricsAddress = ":${toString metricsPort}";
      };

      users.users.${username}.extraGroups = [ "ilofan" ];

      systemd.services.ilofan = {
        after = [ "tailscaled.service" ];
        wants = [ "tailscaled.service" ];
        # Allow LAN access to the iLO interface alongside loopback and Tailscale.
        serviceConfig.RestrictNetworkInterfaces = [
          "lo"
          config.services.tailscale.interfaceName
          "eno1"
        ];
      };

      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        metricsPort
      ];
    };
}
