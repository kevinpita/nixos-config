#!/usr/bin/env bash
# Tests review-loop.sh against scratch repositories.
# Run: bash agents/skills/review-loop/scripts/review-loop.test.sh
set -euo pipefail
export LC_ALL=C GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

script=$(realpath -- "$(dirname -- "$0")/review-loop.sh")
scratch=$(mktemp -d)
export REVIEW_LOOP_RUNS="$scratch/runs"
cleanup() {
	chmod -R u+rwX -- "$scratch" 2>/dev/null || true
	rm -rf -- "$scratch"
}
trap cleanup EXIT
failures=0

check() { # check <name> <expected> <actual>
	if [ "$2" = "$3" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1: expected [$2], got [$3]"
		failures=$((failures + 1))
	fi
}

val() { sed -n "s/^$1=//p" <<<"$2" | head -n 1; }

new_repo() {
	local d="$scratch/$1 repo" o="$scratch/$1-origin.git"
	git init -q --bare -b main "$o"
	git init -q -b main "$d"
	(
		cd "$d"
		echo base >tracked.txt
		git add -A
		git commit -qm init
		git remote add origin "$o"
		git push -q origin main
		git fetch -q origin
		git remote set-head origin main
		git switch -qc feature
		# User diff.external must not break generated patches.
		git config diff.external 'echo not-a-patch'
	)
	echo "$d"
}

# --- init with committed + uncommitted + untracked changes ---
d=$(new_repo basic)
(
	cd "$d"
	echo committed >tracked.txt
	git add tracked.txt
	git commit -qm "feat: commit change"
	echo unstaged >>tracked.txt
	echo brandnew >untracked.txt
)
index_before=$(sha1sum <"$d/.git/index")
out=$(cd "$d" && "$script" init)
run=$(val run "$out")
diff_path=$(val diff "$out")
check "init leaves real index untouched" "$index_before" "$(sha1sum <"$d/.git/index")"
check "init generates git patch" "diff --git" "$(head -c 10 "$diff_path")"
check "patch includes untracked file" "yes" "$(grep -q 'brandnew' "$diff_path" && echo yes || echo no)"
check "guard passes when untouched" "unchanged" "$("$script" guard "$run" r1-pre)"

# --- scratch clone isolation ---
clone_out=$("$script" scratch-clone "$run" r1-triage)
clone=$(val clone "$clone_out")
check "scratch clone has no remote" "" "$(git -C "$clone" remote)"
check "scratch clone contains untracked snapshot content" "brandnew" "$(cat "$clone/untracked.txt")"
(cd "$clone" && echo repro >repro_test.go && git add -A && git commit -qm repro)
check "writes inside scratch clone leave main checkout guard unchanged" "unchanged" "$("$script" guard "$run" r1-pre)"
"$script" cleanup-scratch "$run" >/dev/null
check "cleanup-scratch removes scratch dir" "no" "$([ -d "$run/scratch" ] && echo yes || echo no)"
check "cleanup-scratch preserves run patch" "yes" "$([ -f "$diff_path" ] && echo yes || echo no)"

# --- fix without commit: snapshot + diff + guard detects edit ---
echo "fixed line" >>"$d/tracked.txt"
"$script" guard "$run" r1-pre >/dev/null 2>&1 && status=0 || status=$?
check "guard exits 3 when working tree edited" 3 "$status"

snap_out=$("$script" snapshot "$run" r1-post)
diff_out=$("$script" diff "$run" r1-pre r1-post)
fix_patch=$(val diff "$diff_out")
check "r1-pre to r1-post diff captures uncommitted fix" "yes" "$(grep -q '+fixed line' "$fix_patch" && echo yes || echo no)"
check "r1-post guard passes after snapshot" "unchanged" "$("$script" guard "$run" r1-post)"

# --- init refuses empty diff ---
clean_repo=$(new_repo empty)
(cd "$clean_repo" && "$script" init >/dev/null 2>&1) && status=0 || status=$?
check "init fails on empty diff" 1 "$status"

# --- init supports explicit base ref ---
base_repo=$(new_repo custombase)
(
	cd "$base_repo"
	git switch -qc base-branch
	echo v1 >f.txt
	git add f.txt
	git commit -qm v1
	git switch -qc tip-branch
	echo v2 >f.txt
	git add f.txt
	git commit -qm v2
)
out2=$(cd "$base_repo" && "$script" init base-branch)
check "init respects explicit base ref" "base-branch" "$(val base_ref "$out2")"

if [ "$failures" -gt 0 ]; then
	echo "$failures failure(s)"
	exit 1
fi
echo "all review-loop.sh tests passed"
