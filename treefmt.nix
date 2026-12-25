_:

{
  projectRootFile = "flake.nix";

  programs = {
    deadnix.enable = true;
    mdformat = {
      enable = true;
      plugins = ps: [
        # Upstream pins flit_core below 4, and nixpkgs defaults to 4.
        (ps.mdformat-frontmatter.override { flit-core = ps.flit-core_3; })
      ];
    };
    nixfmt.enable = true;
    statix.enable = true;
    yamlfmt.enable = true;
  };
}
