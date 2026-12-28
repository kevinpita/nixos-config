inputs:
{
  config,
  wlib,
  lib,
  pkgs,
  ...
}:
{
  imports = [ wlib.wrapperModules.neovim ];

  options.nvim-lib.neovimPlugins = lib.mkOption {
    readOnly = true;
    type = lib.types.attrsOf wlib.types.stringable;
    default = config.nvim-lib.pluginsFromPrefix "plugins-" inputs;
  };

  config.settings.config_directory = "${lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./init.lua
      (lib.fileset.maybeMissing ./lua)
      (lib.fileset.maybeMissing ./after)
    ];
  }}";
  config.settings.dont_link = true;
  config.hosts.python3.nvim-host.dontWrap = true;
  config.hosts.python3.nvim-host.package = "${config.hosts.python3.package}/bin/python3";
  config.hosts.node.nvim-host.dontWrap = true;
  config.hosts.node.nvim-host.package = "${config.hosts.node.package}";
  config.hosts.ruby.nvim-host.enable = false;

  config.specs.lze.data = with config.nvim-lib.neovimPlugins; [
    lze
    lzextras
  ];

  config.specs.general = {
    after = [ "lze" ];
    lazy = true;
    data = with pkgs.vimPlugins; [
      {
        data = vim-sleuth;
        lazy = false;
      }
      gitsigns-nvim
      telescope-nvim
      telescope-fzf-native-nvim
      plenary-nvim
      (nvim-treesitter.withPlugins (
        grammars: with grammars; [
          bash
          go
          gomod
          javascript
          json
          markdown
          markdown_inline
          nix
          regex
          toml
          tsx
          typescript
          yaml
        ]
      ))
      nvim-tree-lua
      nvim-web-devicons
      diffview-nvim
      render-markdown-nvim
      which-key-nvim
    ];
  };

  config.specs.colorscheme = {
    after = [ "lze" ];
    lazy = true;
    data = with pkgs.vimPlugins; [ mini-base16 ];
  };

  # Lua for the default desktop theme, for when theme-set has not linked one.
  config.info.default_theme =
    let
      desktopThemes = import ../modules/_desktop-themes.nix { inherit inputs lib; };
    in
    desktopThemes.neovimTheme "catppuccin-mocha" (desktopThemes.paletteOf "catppuccin-mocha");

  config.runtimePkgs = with pkgs; [
    tree-sitter
    ripgrep
    fd
    wl-clipboard
    xdg-utils
  ];

  options.nvim-lib.pluginsFromPrefix = lib.mkOption {
    type = lib.types.raw;
    readOnly = true;
    default =
      prefix: inputs:
      lib.pipe inputs [
        builtins.attrNames
        (builtins.filter (s: lib.hasPrefix prefix s))
        (map (
          input:
          let
            name = lib.removePrefix prefix input;
          in
          {
            inherit name;
            value = config.nvim-lib.mkPlugin name inputs.${input};
          }
        ))
        builtins.listToAttrs
      ];
  };
}
