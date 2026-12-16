{
  flake.modules.nixos.hyprland =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      src = ../../hyprland/plugins/agentUsage;
      python = lib.getExe pkgs.python3;
      ompUsage = pkgs.writeShellScript "agent-usage-omp" ''
        exec ${python} -I ${src}/omp_usage.py ${lib.getExe' config.programs.omp.package "omp"}
      '';
      agyUsage = pkgs.writeShellScript "agent-usage-agy" ''
        exec ${python} -I ${src}/agy_usage.py ${lib.getExe pkgs.antigravity-cli}
      '';
      tokenHistory = pkgs.writeShellScript "agent-usage-history" ''
        exec ${lib.getExe pkgs.curl} -q --noproxy '*' --fail --silent --max-time 5 ${lib.escapeShellArg config.aiHistory.url}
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
