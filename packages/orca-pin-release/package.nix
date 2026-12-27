{
  writeShellApplication,
  coreutils,
  curl,
  jq,
  nix,
}:

# Run from the repository root, before `nix flake update`. Moves
# orca/release.json to the newest Orca release with both desktop and server
# hashes.
writeShellApplication {
  name = "orca-pin-release";
  runtimeInputs = [
    coreutils
    curl
    jq
    nix
  ];
  text = ''
    redirect=$(curl --fail --silent --show-error --head --output /dev/null \
      --write-out '%{redirect_url}' https://github.com/stablyai/orca/releases/latest)
    version=''${redirect##*/v}
    if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      echo "Unexpected orca release redirect: '$redirect'" >&2
      exit 1
    fi

    current=""
    if [[ -f orca/release.json ]]; then
      current=$(jq --raw-output '.version // empty' orca/release.json)
    fi
    if [[ "$version" == "$current" ]]; then
      exit 0
    fi

    release="https://github.com/stablyai/orca/releases/download/v$version"
    desktop_hash=$(nix --extra-experimental-features nix-command store prefetch-file --json \
      "$release/orca-linux.AppImage" | jq --raw-output .hash)
    server_hash=$(nix --extra-experimental-features nix-command store prefetch-file --json \
      "$release/orca-server-linux-x64.tar.gz" | jq --raw-output .hash)
    if [[ $desktop_hash != sha256-* || $server_hash != sha256-* ]]; then
      echo "Unexpected orca hashes for v$version: desktop '$desktop_hash', server '$server_hash'" >&2
      exit 1
    fi

    tmp=$(mktemp orca/release.json.XXXXXX)
    trap 'rm -f -- "$tmp"' EXIT
    jq --null-input \
      --arg version "$version" \
      --arg desktopHash "$desktop_hash" \
      --arg serverHash "$server_hash" \
      '{ version: $version, desktopHash: $desktopHash, serverHash: $serverHash }' \
      > "$tmp"
    mv -f -- "$tmp" orca/release.json
    trap - EXIT
  '';
}
