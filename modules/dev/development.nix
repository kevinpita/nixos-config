{
  flake.modules.nixos.development =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    {
      environment.systemPackages = with pkgs; [
        # Build tools and language runtimes
        gnumake
        go
        gotest
        # Node.js 22 meets REA's engine range. nixpkgs Node 24 is older than its ^24.22.1 minimum, and its scripts fail on Node 26.
        nodejs_22
        python3

        # Shell script and GitHub Actions linters
        actionlint
        shellcheck

        # Audio and video processing
        ffmpeg

        # Security scanning
        trivy

        # Database and messaging clients
        lazysql
        postgresql
        pgbot

        # Blockchain nodes and local labs
        exrpd
        forklab

      ];

      # Desktop apps such as Orca IDE install CLI shims in ~/.local/bin.
      environment.localBinInPath = true;

      home-manager.users.${username} = {
        home.packages = with pkgs; [
          # Nix language tools
          nixd
          nixfmt

          # AI code review CLI
          open-code-review
        ];

        programs = {
          direnv = {
            enable = true;
            enableZshIntegration = false;
            nix-direnv.enable = true;
          };

          # Export the initial environment before Powerlevel10k's instant prompt,
          # then install the directory-change hook immediately afterward.
          zsh.initContent = lib.mkMerge [
            (lib.mkOrder 490 ''
              emulate zsh -c "$(${lib.getExe pkgs.direnv} export zsh)"
            '')
            (lib.mkOrder 505 ''
              emulate zsh -c "$(${lib.getExe pkgs.direnv} hook zsh)"
            '')
          ];
        };
      };
    };

  flake.modules.nixos.workstation =
    {
      config,
      pkgs,
      username,
      ...
    }:
    let
      sublimeUserPackage = "${config.programs.nh.flake}/sublime-text/User";
    in
    {
      home-manager.users.${username} =
        { config, ... }:
        {
          home.packages = with pkgs; [
            # Database clients
            dbeaver-bin
            datagrip

            # Editors and integrated development environments
            arduino-ide
            goland
            intellij-idea
            sublime4
          ];

          xdg.configFile."sublime-text/Packages/User".source =
            config.lib.file.mkOutOfStoreSymlink sublimeUserPackage;
        };
    };
}
