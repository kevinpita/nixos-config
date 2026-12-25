{
  flake.modules.nixos.thinkpad-laptop =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    let
      chargeStartThreshold = 90;
      chargeStopThreshold = 95;
      src = ../../hyprland/plugins/chargeLimit;
    in
    {
      programs.nixos-hyprland.dmsPlugins.chargeLimit = pkgs.runCommand "charge-limit-plugin" { } ''
        mkdir -p $out
        cp ${src}/plugin.json $out/
        cp ${
          pkgs.replaceVars "${src}/ChargeLimitWidget.qml" {
            cat = lib.getExe' pkgs.coreutils "cat";
            limit = toString chargeStopThreshold;
            setLimit = pkgs.writeShellScript "charge-limit-set" ''
              exec /run/wrappers/bin/sudo -n ${lib.getExe pkgs.tlp} "$1" BAT0 2>&1
            '';
          }
        } $out/ChargeLimitWidget.qml
      '';

      security.sudo.extraRules = [
        {
          users = [ username ];
          runAs = "root";
          commands = [
            {
              command = "${lib.getExe pkgs.tlp} fullcharge BAT0";
              options = [ "NOPASSWD" ];
            }
            {
              command = "${lib.getExe pkgs.tlp} setcharge BAT0";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];

      services = {
        power-profiles-daemon.enable = false;

        tlp = {
          enable = true;
          pd.enable = true;
          settings = {
            START_CHARGE_THRESH_BAT0 = chargeStartThreshold;
            STOP_CHARGE_THRESH_BAT0 = chargeStopThreshold;
          };
        };
      };
    };
}
