{
  flake.modules.nixos.server =
    {
      config,
      ciMode,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.healthcheckPing;
    in
    {
      options.services.healthcheckPing = {
        enable = lib.mkEnableOption "Healthchecks.io heartbeat pings";
        secretName = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "healthcheck-ping-url";
          description = "SOPS secret key holding the Healthchecks.io ping URL.";
        };
        interval = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "5min";
          description = "Time between heartbeat pings.";
        };
      };

      config = lib.mkIf cfg.enable {
        sops.secrets.${cfg.secretName} = lib.mkIf (!ciMode) { };

        systemd.services.healthcheck-ping = {
          description = "Send Healthchecks.io heartbeat ping";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            DynamicUser = true;
            LoadCredential = [
              "ping-url:${
                if ciMode then "/run/secrets/${cfg.secretName}" else config.sops.secrets.${cfg.secretName}.path
              }"
            ];
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            UMask = "0077";
          };
          script = ''
            url=$(<"$CREDENTIALS_DIRECTORY/ping-url")
            ${lib.getExe pkgs.curl} -fsS -m 10 --retry 3 "$url" > /dev/null
          '';
        };

        systemd.timers.healthcheck-ping = {
          description = "Periodic Healthchecks.io heartbeat ping";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "2min";
            OnUnitActiveSec = cfg.interval;
            AccuracySec = "15s";
          };
        };
      };
    };
}
