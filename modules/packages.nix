{ config, inputs, ... }:
{
  flake.overlays.default = final: _prev: {
    atuin-next = final.callPackage ../packages/atuin/package.nix { };
    codex = final.callPackage "${inputs.codex-cli-nix}/package.nix" { };
    exrpd = final.callPackage ../packages/exrpd/package.nix { };
    explainer-video-env = final.callPackage ../packages/explainer-video/package.nix { };
    gh-pr-artifact = final.callPackage ../packages/gh-pr-artifact/package.nix { };
    herdr-app = (inputs.herdr-nix.overlays.default final _prev).herdr;
    inherit ((inputs.herdr-nix.overlays.default final _prev)) herdr-core;
    mcp-reva = final.callPackage ../packages/mcp-reva/package.nix { };
    omp-pin-release = final.callPackage ../packages/omp-pin-release/package.nix { };
    open-code-review = final.callPackage ../packages/open-code-review/package.nix { };
    inherit (final.callPackage ../packages/orca/package.nix { })
      orca-desktop
      orca-server
      ;
    openmono-nerd = final.callPackage ../packages/openmono-nerd/package.nix { };
    plymouth-nixos-grub = final.callPackage ../packages/plymouth-nixos-grub/package.nix {
      grubTheme = inputs.nixos-grub-themes.packages.${final.stdenv.hostPlatform.system}.nixos;
    };
    prometheus-podman-exporter =
      final.callPackage ../packages/prometheus-podman-exporter/package.nix
        { };
    rea = final.callPackage ../packages/rea/package.nix { };
  };

  perSystem =
    { pkgs, ... }:
    {
      packages = config.flake.overlays.default pkgs pkgs;
    };
}
