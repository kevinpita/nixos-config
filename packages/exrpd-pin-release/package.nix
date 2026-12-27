{
  writeShellApplication,
  coreutils,
  curl,
  gawk,
  jq,
  nix,
}:

# Run from the repository root, before `nix flake update`. Moves each network
# entry in exrpd/releases.json to the version served by its RPC endpoint when
# that version has a published GitHub release tarball.
writeShellApplication {
  name = "exrpd-pin-release";
  runtimeInputs = [
    coreutils
    curl
    gawk
    jq
    nix
  ];
  text = ''
    file=exrpd/releases.json
    state=$(if [[ -f "$file" ]]; then cat "$file"; else echo '{}'; fi)

    update_network() {
      local network=$1 suffix=$2 version current checksums hex hash
      version=$(curl --fail --silent --show-error --location \
        "https://cosmos-rpc''${suffix}.xrplevm.org/abci_info" |
        jq --raw-output --exit-status '.result.response.version')
      if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
        echo "Unexpected exrpd $network version: '$version'" >&2
        exit 1
      fi

      current=$(jq --raw-output --arg n "$network" '.[$n].version // empty' <<<"$state")
      if [[ "$version" == "$current" ]]; then
        return 0
      fi

      if ! checksums=$(curl --fail --silent --location \
        "https://github.com/xrplevm/node/releases/download/v$version/checksums.txt"); then
        echo "exrpd-pin-release: $network runs $version, which has no GitHub release; keeping ''${current:-none}" >&2
        return 0
      fi

      hex=$(awk -v target="node_''${version}_Linux_amd64.tar.gz" '$2 == target { print $1 }' <<<"$checksums")
      if [[ ! $hex =~ ^[0-9a-f]{64}$ ]]; then
        echo "Unexpected exrpd checksum for $network v$version: '$hex'" >&2
        exit 1
      fi

      hash=$(nix --extra-experimental-features nix-command hash convert \
        --hash-algo sha256 --from base16 --to sri "$hex")
      if [[ $hash != sha256-* ]]; then
        echo "Unexpected exrpd SRI hash for $network v$version: '$hash'" >&2
        exit 1
      fi

      state=$(jq --arg n "$network" --arg v "$version" --arg h "$hash" \
        '.[$n] = { version: $v, hash: $h }' <<<"$state")
    }

    update_network mainnet ""
    update_network testnet ".testnet"
    update_network devnet ".devnet"

    tmp=$(mktemp "$file.XXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    jq '{ mainnet, testnet, devnet }' <<<"$state" > "$tmp"
    mv -f -- "$tmp" "$file"
    trap - EXIT
  '';
}
