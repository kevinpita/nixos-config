{ config, inputs, ... }:
{
  flake.overlays.default =
    final: _prev:
    let
      herdr = inputs.herdr-nix.overlays.default final _prev;
    in
    {
      exrpd = final.callPackage ../packages/exrpd/package.nix { };
      exrpd-pin-release = final.callPackage ../packages/exrpd-pin-release/package.nix { };
      explainer-video-env = final.callPackage ../packages/explainer-video/package.nix { };
      gh-pr-artifact = final.callPackage ../packages/gh-pr-artifact/package.nix { };
      helm-tui = final.callPackage ../packages/helm-tui/package.nix { };
      herdr-app = herdr.herdr;
      inherit (herdr) herdr-core;
      mcp-reva = final.callPackage ../packages/mcp-reva/package.nix { };
      omp-pin-release = final.callPackage ../packages/omp-pin-release/package.nix { };
      orca-pin-release = final.callPackage ../packages/orca-pin-release/package.nix { };
      inherit (final.callPackage ../packages/orca/package.nix { })
        orca-desktop
        orca-server
        ;
      pgbot = final.callPackage ../packages/pgbot/package.nix { };
      plymouth-nixos-grub = final.callPackage ../packages/plymouth-nixos-grub/package.nix {
        grubTheme = inputs.nixos-grub-themes.packages.${final.stdenv.hostPlatform.system}.nixos;
      };
      rea = final.callPackage ../packages/rea/package.nix { };
      share-test = final.callPackage ../packages/share-test/package.nix { };
    };

  perSystem =
    { pkgs, ... }:
    {
      packages = config.flake.overlays.default pkgs pkgs;
    };
}
