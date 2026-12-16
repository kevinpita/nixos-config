{
  flake.modules.nixos.ui =
    {
      pkgs,
      username,
      ...
    }:
    {
      security.rtkit.enable = true;

      hardware.keyboard.qmk = {
        enable = true;
        keychronSupport = true;
      };

      services = {
        libinput.enable = true;
        pipewire = {
          enable = true;
          alsa.enable = true;
          alsa.support32Bit = true;
          pulse.enable = true;
          # Keep Bluetooth headsets on A2DP when an app opens the mic.
          wireplumber.extraConfig."51-bluetooth-a2dp"."wireplumber.settings" = {
            "bluetooth.autoswitch-to-headset-profile" = false;
          };
        };
        udisks2.enable = true;
        xserver.xkb = {
          layout = "es";
          variant = "deadtilde";
        };
      };

      programs.gnome-disks.enable = true;

      # GTK 4.20+ on Wayland leaves dead keys and Compose to an input method.
      # No input method runs here, so the GTK built-in handling is required
      # for the deadtilde layout in GTK 4 apps such as Ghostty.
      environment.sessionVariables.GTK_IM_MODULE = "simple";

      home-manager.users.${username} = {
        fonts.fontconfig = {
          enable = true;
          # Metric-compatible with Arial and Times New Roman, the Chromium
          # defaults for sans-serif and serif. Apps that use the fontconfig
          # defaults, such as Ladybird, then lay out pages as Brave does.
          defaultFonts = {
            sansSerif = [ "Liberation Sans" ];
            serif = [ "Liberation Serif" ];
            monospace = [ "OpenMono Nerd" ];
          };
        };
        home.packages = with pkgs; [
          pipewire.jack

          # Clipboard
          wl-clipboard

          # Fonts
          adwaita-fonts # the GTK interface font
          corefonts # Arial, Times New Roman: Ladybird does not use the Liberation aliases
          openmono-nerd
          noto-fonts-color-emoji
        ];
      };
    };

  flake.modules.nixos.workstation =
    { username, ... }:
    {
      home-manager.users.${username} =
        { config, lib, ... }:
        let
          dirs = config.xdg.userDirs;
        in
        {
          # Keep the English defaults even with the es_ES locale.
          xdg.userDirs = {
            enable = true;
            createDirectories = true;
          };
          xdg.configFile."user-dirs.dirs".force = true;

          home.activation.linkUserDirs = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            linkDir() {
              local link="$1" target="$2"
              if [[ -L "$link" ]]; then
                if [[ $(readlink "$link") == "$target" ]]; then
                  return 0
                fi
              elif [[ -e "$link" ]]; then
                # Only replace empty directories left by xdg-user-dirs-update.
                if ! run rmdir "$link"; then
                  warnEcho "Keeping $link instead of linking it to $target"
                  return 0
                fi
              fi
              run ln -sfT "$target" "$link"
            }

            userDir() {
              local english="$HOME/''${2##*/}"
              if [[ "$english" != "$2" ]]; then
                linkDir "$english" "$2"
              elif [[ ! -d "$english" ]]; then
                run mkdir -p "$english"
              fi
              linkDir "$HOME/$1" "$english"
            }

            userDir Documentos "${dirs.documents}"
            userDir Música "${dirs.music}"
            userDir Imágenes "${dirs.pictures}"
            userDir Vídeos "${dirs.videos}"
            userDir Descargas "${dirs.download}"
          '';
        };
    };
}
