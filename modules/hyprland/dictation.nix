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

      dictateStream =
        pkgs.runCommandCC "dictate-stream"
          {
            buildInputs = [
              pkgs.libpulseaudio
              (pkgs.whisper-cpp.override { vulkanSupport = true; })
            ];
          }
          ''
            mkdir -p "$out/bin"
            $CXX -std=c++17 -O2 -Wall -Wextra -pthread ${../../hyprland/dictate-stream.cpp} \
              -o "$out/bin/dictate-stream" -lwhisper -lggml -lpulse-simple -lpulse
          '';

      dictateToggle = pkgs.writeShellApplication {
        name = "dictate-toggle";
        runtimeInputs = with pkgs; [
          coreutils
          dictateStream
          gawk
          libnotify
          util-linux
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
