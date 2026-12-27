#!/usr/bin/env bash
# Deterministic Git state helper for the review-loop skill.
# Each subcommand stores state in the run folder and prints key=value lines.
#
#   review-loop.sh init [base-ref]
#   review-loop.sh snapshot <run> <label>
#   review-loop.sh diff <run> <from-label> <to-label>
#   review-loop.sh guard <run> <label>
#   review-loop.sh scratch-clone <run> <name> [label]
#   review-loop.sh cleanup-scratch <run>
set -euo pipefail

runs_root=${REVIEW_LOOP_RUNS:-${XDG_STATE_HOME:-$HOME/.local/state}/review-loop}

die() {
	echo "review-loop: $*" >&2
	exit 1
}

emit() {
	printf '%s=%s\n' "$1" "$2" | tee -a "$run/state"
}

state() {
	sed -n "s/^$1=//p" "$run/state" | tail -n 1
}

validate_label() {
	[[ ${1:-} =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid label '${1:-}'"
}

load_run() {
	[ -n "${1:-}" ] || die "missing run folder"
	run=$(realpath -e -- "$1") || die "no run folder '$1'"
	local root_real
	root_real=$(realpath -m -- "$runs_root")
	[ "$(dirname -- "$run")" = "$root_real" ] || die "refusing run folder '$1' outside $runs_root"
	[ -f "$run/state" ] || die "no state in '$run'"
	top=$(state top)
	cd "$top"
}

default_base_ref() {
	local name=""
	name=$(git symbolic-ref -q --short refs/remotes/origin/HEAD) && name=${name#origin/}
	if [ -z "$name" ]; then
		for name in main master ""; do
			git rev-parse -q --verify "$name^{commit}" >/dev/null && break
			git rev-parse -q --verify "origin/$name^{commit}" >/dev/null && break
		done
	fi
	[ -n "$name" ] || die "cannot find the default branch"
	if git rev-parse -q --verify "origin/$name^{commit}" >/dev/null; then
		echo "origin/$name"
	else
		echo "$name"
	fi
}

# Creates an unreferenced commit object representing the full working tree
# (staged, unstaged, deleted, untracked, assume-unchanged, skip-worktree)
# without touching HEAD or the real index.
snapshot_commit() {
	local dirty index="$run/snapshot.index" tag path real_index line nested="" tree
	# shellcheck disable=SC2016 # git submodule foreach expands this script.
	dirty=$(git submodule foreach --quiet --recursive 'test -z "$(git status --porcelain)" || echo "$displaypath"')
	[ -z "$dirty" ] || die "dirty submodules, commit or stash their changes first: $dirty"
	rm -f -- "$index"
	real_index=$(git rev-parse --git-path index)
	# -p keeps the index mtime, so git still rehashes racily clean entries.
	if [ -f "$real_index" ]; then
		cp -p -- "$real_index" "$index"
	fi
	git ls-files -v -z | while IFS= read -r -d '' line; do
		tag=${line%% *} path=${line#* }
		if [[ $tag == [a-z] ]]; then
			GIT_INDEX_FILE=$index git update-index --no-assume-unchanged -- "$path"
		fi
		if [[ $tag == [Ss] ]] && { [ -e "$path" ] || [ -L "$path" ]; }; then
			GIT_INDEX_FILE=$index git update-index --no-skip-worktree -- "$path"
		fi
	done
	GIT_INDEX_FILE=$index git add -A --sparse || { rm -f -- "$index"; die "git add -A failed; cannot snapshot working tree"; }
	while IFS= read -r -d '' line; do
		[[ $line == 160000\ * ]] || continue
		path=${line#*$'\t'}
		git config -f .gitmodules --get-regexp '^submodule\..*\.path$' 2>/dev/null | cut -d ' ' -f 2- | grep -Fxq -- "$path" || nested+=" $path"
	done < <(GIT_INDEX_FILE=$index git ls-files -s -z)
	if [ -n "$nested" ]; then
		rm -f -- "$index"
		die "nested repositories that are not submodules, the snapshot cannot include their files:$nested"
	fi
	tree=$(GIT_INDEX_FILE=$index git write-tree)
	rm -f -- "$index"
	git -c commit.gpgsign=false -c user.name=review-loop -c user.email=review-loop@localhost \
		commit-tree "$tree" -p HEAD -m review-loop-snapshot
}

# Fingerprint of the working tree, index, HEAD, refs, stash, and local config for read-only guards.
fingerprint() {
	git symbolic-ref -q HEAD || echo detached
	git rev-parse HEAD
	git ls-files --stage -v
	git ls-files -f
	git for-each-ref --format='%(objectname) %(refname)'
	git reflog show --format=%H refs/stash -- 2>/dev/null || true
	git config --list --includes --show-scope | grep -E '^(local|worktree)\b' || true
	local files="$run/fingerprint.files"
	git ls-files -z --cached --others --exclude-standard | sort -zu >"$files"
	xargs -0 -r stat -c '%a %F %s %n' -- <"$files" 2>&1 || true
	{
		while IFS= read -r -d '' path; do
			if [ -L "$path" ]; then
				printf 'link %s -> %s\n' "$path" "$(readlink -- "$path")" >&3
			elif [ -f "$path" ] && [ -r "$path" ]; then
				printf '%s\0' "$path"
			fi
		done <"$files" | xargs -0 -r sha1sum --
	} 3>&1
	rm -f -- "$files"
}

write_diff() {
	local from=$1 to=$2 out=$3
	git --no-pager diff --no-ext-diff --no-textconv --no-color --binary "$from" "$to" >"$out"
}

cmd_init() {
	local base_ref=${1:-} top repo base head patch size
	top=$(git rev-parse --show-toplevel) || die "not in a git repository"
	cd "$top"
	[ "$(git rev-parse --is-shallow-repository)" = false ] || die "shallow repository; run 'git fetch --unshallow' first"
	if [ -z "$base_ref" ]; then
		base_ref=$(default_base_ref)
	fi
	base=$(git merge-base "$base_ref" HEAD) || die "cannot compute merge-base with '$base_ref'"
	repo=$(basename -- "$top")
	mkdir -p "$runs_root"
	run=$(mktemp -d "$runs_root/${repo//[^A-Za-z0-9._-]/_}.XXXXXX")
	: >"$run/state"
	trap 'rm -rf -- "$run"' EXIT
	head=$(snapshot_commit)
	patch="$run/r1-pre-branch.patch"
	write_diff "$base" "$head" "$patch"
	[ -s "$patch" ] || die "no changes between $base ($base_ref) and working tree"
	fingerprint >"$run/r1-pre.guard"
	size=$(git --no-pager diff --no-ext-diff --shortstat "$base" "$head")
	trap - EXIT
	emit run "$run"
	emit top "$top"
	emit base_ref "$base_ref"
	emit base "$base"
	emit latest_label "r1-pre"
	emit snap_r1-pre "$head"
	emit diff "$patch"
	emit size "$size"
}

cmd_snapshot() {
	load_run "${1:-}"
	local label=${2:-} base head patch size
	validate_label "$label"
	base=$(state base)
	head=$(snapshot_commit)
	patch="$run/${label}-branch.patch"
	write_diff "$base" "$head" "$patch"
	fingerprint >"$run/${label}.guard"
	size=$(git --no-pager diff --no-ext-diff --shortstat "$base" "$head")
	emit latest_label "$label"
	emit "snap_${label}" "$head"
	printf 'label=%s\nhead=%s\ndiff=%s\nsize=%s\n' "$label" "$head" "$patch" "$size"
}

cmd_diff() {
	load_run "${1:-}"
	local from_label=${2:-} to_label=${3:-} from_sha to_sha patch size
	validate_label "$from_label"
	validate_label "$to_label"
	from_sha=$(state "snap_${from_label}")
	to_sha=$(state "snap_${to_label}")
	[ -n "$from_sha" ] || die "unknown snapshot label '$from_label'"
	[ -n "$to_sha" ] || die "unknown snapshot label '$to_label'"
	patch="$run/${from_label}-to-${to_label}.patch"
	write_diff "$from_sha" "$to_sha" "$patch"
	size=$(git --no-pager diff --no-ext-diff --shortstat "$from_sha" "$to_sha")
	printf 'diff=%s\nsize=%s\n' "$patch" "$size"
}

cmd_guard() {
	load_run "${1:-}"
	local label=${2:-}
	validate_label "$label"
	[ -f "$run/${label}.guard" ] || die "no guard record for label '$label'"
	fingerprint >"$run/${label}.after.guard"
	if diff -u -- "$run/${label}.guard" "$run/${label}.after.guard"; then
		rm -f -- "$run/${label}.after.guard"
		echo unchanged
	else
		rm -f -- "$run/${label}.after.guard"
		exit 3
	fi
}

cmd_scratch_clone() {
	load_run "${1:-}"
	local name=${2:-} label=${3:-} sha clone
	validate_label "$name"
	if [ -z "$label" ]; then
		label=$(state latest_label)
	fi
	validate_label "$label"
	sha=$(state "snap_${label}")
	[ -n "$sha" ] || die "unknown snapshot label '$label'"
	mkdir -p "$run/scratch"
	clone="$run/scratch/$name"
	[ ! -e "$clone" ] || die "scratch clone '$name' already exists"
	git clone -q --shared --no-checkout -- "$top" "$clone"
	git -C "$clone" remote remove origin
	git -C "$clone" checkout -q --detach "$sha"
	printf 'clone=%s\nhead=%s\n' "$clone" "$sha"
}

cmd_cleanup_scratch() {
	load_run "${1:-}"
	if [ -d "$run/scratch" ]; then
		chmod -R u+rwX -- "$run/scratch"
		rm -rf -- "$run/scratch"
	fi
	echo "removed $run/scratch"
}

sub=${1:-}
shift || true
case $sub in
init) cmd_init "$@" ;;
snapshot) cmd_snapshot "$@" ;;
diff) cmd_diff "$@" ;;
guard) cmd_guard "$@" ;;
scratch-clone) cmd_scratch_clone "$@" ;;
cleanup-scratch) cmd_cleanup_scratch "$@" ;;
*) die "usage: review-loop.sh init|snapshot|diff|guard|scratch-clone|cleanup-scratch ..." ;;
esac
