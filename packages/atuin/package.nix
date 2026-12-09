# Atuin 18.26.0 added Threads for the Antigravity CLI, and the nixpkgs input
# is older. The `base` aspect stops the build when nixpkgs has this version
# or a later one. Delete this package then.
{
  atuin,
  fetchFromGitHub,
  rustPlatform,
}:
atuin.overrideAttrs (
  finalAttrs: _: {
    version = "18.27.0";

    src = fetchFromGitHub {
      owner = "atuinsh";
      repo = "atuin";
      tag = "v${finalAttrs.version}";
      hash = "sha256-EtPCr5eTN3iHDosE2iGyjSWT0IaanJk82mneF1Xz5VQ=";
    };

    cargoDeps = rustPlatform.fetchCargoVendor {
      inherit (finalAttrs) pname version src;
      hash = "sha256-+FSbJwlqCg8X6gUO16Qs1/cn1fzx8JD/8LUlJKVqx7c=";
    };

    # nixpkgs builds this version without the tests and their patch,
    # because the tests depend on timing.
    postPatch = "";
    doCheck = false;
  }
)
