#!/usr/bin/env bash
# Compare manual pins with upstream and the locked nixpkgs, without local overlays.
# shellcheck disable=SC2329 # pin calls the lookup functions through "$@".
set -euo pipefail
cd "$(dirname "$0")/.."
export GIT_TERMINAL_PROMPT=0

version='s/.*version = "([^"]+)";.*/\1/p'
revision='s/.*rev = "v?([^"]+)";.*/\1/p'
stable='^[0-9]+(\.[0-9]+)*$'
declare -a pins=()
declare -A attrs=()
failed=0
gh_token=$(gh auth token 2>/dev/null || true)

# Newest stable version tag of GitHub repository $1. $2 is the tag prefix.
# $3 limits the versions, for example to one major release.
newest_tag() {
  git ls-remote --tags --refs "https://github.com/$1" "refs/tags/$2*" |
    sed -E "s|.*refs/tags/$2||" | grep -E "$stable" | grep -E "^${3:-}" | sort -V | tail -n 1
}

# Some repositories have old or floating tags above their latest release.
newest_release() {
  local -a auth=()
  if [[ -n "$gh_token" ]]; then
    auth=(-H "Authorization: Bearer $gh_token")
  fi
  curl -fsSL "${auth[@]}" "https://api.github.com/repos/$1/releases/latest" | jq -er '.tag_name | ltrimstr("v")'
}

# Head of the default branch of GitHub repository $1.
newest_commit() {
  git ls-remote "https://github.com/$1" HEAD | cut -f1
}

# Newest stable version of chart $2 in Helm repository $1.
newest_chart() {
  curl -fsSL "$1/index.yaml" | yq ".entries.\"$2\"[].version" |
    grep -E "$stable" | sort -V | tail -n 1
}

newest_npm() {
  curl -fsSL "https://registry.npmjs.org/$1/latest" | jq -er .version
}

# Match the deployed node, including release candidates on devnet.
exrpd_version() {
  curl -fsSL "https://cosmos-rpc$1.xrplevm.org/abci_info" | jq -er .result.response.version
}

# pin NAME FILE EXPR LOOKUP...
# For JSON files, EXPR is a jq filter; otherwise it is a sed program that must
# match one line. The lookup command prints the newest upstream value.
pin() {
  local name=$1 file=$2 expr=$3 pinned newest attr=$1
  local -a matches=()
  shift 3
  if [[ $file == *.json ]]; then
    pinned=$(jq -er "$expr" "$file") || pinned=""
  else
    mapfile -t matches < <(sed -nE "$expr" "$file")
    if ((${#matches[@]} == 1)); then
      pinned=${matches[0]}
    else
      echo "pins: expected 1 pinned value for $name in $file, found ${#matches[@]}" >&2
      failed=1
      return
    fi
  fi
  if [[ -z "$pinned" ]]; then
    echo "pins: found no pinned value for $name in $file" >&2
    failed=1
    return
  fi
  newest=$("$@") || newest=""
  case $name in
    mexrpd | texrpd | dexrpd) attr=exrpd ;;
    helm) attr=kubernetes-helm ;;
    orca) attr=orca-ide ;; # pkgs.orca is GNOME's screen reader.
    *-chart | dms-* | dank-calculator) attr=- ;;
  esac
  attrs[$attr]=1
  pins+=("$name $attr $pinned ${newest:-?}")
}

pin mexrpd exrpd/releases.json .mainnet.version exrpd_version ""
pin texrpd exrpd/releases.json .testnet.version exrpd_version .testnet
pin dexrpd exrpd/releases.json .devnet.version exrpd_version .devnet
pin helm-tui packages/helm-tui/package.nix "$version" newest_release pidanou/helm-tui
pin pgbot packages/pgbot/package.nix "$version" newest_release pgrundev/pgbot
pin orca orca/release.json .version newest_release stablyai/orca
pin rea packages/rea/package.nix "$version" newest_tag morluto/rea rea-agents-
pin helm modules/cloud/kubernetes-client.nix "$version" newest_tag helm/helm v '3\.'
pin omasnap modules/hyprland/desktop.nix "$version" newest_tag omacom/omasnap v
pin hyprland-preview-share-picker modules/hyprland/desktop.nix "$revision" newest_commit WhySoBad/hyprland-preview-share-picker
pin dank-calculator modules/hyprland/calculator.nix "$revision" newest_tag rochacbruno/DankCalculator ""
pin dms-dankcalendar modules/hyprland/dank-calendar.nix "$revision" newest_commit arqueon/dms-dankcalendar
pin dms-emoji-launcher modules/hyprland/dms-emoji-launcher.nix "$revision" newest_commit devnullvoid/dms-emoji-launcher
pin dms-docker-manager modules/hyprland/docker-manager.nix "$revision" newest_tag LuckShiba/DmsDockerManager v
pin external-secrets-chart modules/selfhosted/secrets.nix 's/.*chartVersion = "([^"]+)";.*/\1/p' \
  newest_chart https://charts.external-secrets.io external-secrets
pin traefik-chart modules/selfhosted/web.nix 's/.*ingressChartVersion = "([^"]+)";.*/\1/p' \
  newest_chart https://traefik.github.io/charts traefik
pin gh-pr-artifact packages/gh-pr-artifact/package.nix "$version" newest_tag github/gh-pr-artifact v

# Fetch only nixpkgs. This command must also work without the private flake inputs.
versions=$(PIN_ATTRS="${!attrs[*]}" nix eval --json --file - <<'NIX'
let
  names = pkgs.lib.splitString " " (builtins.getEnv "PIN_ATTRS");
  lock = builtins.fromJSON (builtins.readFile ./flake.lock);
  src = builtins.fetchTree lock.nodes.${lock.nodes.${lock.root}.inputs.nixpkgs}.locked;
  pkgs = import src {
    system = "x86_64-linux";
    overlays = [];
    config = { allowUnfree = true; allowAliases = false; };
  };
in pkgs.lib.genAttrs names (name: pkgs.${name}.version or null)
NIX
)

rows=$'PIN\tPINNED\tNIXPKGS\tUPSTREAM\tACTION\n'
for pin in "${pins[@]}"; do
  read -r name attr pinned newest <<< "$pin"
  stock=$(jq -r --arg attr "$attr" '.[$attr] // "-"' <<< "$versions")
  action=keep
  if [[ $newest == "?" ]]; then
    action=unknown
    failed=1
  elif [[ $stock =~ $stable && $pinned =~ $stable ]] &&
    [[ $name != helm || $stock == 3.* ]] &&
    printf '%s\n' "$pinned" "$stock" | sort -VC; then
    action=drop
    # The local package also provides the omp skill and the Ghidra wrapper.
    if [[ $name == rea ]]; then action=review; fi
  elif [[ $pinned != "$newest" ]]; then
    action=update
  fi
  if [[ $pinned =~ ^[0-9a-f]{40}$ ]]; then
    pinned=${pinned:0:12}
    newest=${newest:0:12}
  fi
  rows+="$name"$'\t'"$pinned"$'\t'"$stock"$'\t'"$newest"$'\t'"$action"$'\n'
done

printf '%s' "$rows" | column -t -s $'\t'
exit "$failed"
