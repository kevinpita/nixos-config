{
  flake.modules.nixos.hyprland =
    {
      config,
      pkgs,
      username,
      ...
    }:
    let
      dockerManagerPlugin = pkgs.fetchFromGitHub {
        owner = "LuckShiba";
        repo = "DmsDockerManager";
        rev = "v1.4.0";
        hash = "sha256-6S78NAbcrHifUe+UMtHS9+dyR/eE/SCs0R6H0oeaERo=";
      };
    in
    {
      programs.nixos-hyprland.dmsPlugins.DockerManager = dockerManagerPlugin;

      home-manager.users.${username} = {
        home.packages = [
          config.virtualisation.podman.package
          pkgs.podman-compose
        ];
      };
    };
}
