{
  flake.modules.nixos.hyprland =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    let
      whisperLargeV3TurboQ5 = pkgs.fetchurl {
        url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin";
        hash = "sha256-OUIhcJzVrR9AxG5gMcphvOiJMebgiMGIKUxtWlX/p+I=";
      };

      dictateToggle = pkgs.writeShellApplication {
        name = "dictate-toggle";
        runtimeInputs = with pkgs; [
          coreutils
          ffmpeg
          gawk
          gnugrep
          gnused
          libnotify
          procps
          util-linux
          whisper-cpp
          wl-clipboard
          xclip
          xsel
        ];
        text = ''
          export DICTATE_MODEL="''${DICTATE_MODEL:-${whisperLargeV3TurboQ5}}"
        ''
        + builtins.readFile ../../hyprland/dictate-toggle.sh;
      };
    in
    {
      home-manager.users.${username} = {
        home.packages = [ dictateToggle ];
        xdg.configFile."hypr/hyprland.lua".text = lib.mkAfter ''
          hl.bind("SUPER + G", hl.dsp.exec_cmd("${dictateToggle}/bin/dictate-toggle"))
        '';
      };
    };
}
