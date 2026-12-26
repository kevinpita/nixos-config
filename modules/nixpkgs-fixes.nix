{ inputs, ... }:
{
  # These packages do not build with the locked nixpkgs. Take the cached builds of
  # the last revision that had them. Remove a package from the list when it builds
  # again, and remove the nixpkgs-working input when the list is empty.
  flake.overlays.nixpkgs-fixes =
    final: prev:
    let
      working = import inputs.nixpkgs-working {
        inherit (final.stdenv.hostPlatform) system;
        config.allowUnfree = true;
      };
    in
    {
      inherit (working)
        devenv
        proton-vpn
        prusa-slicer
        super-slicer-beta
        unar
        whisper-cpp
        ;

      # Only the documentation is broken. NixOS installs it with python3.
      python3 = prev.python3 // {
        inherit (working.python3) doc;
      };
    };
}
