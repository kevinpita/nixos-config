{
  flake.modules.nixos.printing-3d =
    {
      config,
      pkgs,
      username,
      ...
    }:
    let
      # Orca writes its user presets here; links keep them in this repository.
      orcaPresets = "${config.programs.nh.flake}/orca-slicer";
      mergeOrcaSlicerConfig = pkgs.writeShellApplication {
        name = "merge-orca-slicer-config";
        runtimeInputs = with pkgs; [
          coreutils
          diffutils
          jq
        ];
        text = ''
          conf=$1
          managed=$2

          mkdir -p -- "$(dirname -- "$conf")"
          tmp=$(mktemp -- "''${conf}.XXXXXX")
          trap 'rm -f -- "$tmp"' EXIT

          if [[ -s "$conf" ]] && jq -e 'type == "object"' "$conf" >/dev/null 2>&1; then
            jq --tab -s '.[0] * .[1]' "$conf" "$managed" > "$tmp"
          else
            jq --tab '.' "$managed" > "$tmp"
          fi

          if [[ ! -f "$conf" ]] || ! cmp -s -- "$conf" "$tmp"; then
            chmod 644 -- "$tmp"
            mv -fT -- "$tmp" "$conf"
          fi
        '';
      };
    in
    {
      home-manager.users.${username} =
        { config, lib, ... }:
        {
          home.packages = with pkgs; [
            orca-slicer
            prusa-slicer
            super-slicer-beta
          ];

          xdg.configFile = lib.genAttrs' [ "machine" "process" "filament" ] (
            kind:
            lib.nameValuePair "OrcaSlicer/user/default/${kind}" {
              source = config.lib.file.mkOutOfStoreSymlink "${orcaPresets}/${kind}";
            }
          );

          # Merge portable settings into OrcaSlicer.conf while keeping local
          # window geometry, paths, recent files, UUID, and app version intact.
          home.activation.mergeOrcaSlicerConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run ${lib.getExe mergeOrcaSlicerConfig} \
              ${lib.escapeShellArg "${config.xdg.configHome}/OrcaSlicer/OrcaSlicer.conf"} \
              ${lib.escapeShellArg "${../../orca-slicer/OrcaSlicer.conf}"}
          '';
        };
    };
}
