#!/usr/bin/env bash
# Build flake checks and evaluate every host and package in parallel.
# usage: check.sh FLAKE_DIR [NIX_FAST_BUILD_ARG]...
set -euo pipefail

flake=${1:?missing flake directory}
shift

if command -v nix-fast-build >/dev/null 2>&1; then
  nfb=(nix-fast-build)
else
  nfb=(nix run nixpkgs#nix-fast-build --)
fi

"${nfb[@]}" --flake "${flake}#checks" "$@"
"${nfb[@]}" --dry-run --flake "${flake}#" \
  --select 'outputs: { hosts = builtins.mapAttrs (_: c: c.config.system.build.toplevel) outputs.nixosConfigurations; packages = outputs.packages.x86_64-linux; }' \
  "$@"
