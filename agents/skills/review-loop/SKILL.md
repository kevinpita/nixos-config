---
name: review-loop
description: Run an automated multi-model Orca review-fix loop (Neon on AGY, Opus and Astra on OMP) combining thermo-nuclear correctness and code-quality reviews, clean-context Neon triage, and automatic Neon fixes until High and Medium findings clear. Use for "review-loop", "bucle de review", or automated multi-model review and fix passes on the current branch.
---

# Review Loop

Coordinate clean-context Orca workers in a closed loop: 3 parallel reviewers (`Neon` on AGY, `Opus` and `Astra` on OMP) -> clean-context `Neon` triage -> clean-context `Neon` fixer -> re-review until no `High` or `Medium` findings remain or a stop guard triggers.

Follow the `orchestration` skill for resolving `ORCA`, creating a Run, parallel `worker-start` (`references/parallel-start.md`), and waiting for `worker_done` wakeups without polling.

Use the directory containing this file as `SKILL_DIR`:

- Helper script: `$SKILL_DIR/scripts/review-loop.sh`
- Worker prompt templates: [references/prompts.md](references/prompts.md)

## Default Roster

| Role | Orca agent | Model | Mode |
| --- | --- | --- | --- |
| Reviewer 1 (Neon) | `antigravity` | *(default AGY Neon)* | Read-only on `current` |
| Reviewer 2 (Opus) | `omp` | `anthropic/claude-opus-5-6:high` | Read-only on `current` |
| Reviewer 3 (Astra) | `omp` | `openai-codex/gpt-6.3-astra:xhigh` | Read-only on `current` |
| Triage (Neon) | `antigravity` | *(default AGY Neon)* | Read + existing tests on `current`; scratch clone for repros |
| Fixer (Neon) | `antigravity` | *(default AGY Neon)* | Edits `current` (no commit, no push) |

Override models only when the user names different ones.

## Procedure

### 1. Initialize run and write intent

1. Run `"$SKILL_DIR/scripts/review-loop.sh" init [base-ref]` from the target repository root. Record `run`, `top`, `base`, `diff`, and `size`. Stop and report if it fails (for example, empty diff).
1. Create an Orca Run: `ORCA orchestration run-create --environment local --objective "review-loop: <branch>"`.
1. Write `<run>/intent.md` with:
   - Repository path (`top`), base SHA (`base`), and branch diff path (`diff`).
   - Exact test and lint commands for this repository (for Go repos on NixOS without `gcc`, note `CGO_ENABLED=0 go test ...` or `nix shell nixpkgs#gcc -c go test -race ...`).
   - Concise goal of the change from your conversation with the user, commit subjects, and any accepted breaking changes or intentional trade-offs.
   - Constraints: review strictly against `base` -> current state, and ignore unrelated `pre-existing-on-base` behavior.
1. Initialize loop counters in your working notes: `round = 1`, `fix_rounds = 0`, `regression_fix_attempts = 0`, `prev_accept_count = none`, `current_label = r1-pre`, `last_fix_patch = none`.

Complete when `<run>/intent.md` exists and the Orca Run is created.

### 2. Fan out 3 reviewers in parallel

Read [references/prompts.md](references/prompts.md) and write `<run>/spec-r<round>-neon.md`, `<run>/spec-r<round>-opus.md`, and `<run>/spec-r<round>-astra.md` using the Reviewer template (filling in `top`, `base`, current branch patch path `<run>/<current_label>-branch.patch`, `<run>/intent.md`, and output path `<run>/r<round>-<name>.md`).

Start all 3 reviewers in one shell command using `references/parallel-start.md` with `--environment local --worktree current`, then end your turn so Orca wakes you as each worker calls `worker_done`.

Wait until all 3 reviewers complete. Do not send per-worker progress updates while waiting.

### 3. Run clean-context Neon triage

Pass **all** findings from all 3 reviewer reports to triage without pre-filtering by raw reviewer severity. Reviewers calibrate severity inconsistently, so triage owns severity calibration.

1. Write `<run>/spec-r<round>-triage.md` from the Triage template in [references/prompts.md](references/prompts.md), supplying:
   - `<run>/intent.md` and all 3 reviewer reports (`r<round>-neon.md`, `r<round>-opus.md`, `r<round>-astra.md`).
   - `SKILL_DIR` so triage can run `"$SKILL_DIR/scripts/review-loop.sh" scratch-clone` and `cleanup-scratch` if it needs to write a repro.
   - For `round >= 2`: all prior triage reports (`r1-triage.md` .. `r<round-1>-triage.md`) so prior `DEFER` and `REJECT` calls stay closed unless materially new evidence appears, plus `<last_fix_patch>` from the previous Step 5 so triage classifies every finding's `Origin` accurately (`pre-existing-in-branch`, `pre-existing-on-base`, or `introduced-by-fix`).
1. Start one `antigravity` worker with `--worktree current` and end your turn until it calls `worker_done`.
1. Run `"$SKILL_DIR/scripts/review-loop.sh" guard "<run>" "<current_label>"`. If exit code is 3, stop and report the unexpected working-tree diff to the user.

### 4. Evaluate stop rules

Read `<run>/r<round>-triage.md` and extract:

- `accept_count`: count of `ACCEPT_FIX` (`High` + `Medium`).
- `introduced_count`: count of `ACCEPT_FIX` with `Origin: introduced-by-fix`.

Evaluate in order:

1. **Converged**: `accept_count == 0` -> stop and go to Step 6.
1. **Regression guard**: `introduced_count > 0`:
   - If `regression_fix_attempts >= 1` -> **STOP and escalate** (a second round produced a fix-induced `High`/`Medium` regression). Go to Step 6.
   - Otherwise increment `regression_fix_attempts` to `1` and continue to Step 5 (one single regression-recovery attempt).
1. **Non-convergence guard**: `round >= 2` and `prev_accept_count != none` and `accept_count >= prev_accept_count` and `introduced_count == 0` -> **STOP and escalate** (findings are not strictly decreasing). Go to Step 6.
1. **Safety ceiling**: `fix_rounds >= 4` -> **STOP and escalate** (4 fix rounds reached). Go to Step 6.
1. Otherwise set `prev_accept_count = accept_count` and proceed to Step 5.

### 5. Run clean-context Neon fixer and snapshot

1. Write `<run>/spec-r<round>-fix.md` from the Fixer template in [references/prompts.md](references/prompts.md) pointing to `<run>/intent.md` and `<run>/r<round>-triage.md`.
1. Start one `antigravity` worker with `--worktree current` and end your turn until it calls `worker_done`.
1. Increment `fix_rounds`.
1. Snapshot the updated working tree without committing:
   ```sh
   "$SKILL_DIR/scripts/review-loop.sh" snapshot "<run>" "r<round>-post"
   "$SKILL_DIR/scripts/review-loop.sh" diff "<run>" "<current_label>" "r<round>-post"
   ```
   Record the printed `diff=` path as `last_fix_patch` (`<run>/<current_label>-to-r<round>-post.patch`).
1. Set `current_label = r<round>-post`, increment `round`, and return to Step 2.

### 6. Final report

Run `"$SKILL_DIR/scripts/review-loop.sh" cleanup-scratch "<run>"` to ensure no scratch clones remain, verify the working tree is intact, and report concisely to the user:

- **Outcome**: `Converged (0 High / 0 Medium)` or `Stopped (<exact guard triggered>)`, with round count.
- **Fixes applied**: concise list per round with file paths and verification commands run.
- **Remaining / Escalated** (if stopped early): exact `ACCEPT_FIX` items with `Origin` and recommended next action.
- **Deferred (`Low` / `Nit`)**: brief one-line list so the user can pick any up manually.
- **Run folder**: link to `<run>` containing all reports and patches.
