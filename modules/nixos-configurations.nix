{
  config,
  inputs,
  lib,
  ...
}:
let
  username = "kevin";
  tailnetDomain = "tail235c8.ts.net";
  system = "x86_64-linux";

  overlays = [
    inputs.claude-desktop-nix.overlays.default

    inputs.bast-nix.overlays.default

    inputs.ink-nix.overlays.default

    inputs.forklab.overlays.default

    config.flake.overlays.default
    config.flake.overlays.nixpkgs-fixes

    # The default installs the OCR data of every language, about 1 GiB.
    (_final: prev: {
      tesseract = prev.tesseract.override {
        enableLanguages = [
          "eng"
          "spa"
        ];
      };
      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (_pyFinal: pyPrev: {
          pytesseract = pyPrev.pytesseract.overridePythonAttrs (old: {
            disabledTests = (old.disabledTests or [ ]) ++ [
              "test_image_to_string_european"
              "test_image_to_osd"
              "default_empty_config"
              "invalid_config"
            ];
          });
        })
      ];
    })
  ];

  pkgs = import inputs.nixpkgs {
    inherit system overlays;
    config.allowUnfree = true;
  };

  privateInputs = import ../lib/private-inputs.nix {
    secrets = inputs.nixos-secrets;
    work = inputs.nixos-work;
    inherit username;
  };

  hostModules = lib.filterAttrs (name: _: lib.hasPrefix "hosts/" name) config.flake.modules.nixos;

  hostsWithRole =
    role:
    lib.attrNames (
      lib.filterAttrs (_: host: lib.elem role host.config.host.roles) config.flake.nixosConfigurations
    );

  rolesModule = {
    options.host = {
      roles = lib.mkOption {
        type = lib.types.listOf (
          lib.types.enum [
            "desktop"
            "ephemeral"
            "server"
            "workstation"
          ]
        );
        default = [ ];
        description = "Roles this host imports. Other hosts read them through hostsWithRole.";
      };
      monitored = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether selfhosted Prometheus and alerting scrape and alert on this host.";
      };
    };
  };
in
{
  imports = [ inputs.flake-parts.flakeModules.modules ];

  flake.nixosConfigurations = lib.mapAttrs' (
    name: module:
    let
      hostname = lib.removePrefix "hosts/" name;
    in
    lib.nameValuePair hostname (
      inputs.nixpkgs.lib.nixosSystem {
        inherit system pkgs;
        modules = [
          module
          rolesModule
          inputs.disko.nixosModules.disko
          inputs.home-manager.nixosModules.home-manager
          config.flake.modules.nixos.neovim
          inputs.sops-nix.nixosModules.sops
        ];
        specialArgs = {
          inherit
            inputs
            username
            hostname
            hostsWithRole
            tailnetDomain
            ;
          inherit (privateInputs) ciMode workConfig;
        };
      }
    )
  ) hostModules;
}
