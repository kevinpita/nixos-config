{ inputs, ... }:
{
  flake.modules.nixos.hyprland =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      inherit (import ../_desktop-themes.nix { inherit inputs lib; })
        names
        sourceOf
        paletteOf
        ansiColors
        ompTheme
        neovimTheme
        ;

      artworks = builtins.fromTOML (builtins.readFile ../../themes/artworks.toml);

      # The wallpapers of a theme, in the order of its theme.toml. Each one is a
      # download, or a public domain artwork recolored to the scheme with lutgen.
      wallpapersOf =
        name:
        let
          source = sourceOf name;
          colors = map (key: source.palette.${key}) [
            "base00"
            "base01"
            "base02"
            "base03"
            "base04"
            "base05"
            "base06"
            "base07"
            "base08"
            "base09"
            "base0A"
            "base0B"
            "base0C"
            "base0D"
            "base0E"
            "base0F"
          ];
          download =
            index: wallpaper:
            pkgs.fetchurl {
              name = "theme-${name}-${toString index}.${extensionOf wallpaper.url}";
              inherit (wallpaper) url hash;
            };
          recolor =
            index: wallpaper:
            let
              artwork = artworks.${wallpaper.recolor};
              original = pkgs.fetchurl {
                name = "${wallpaper.recolor}.jpg";
                inherit (artwork) url hash;
              };
            in
            pkgs.runCommand "theme-${name}-${toString index}.jpg"
              {
                nativeBuildInputs = [
                  pkgs.imagemagick
                  pkgs.lutgen
                ];
              }
              ''
                export HOME=$TMPDIR
                magick ${original} -resize 3840x2160^ -gravity center -extent 3840x2160 source.png
                lutgen apply --preserve -o recolored.png source.png -- ${lib.escapeShellArgs colors}
                magick recolored.png -quality 92 $out
              '';
        in
        lib.imap1 (
          index: wallpaper: (if wallpaper ? recolor then recolor else download) index wallpaper
        ) source.wallpapers;

      extensionOf = path: lib.last (lib.splitString "." "${path}");

      themesDirectory = "${
        config.home-manager.users.${username}.home.profileDirectory
      }/share/desktop-themes";

      dmsTheme = name: theme: {
        id = "desktop-theme-${name}";
        inherit name;
        ${theme.mode} = {
          primary = theme.accent;
          primaryText = theme.background;
          primaryContainer = theme.selection;
          secondary = theme.magenta;
          tertiary = theme.cyan;
          surface = theme.background;
          surfaceText = theme.foreground;
          surfaceVariant = theme.lighter_background;
          surfaceVariantText = theme.light_foreground;
          surfaceTint = theme.accent;
          background = theme.dark_background;
          backgroundText = if theme.mode == "light" then theme.foreground else theme.bright_foreground;
          outline = theme.muted;
          outlineVariant = theme.selection;
          surfaceContainerLowest = theme.darker_background;
          surfaceContainerLow = theme.dark_background;
          surfaceContainer = theme.lighter_background;
          surfaceContainerHigh = theme.selection;
          surfaceContainerHighest = theme.muted;
          error = theme.red;
          warning = theme.yellow;
          info = theme.cyan;
        };
      };

      ghosttyTheme = theme: ''
        background = ${theme.background}
        foreground = ${theme.foreground}
        cursor-color = ${theme.bright_foreground}
        selection-background = ${theme.selection}
        selection-foreground = ${theme.bright_foreground}

        ${lib.concatImapStrings (index: color: ''
          palette = ${toString (index - 1)}=${color}
        '') (ansiColors theme)}'';

      hyprlandColor = color: ''"rgb(${lib.removePrefix "#" color})"'';

      hyprlandTheme = theme: ''
        local active_border = { colors = { ${hyprlandColor theme.accent}, ${hyprlandColor theme.magenta} }, angle = 45 }
        local inactive_border = ${hyprlandColor theme.selection}

        hl.config({
            general = {
                col = {
                    active_border = active_border,
                    inactive_border = inactive_border,
                },
            },
            group = {
                col = {
                    border_active = active_border,
                    border_inactive = inactive_border,
                },
            },
        })
      '';

      mkTheme =
        name:
        let
          theme = paletteOf name;
          files = {
            "dms-theme.json" = builtins.toJSON (dmsTheme name theme);
            "ghostty.conf" = ghosttyTheme theme;
            "hyprland.lua" = hyprlandTheme theme;
            "icons.theme" = theme.icons;
            "mode" = theme.mode;
            "neovim.lua" = neovimTheme name theme;
            "omp.json" = builtins.toJSON (ompTheme theme);
          };
        in
        pkgs.runCommand "theme-${name}" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
          mkdir -p $out/backgrounds $out/previews
          ${lib.concatStrings (
            lib.imap1 (index: wallpaper: ''
              ln -s ${wallpaper} $out/backgrounds/${toString index}.${extensionOf wallpaper}
              magick '${wallpaper}[0]' -resize 960x540^ -gravity center -extent 960x540 -quality 85 \
                $out/previews/${toString index}.jpg
            '') (wallpapersOf name)
          )}
          ${lib.concatStrings (
            lib.mapAttrsToList (file: text: ''
              cp ${pkgs.writeText "theme-${name}-${file}" text} $out/${file}
            '') files
          )}
        '';

      themes = pkgs.linkFarm "desktop-themes" (
        map (name: {
          name = "share/desktop-themes/${name}";
          path = mkTheme name;
        }) names
      );

      themeSet = pkgs.writeShellApplication {
        name = "theme-set";
        runtimeInputs = [
          config.programs.dux-shell.package
          config.programs.hyprland.package
          pkgs.coreutils
          pkgs.findutils
          pkgs.dconf
          pkgs.jq
          pkgs.procps
          pkgs.util-linux
        ];
        text = ''
          themes_dir=${lib.escapeShellArg themesDirectory}
          state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/theme"
          settings="$(readlink -f "''${XDG_CONFIG_HOME:-$HOME/.config}/dms/settings.json")"

          if (( $# < 1 || $# > 2 )) || [[ ! -d "$themes_dir/$1" ]]; then
            echo "Usage: theme-set <theme> [wallpaper]" >&2
            echo "Themes: $(ls "$themes_dir")" >&2
            exit 1
          fi
          theme="$themes_dir/$1"
          wallpaper="''${2:-}"
          if [[ -n "$wallpaper" && ( "$wallpaper" != "$theme/backgrounds/"* || ! -e "$wallpaper" ) ]]; then
            echo "theme-set: $wallpaper is not a wallpaper of $1" >&2
            exit 1
          fi

          mkdir -p "$state_dir"
          # The picker can start several switches at once; run them one after the other.
          exec 9>"$state_dir/lock"
          flock 9
          ln -sfn "$theme" "$state_dir/current.new"
          mv -Tf "$state_dir/current.new" "$state_dir/current"

          # DMS reloads settings.json on external writes and applies customThemeFile.
          tmp="$(mktemp "$settings.XXXXXX")"
          jq --arg file "$theme/dms-theme.json" \
            '.currentThemeName = "custom" | .currentThemeCategory = "custom" | .customThemeFile = $file' \
            "$settings" >"$tmp"
          chmod --reference="$settings" "$tmp"
          mv "$tmp" "$settings"
          for _ in $(seq 50); do
            [[ "$(dms ipc call settings get customThemeFile | jq -r .)" == "$theme/dms-theme.json" ]] && break
            sleep 0.1
          done

          dms ipc call theme "$(<"$theme/mode")" >/dev/null
          icons="$(<"$theme/icons.theme")"
          dms ipc call settings set iconThemeDark "$icons" >/dev/null
          dms ipc call settings set iconThemeLight "$icons" >/dev/null
          # The IPC setter skips the DMS hook that exports the icon theme. GTK and
          # Qt (gtk3 platform theme) read it from dconf through the settings portal.
          dconf write /org/gnome/desktop/interface/icon-theme "'$icons'"
          # Without a chosen wallpaper, cycle only when the wallpaper already belongs to
          # this theme. The link alone can point here before the first switch, for
          # example after activation.
          if [[ -n "$wallpaper" ]]; then
            dms ipc call wallpaper set "$wallpaper" >/dev/null
          elif [[ "$(dms ipc call wallpaper get)" == "$theme/backgrounds/"* ]]; then
            dms ipc call wallpaper next >/dev/null
          else
            mapfile -t wallpapers < <(find -L "$theme/backgrounds" -maxdepth 1 -type f | sort -V)
            dms ipc call wallpaper set "''${wallpapers[0]}" >/dev/null
          fi

          pkill -USR2 -x '(ghostty|\.ghostty-wrappe)' || true
          hyprctl reload >/dev/null
          # omp watches its themes folder, not the link target.
          omp_theme="$HOME/.omp/agent/themes/desktop.json"
          if [[ -L "$omp_theme" ]]; then
            touch -h "$omp_theme"
          fi
        '';
      };

      themePicker = pkgs.runCommand "theme-picker-plugin" { } ''
        mkdir -p $out
        cp ${../../hyprland/plugins/themePicker/plugin.json} $out/plugin.json
        cp ${
          pkgs.replaceVars ../../hyprland/plugins/themePicker/ThemePicker.qml {
            themeSet = lib.getExe themeSet;
            readlink = lib.getExe' pkgs.coreutils "readlink";
            currentTheme = "${config.home-manager.users.${username}.xdg.stateHome}/theme/current";
            themes = builtins.toJSON (
              map (
                name:
                let
                  theme = paletteOf name;
                in
                {
                  id = name;
                  inherit (sourceOf name) name;
                  inherit theme;
                  colors = ansiColors theme;
                  # theme-set accepts only paths under the theme's own backgrounds folder.
                  wallpapers = lib.imap1 (index: wallpaper: {
                    path = "${themesDirectory}/${name}/backgrounds/${toString index}.${extensionOf wallpaper}";
                    preview = "${mkTheme name}/previews/${toString index}.jpg";
                  }) (wallpapersOf name);
                }
              ) names
            );
          }
        } $out/ThemePicker.qml
      '';
    in
    {
      programs.nixos-hyprland.dmsPlugins.themePicker = themePicker;

      # The per-user profile links only listed paths; theme-set reads the themes from there.
      environment.pathsToLink = [ "/share/desktop-themes" ];

      # GTK reads the icon theme that theme-set writes to dconf only when it finds
      # the org.gnome.desktop.interface schema. Without it, Qt's gtk3 platform theme
      # falls back to Adwaita, which is not installed, and named tray icons break.
      environment.sessionVariables.XDG_DATA_DIRS = [
        (pkgs.glib.getSchemaDataDirPath pkgs.gsettings-desktop-schemas)
      ];

      home-manager.users.${username} =
        { config, lib, ... }:
        {
          home.packages = [
            themes
            themeSet
            pkgs.adw-gtk3
            pkgs.yaru-theme
          ];

          # DMS writes dank-colors.css on every theme change.
          xdg.configFile = {
            "gtk-3.0/gtk.css".text = ''@import url("dank-colors.css");'';
            "gtk-4.0/gtk.css".text = ''@import url("dank-colors.css");'';
          };

          # theme-set links the selected desktop theme here.
          home.file.".omp/agent/themes/desktop.json".source =
            config.lib.file.mkOutOfStoreSymlink "${config.xdg.stateHome}/theme/current/omp.json";

          # Ghostty, Hyprland, Neovim, and omp read the theme through this link.
          # Point a missing or dangling link at the default theme.
          home.activation.defaultDesktopTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            state_dir=${lib.escapeShellArg "${config.xdg.stateHome}/theme"}
            if [[ ! -d "$state_dir/current" ]]; then
              run mkdir -p "$state_dir"
              run ln -sfn ${lib.escapeShellArg "${themesDirectory}/catppuccin-mocha"} "$state_dir/current"
            fi
          '';

          # Qt apps follow the GTK theme. The gtk3 plugin ships with qtbase.
          home.sessionVariables.QT_QPA_PLATFORMTHEME = "gtk3";
        };
    };
}
