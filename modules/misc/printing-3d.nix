{
  flake.modules.nixos.printing-3d =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      # Orca writes its user presets here; links keep them in this repository.
      orcaPresets = "${config.programs.nh.flake}/orca-slicer";
    in
    {
      home-manager.users.${username} =
        { config, ... }:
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
        };
    };
}
