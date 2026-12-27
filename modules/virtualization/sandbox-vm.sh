usage() {
  cat <<'EOF'
usage: sandbox-vm up [DIR] [--name NAME] [--mem SIZE] [--cpu N] [--with PATH]...
       sandbox-vm down NAME
       sandbox-vm rm NAME
       sandbox-vm list
       sandbox-vm image

up     Start a VM for the git repository that contains DIR (default: the
       current directory). A new VM gets a copy of the history and of the
       tracked files with their local changes. It does not get ignored or
       untracked files, hooks, or the git config. --with adds an untracked
       file or directory to the copy.
       --name  VM name (default: the repository directory name)
       --mem   RAM, locked on the host while the VM runs (default: 8G)
       --cpu   CPU threads, in whole cores that the host stops using while
               the VM runs (default: 4)
       For a VM that exists, up starts it again with its first settings.
down   Stop the VM and free its RAM and CPUs. Its disk stays.
rm     Delete the VM and its disk.
list   Show the VMs.
image  Build the guest image from the flake again. New VMs use it.

The VM reaches the internet. It does not reach this machine, the local
network, or the tailnet. Connect with `ssh sbx-NAME`. Nothing comes back by
itself: fetch the work with the git command that up prints.
EOF
}

fail() {
  echo "sandbox-vm: $1" >&2
  exit 64
}

wait_for() {
  local timeout=$1 description=$2 deadline
  shift 2
  deadline=$((SECONDS + timeout))
  until "$@" 2>/dev/null; do
    ((SECONDS < deadline)) || fail "timed out waiting for $description after ${timeout}s"
    sleep 1
  done
}

key="$state/id_ed25519"
known_hosts="$state/known_hosts"
image=sandbox-vm

instance_exists() {
  incus info "$1" >/dev/null 2>&1
}

is_running() {
  [[ $(incus list "^$1\$" --columns s --format csv) == RUNNING ]]
}

vm_of() {
  [[ $# == 1 ]] || fail "one VM name is required"
  vm="sbx-${1#sbx-}"
  instance_exists "$vm" || fail "no VM named $vm"
}

import_image() {
  local out
  out=$(nix build --no-link --print-out-paths "$flake#sandbox-vm-image")
  incus image import "$out/metadata.tar.xz" "$out/disk.qcow2" --alias "$image" --reuse
}

# Incus keeps no ACL in a preseed, so this command owns the whole setup.
# The ACL is the rule that keeps a VM off the private networks.
ensure_incus() {
  incus storage show sandbox >/dev/null 2>&1 ||
    incus storage create sandbox btrfs source=/var/lib/incus/storage-pools/sandbox
  incus network acl show sandbox-egress >/dev/null 2>&1 || incus network acl create sandbox-egress
  incus network acl edit sandbox-egress <<'EOF'
description: Sandbox VMs reach the internet only
egress:
  - action: reject
    destination: 10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,169.254.0.0/16
    state: enabled
EOF
  incus network show sbxbr0 >/dev/null 2>&1 || incus network create sbxbr0 --type=bridge
  # The bridge serves neither DHCP nor DNS, so a VM reaches no host service.
  incus network edit sbxbr0 <<EOF
config:
  ipv4.address: $subnet.1/24
  ipv4.nat: "true"
  ipv4.dhcp: "false"
  ipv6.address: none
  dns.mode: none
  security.acls: sandbox-egress
  security.acls.default.egress.action: allow
  security.acls.default.ingress.action: allow
EOF
  incus profile show sandbox >/dev/null 2>&1 || incus profile create sandbox
  incus profile edit sandbox <<'EOF'
description: Sandbox VM
config:
  # The guest image boots an unsigned kernel.
  security.secureboot: "false"
  # QEMU allocates and locks all the RAM of the VM when it starts. The
  # balloon must not give the free guest pages back to the host.
  raw.qemu: -overcommit mem-lock=on
  raw.qemu.conf: |-
    [device "qemu_balloon"]
    free-page-reporting = "off"
devices:
  eth0:
    type: nic
    name: eth0
    network: sbxbr0
    # A VM does not reach another VM, and it sends only from the MAC and
    # the address that up gives its NIC.
    security.port_isolation: "true"
    security.ipv4_filtering: "true"
    security.ipv6_filtering: "true"
    ipv6.address: none
  root:
    type: disk
    path: /
    pool: sandbox
    size: 40GiB
EOF
}

sandbox_config() {
  incus list '^sbx-' --format json | jq --raw-output --arg key "$1" '.[].config[$key] // empty'
}

free_address() {
  local used host
  used=$(sandbox_config user.sandbox.address)
  for host in $(seq 2 254); do
    if ! grep --quiet --line-regexp --fixed-strings "$subnet.$host/24" <<<"$used"; then
      echo "$subnet.$host"
      return
    fi
  done
  fail "no free address in $subnet.0/24"
}

# Prints "6,14" for the sibling list "6,14" and "6,7" for "6-7".
expand_cpus() {
  local first last
  tr ',' '\n' | while IFS=- read -r first last; do
    seq "$first" "${last:-$first}"
  done | paste --serial --delimiters=,
}

# Prints N free CPU threads as whole cores, highest core first. The core of
# CPU 0 always stays with the host.
free_cpus() {
  local want=$1 used core cpus threads picked=()
  used=$(sandbox_config limits.cpu | tr ',' '\n' | cut --delimiter=- --fields=1)
  while read -r core; do
    cpus=$(expand_cpus <<<"$core")
    [[ ,$cpus, == *,0,* ]] && continue
    grep --quiet --line-regexp --fixed-strings --file=<(tr ',' '\n' <<<"$cpus") <<<"$used" && continue
    IFS=, read -r -a threads <<<"$cpus"
    ((want % ${#threads[@]} == 0)) || fail "--cpu must be a multiple of ${#threads[@]}, the threads of one core"
    picked+=("${threads[@]}")
    ((${#picked[@]} < want)) || break
  done < <(cat /sys/devices/system/cpu/cpu[0-9]*/topology/thread_siblings_list | sort --unique --numeric-sort --reverse)
  ((${#picked[@]} == want)) || fail "the host has no $want free CPU threads"
  # Incus reads one bare number as a count, so each CPU is a range.
  printf '%s\n' "${picked[@]}" | sort --numeric-sort | sed 's/.*/&-&/' | paste --serial --delimiters=,
}

# Runs a command in the VM as root, through the Incus agent.
in_vm() {
  incus exec "$vm" --env PATH=/run/wrappers/bin:/run/current-system/sw/bin "$@"
}

# Runs a command in the VM as the user, in the home directory.
as_user() {
  in_vm --cwd "/home/$user" -- runuser --user "$user" -- "$@"
}

write_ssh_access() {
  local type data
  [[ -f $key ]] || ssh-keygen -q -t ed25519 -N "" -C sandbox-vm -f "$key"
  read -r type data _ < <(in_vm -- cat /etc/ssh/ssh_host_ed25519_key.pub)
  touch "$known_hosts"
  sed --in-place "/^$vm /d" "$known_hosts"
  echo "$vm $type $data" >>"$known_hosts"

  mkdir -p "$HOME/.ssh/config.d"
  cat >"$HOME/.ssh/config.d/$vm.conf" <<EOF
Host $vm
  HostName $(incus config get "$vm" user.sandbox.address | cut --delimiter=/ --fields=1)
  User $user
  IdentityFile $key
  IdentitiesOnly yes
  UserKnownHostsFile $known_hosts
  HostKeyAlias $vm
  ForwardAgent no
EOF
}

write_guest_access() {
  local token
  token=$(<"$state/gateway.token")
  as_user sh -c 'umask 077 && mkdir -p .ssh .omp/agent && cat >.ssh/authorized_keys' <"$key.pub"
  as_user sh -c 'umask 077 && cat >.omp/agent/models.yml' <<EOF
providers:
  anthropic:
    baseUrl: http://127.0.0.1:$gateway_port
    apiKey: $token
    transport: pi-native
  openai-codex:
    baseUrl: http://127.0.0.1:$gateway_port
    apiKey: $token
    transport: pi-native
EOF
}

# Copies the history and the tracked files with their local changes, unless
# the guest has the copy. The guest shows the local changes as uncommitted,
# like the host does. The host expands the path and the branch in the
# remote commands.
# shellcheck disable=SC2029
push_snapshot() {
  local dir=$1 target=$2 index branch tree snapshot head="" parents=()
  shift 2
  if ssh "$vm" "git -C $target rev-parse --quiet --verify HEAD" >/dev/null 2>&1; then
    return
  fi
  snapshot_tmp=$(mktemp --directory)
  trap 'rm -rf -- "${snapshot_tmp:-}"' EXIT
  index="$snapshot_tmp/index"
  cp "$(git -C "$dir" rev-parse --path-format=absolute --git-path index)" "$index" 2>/dev/null || true
  GIT_INDEX_FILE="$index" git -C "$dir" add --update
  if (($#)); then
    GIT_INDEX_FILE="$index" git -C "$dir" add --force -- "$@"
  fi
  tree=$(GIT_INDEX_FILE="$index" git -C "$dir" write-tree)
  rm -rf -- "$snapshot_tmp"
  snapshot_tmp=""
  trap - EXIT
  if head=$(git -C "$dir" rev-parse --quiet --verify HEAD); then
    parents=(-p "$head")
  fi
  snapshot=$(git -C "$dir" commit-tree "$tree" "${parents[@]}" -m "sandbox-vm snapshot")
  branch=$(git -C "$dir" symbolic-ref --quiet --short HEAD || echo sandbox)

  ssh "$vm" "git init --quiet --initial-branch=${branch@Q} $target"
  git -C "$dir" push --quiet "$vm:$target" "$snapshot:refs/sandbox/snapshot" ${head:+"$head:refs/sandbox/head"}
  ssh "$vm" "cd $target && git checkout --quiet -B ${branch@Q} refs/sandbox/snapshot ${head:+&& git reset --quiet refs/sandbox/head}"
}

cmd_up() {
  local dir=. name="" mem="" cpus="" extra=() copy need available address cpu_set
  while (($#)); do
    case "$1" in
    --name | --mem | --cpu | --with)
      [[ $# -ge 2 ]] || fail "$1 requires a value"
      case "$1" in
      --name) name=$2 ;;
      --mem) mem=$2 ;;
      --cpu) cpus=$2 ;;
      --with) extra+=("$(realpath --no-symlinks -- "$2")") ;;
      esac
      shift 2
      ;;
    -*) fail "unknown option: $1" ;;
    *)
      dir=$1
      shift
      ;;
    esac
  done
  git -C "$dir" rev-parse --show-toplevel >/dev/null 2>&1 || fail "$dir is not in a git repository"
  dir=$(git -C "$dir" rev-parse --show-toplevel)
  name=${name:-$(basename "$dir")}
  [[ $name =~ ^[a-z0-9]([a-z0-9-]{0,40}[a-z0-9])?$ ]] ||
    fail "the name must be lowercase letters, digits, and hyphens: $name (use --name)"
  vm="sbx-$name"
  # In its own directory, the copy cannot collide with a file of the image.
  copy="work/$name"

  if instance_exists "$vm"; then
    [[ -z $mem$cpus && ${#extra[@]} == 0 ]] ||
      fail "$vm exists and keeps its first settings. To change them, rm it and run up again"
  else
    mem=${mem:-8G}
    cpus=${cpus:-4}
    [[ $cpus =~ ^[1-9][0-9]*$ ]] || fail "--cpu must be a number: $cpus"
    need=$(numfmt --from=iec "$mem") || fail "--mem must be a size such as 8G: $mem"
    ensure_incus
    incus image info "$image" >/dev/null 2>&1 || import_image
    address=$(free_address)
    cpu_set=$(free_cpus "$cpus")
    incus init "$image" "$vm" --vm --profile sandbox \
      --device eth0,ipv4.address="$address" \
      --config limits.memory="$((need / 1048576))MiB" \
      --config limits.cpu="$cpu_set" \
      --config user.sandbox.address="$address/24" \
      --config user.sandbox.gateway="$subnet.1" \
      --config user.sandbox.source="$dir"
  fi

  if ! is_running "$vm"; then
    need=$(incus config get "$vm" limits.memory | sed 's/B$//' | numfmt --from=iec-i)
    available=$(awk '/^MemAvailable:/ { print $2 * 1024 }' /proc/meminfo)
    ((available > need)) || fail "the host has less free memory than $vm reserves"
    incus start "$vm"
  fi
  wait_for 120 "$vm guest agent and SSH host key" in_vm -- test -e /etc/ssh/ssh_host_ed25519_key.pub

  mkdir -p "$state"
  chmod 700 "$state"
  write_ssh_access
  systemctl --user start sandbox-vm-gateway.service
  write_guest_access
  systemctl --user start "sandbox-vm-tunnel@$vm.service"
  wait_for 60 "SSH on $vm" ssh -o ConnectTimeout=2 "$vm" true
  push_snapshot "$dir" "$copy" "${extra[@]}"
  systemctl start sandbox-vm-cpus.service

  cat <<EOF
$vm is running with $(incus config get "$vm" limits.memory) RAM on CPUs $(incus config get "$vm" limits.cpu | sed 's/-[0-9]*//g').
  ssh $vm                    the copy of the repository is in ~/$copy
  herdr --remote $vm
  git -C $dir fetch $vm:$copy '+refs/heads/*:refs/remotes/$vm/*'
EOF
}

cmd_down() {
  vm_of "$@"
  systemctl --user stop "sandbox-vm-tunnel@$vm.service"
  if is_running "$vm"; then
    incus stop "$vm"
  fi
  systemctl start sandbox-vm-cpus.service
}

cmd_rm() {
  vm_of "$@"
  systemctl --user stop "sandbox-vm-tunnel@$vm.service"
  incus delete --force "$vm"
  rm -f "$HOME/.ssh/config.d/$vm.conf"
  if [[ -f $known_hosts ]]; then
    sed --in-place "/^$vm /d" "$known_hosts"
  fi
  systemctl start sandbox-vm-cpus.service
}

case "${1-}" in
up | down | rm)
  command=$1
  shift
  "cmd_$command" "$@"
  ;;
list)
  incus list '^sbx-' --columns "ns,limits.memory:MEMORY,limits.cpu:CPUS,user.sandbox.address:ADDRESS,user.sandbox.source:FOLDER"
  ;;
image) import_image ;;
-h | --help | help)
  usage
  ;;
*)
  usage >&2
  exit 64
  ;;
esac
