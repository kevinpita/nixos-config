{
  flake.modules.nixos.gaming =
    { pkgs, username, ... }:
    {
      programs.steam.enable = true;

      home-manager.users.${username}.home.packages = [ pkgs.pcsx2 ];
    };
}
