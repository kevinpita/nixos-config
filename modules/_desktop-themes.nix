# Desktop theme palettes from themes/<name>/theme.toml, shared by the
# Hyprland theme switcher and by hosts without a desktop.
{ inputs, lib }:
rec {
  # Each directory is a theme. themes/artworks.toml lists the shared artworks.
  names = builtins.attrNames (
    lib.filterAttrs (_: type: type == "directory") (builtins.readDir ../themes)
  );

  # The theme file: a base16 or base24 scheme, the icon theme, and the wallpapers.
  sourceOf = name: builtins.fromTOML (builtins.readFile ../themes/${name}/theme.toml);

  # Named colors from the scheme. base16 schemes have no base10-base17, so
  # their darker backgrounds and bright colors fall back to the base colors.
  paletteOf =
    name:
    let
      source = sourceOf name;
      p = source.palette;
    in
    {
      inherit (source) icons;
      mode = source.variant;
      accent = p.base0D;
      selection = p.base02;
      muted = p.base03;
      background = p.base00;
      dark_background = p.base10 or p.base00;
      darker_background = p.base11 or p.base00;
      lighter_background = p.base01;
      foreground = p.base05;
      dark_foreground = p.base04;
      light_foreground = p.base06;
      bright_foreground = p.base07;
      red = p.base08;
      orange = p.base09;
      yellow = p.base0A;
      green = p.base0B;
      cyan = p.base0C;
      blue = p.base0D;
      magenta = p.base0E;
      inherit (p) base0F;
      bright_red = p.base12 or p.base08;
      bright_yellow = p.base13 or p.base0A;
      bright_green = p.base14 or p.base0B;
      bright_cyan = p.base15 or p.base0C;
      bright_blue = p.base16 or p.base0D;
      bright_magenta = p.base17 or p.base0E;
    };

  # Terminal colors 0-15, shared by ghostty and omp.
  ansiColors = theme: [
    theme.background
    theme.red
    theme.green
    theme.yellow
    theme.blue
    theme.magenta
    theme.cyan
    theme.foreground
    theme.muted
    theme.bright_red
    theme.bright_green
    theme.bright_yellow
    theme.bright_blue
    theme.bright_magenta
    theme.bright_cyan
    theme.bright_foreground
  ];

  # omp's titanium theme with its colors taken from the palette. Answer
  # text is brighter than thinking text. New titanium color keys still
  # arrive with omp updates.
  ompTheme =
    theme:
    lib.recursiveUpdate
      (lib.importJSON "${inputs.oh-my-pi}/packages/tui/src/theme/data/defaults.json").titanium
      {
        name = "desktop";
        vars = {
          brushedTitanium = theme.background;
          darkTitanium = theme.dark_background;
          subtleGray = theme.lighter_background;
          electricBlue = theme.accent;
          deepBlue = theme.blue;
          titaniumGold = theme.yellow;
          brightAluminum = if theme.mode == "light" then theme.foreground else theme.bright_foreground;
          dimAluminum = theme.dark_foreground;
          warningAmber = theme.bright_yellow;
          readoutGreen = theme.bright_green;
          alertRed = theme.bright_red;
        };
        colors = {
          assistantMessageText = "brightAluminum";
          thinkingText = theme.muted;
          mdCode = theme.bright_cyan;
          mdCodeBlockBorder = theme.selection;
          mdQuoteBorder = theme.selection;
          mdHr = theme.selection;
          mdListBullet = "deepBlue";
          # titanium writes these as hex instead of vars.
          borderMuted = theme.lighter_background;
          dim = theme.muted;
          syntaxComment = theme.muted;
          toolErrorBg = theme.darker_background;
          thinkingOff = theme.selection;
          thinkingMinimal = theme.selection;
          thinkingLow = theme.muted;
          pythonMode = theme.bright_yellow;
        };
        terminal = {
          inherit (theme) background foreground;
          chrome = theme.dark_background;
          widget = theme.lighter_background;
          ansi = ansiColors theme;
        };
      };

  # A mini.base16 colorscheme from the palette.
  neovimTheme = name: theme: ''
    nixInfo.lze.trigger_load("mini.base16")
    require("mini.base16").setup({
      palette = {
        base00 = "${theme.background}",
        base01 = "${theme.lighter_background}",
        base02 = "${theme.selection}",
        base03 = "${theme.muted}",
        base04 = "${theme.dark_foreground}",
        base05 = "${theme.foreground}",
        base06 = "${theme.light_foreground}",
        base07 = "${theme.bright_foreground}",
        base08 = "${theme.red}",
        base09 = "${theme.orange}",
        base0A = "${theme.yellow}",
        base0B = "${theme.green}",
        base0C = "${theme.cyan}",
        base0D = "${theme.blue}",
        base0E = "${theme.magenta}",
        base0F = "${theme.base0F}",
      },
    })
    vim.g.colors_name = "theme-${name}"
    vim.api.nvim_exec_autocmds("ColorScheme", { modeline = false })
  '';
}
