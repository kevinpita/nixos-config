{
  flake.modules.nixos.hyprland =
    { config, username, ... }:
    {
      services.displayManager.dux-greeter = {
        enable = true;
        compositor.name = "hyprland";
        configHome = config.users.users.${username}.home;
      };
    };
}
