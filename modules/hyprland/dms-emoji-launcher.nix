{
  flake.modules.nixos.hyprland =
    {
      pkgs,
      username,
      ...
    }:
    let
      emojiLauncherSource = pkgs.fetchFromGitHub {
        owner = "devnullvoid";
        repo = "dms-emoji-launcher";
        rev = "cd7bbba76c0d9b8da65337de5125659846e1ce5c";
        hash = "sha256-pTXb+f5mHgRkfLHlXrp/QJXP8156VgzQ13kXv8a0rto=";
      };
      emojiLauncherPlugin = pkgs.applyPatches {
        name = "dms-emoji-launcher";
        src = emojiLauncherSource;
        patches = [ ../../hyprland/patches/emoji-history-state.patch ];
      };
    in
    {
      programs.nixos-hyprland.dmsPlugins.emojiLauncher = emojiLauncherPlugin;

      home-manager.users.${username} = {
        home.packages = [ pkgs.wl-clipboard ];
      };
    };
}
