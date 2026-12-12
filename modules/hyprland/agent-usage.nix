{
  flake.modules.nixos.hyprland =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # Do not use the agy wrapper from modules/omp.nix for quota reads.
      # 1.5.29 provides the dedicated usage command and fixes missing quota readings.
      agy = pkgs.antigravity-cli.overrideAttrs {
        version = "1.5.29";
        src = pkgs.fetchurl {
          url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.29-6487878381993984/linux-x64/cli_linux_x64.tar.gz";
          hash = "sha512-aNZKQl6/hFF4q0q0iayUXtVS1Pg/HqD5j3jhJExX+Jq9iGsq8L7h4bmgnk2a21K8GwDV+4UV/NFDj7T8ScHi9w==";
        };
      };
      src = ../../hyprland/plugins/agentUsage;
      python = lib.getExe pkgs.python3;
      ompUsage = pkgs.writeShellScript "agent-usage-omp" ''
        exec ${python} -I ${src}/omp_usage.py ${lib.getExe' config.programs.omp.package "omp"}
      '';
      agyUsage = pkgs.writeShellScript "agent-usage-agy" ''
        exec ${python} -I ${src}/agy_usage.py ${lib.getExe agy}
      '';
      tokenHistory = pkgs.writeShellScript "agent-usage-history" ''
        exec ${python} -I ${src}/token_history.py \
          ${lib.getExe' config.programs.omp.package "omp"} ${lib.getExe pkgs.ccusage}
      '';
    in
    {
      programs.nixos-hyprland.dmsPlugins.agentUsage = pkgs.runCommand "agent-usage-plugin" { } ''
        mkdir -p "$out"
        cp ${src}/{plugin.json,LICENSE,ProviderIcon.qml,QuotaTile.qml,TokenGraph.qml,Usage.js} "$out/"
        substitute ${src}/AgentUsageWidget.qml "$out/AgentUsageWidget.qml" \
          --replace-fail '@ompUsage@' '${ompUsage}' \
          --replace-fail '@agyUsage@' '${agyUsage}' \
          --replace-fail '@tokenHistory@' '${tokenHistory}'
      '';
    };
}
