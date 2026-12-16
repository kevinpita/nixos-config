# omp configuration

This folder owns the oh-my-pi (omp) harness configuration. `modules/omp.nix` selects the omp package, wraps it with fixed settings, and installs these files into `~/.omp/agent/`. Global instructions and skills do not depend on omp, so they belong in [`agents/`](../agents/README.md).

## What belongs here

| Path | Change it for |
| --- | --- |
| `AGENTS.md` | omp-only instructions appended to `~/.omp/agent/AGENTS.md` after `agents/AGENTS.md`. |
| `config.yml` | omp settings shared by all hosts. `~/.omp/agent/config.yml` links to this file, so settings changes in omp edit it in place. Commit and pull to share them. |
| `extensions/` | omp extensions installed into `~/.omp/agent/extensions`. See [Extensions](#extensions). |
| `commands/` | File-based slash commands installed into `~/.omp/agent/commands`. See [Commands](#commands). |
| `patches/` | Source patches that `modules/omp.nix` applies to the omp package. See [Configuration or package?](#configuration-or-package). |
| `plannotator/` | The npm dependency pins of the [Plannotator](#plannotator) extension. |
| `WATCHDOG.yml` | The advisor roster: each advisor's name, model, effort, and default on/off state. `~/.omp/agent/WATCHDOG.yml` links to this file, so `/advisor configure` at user scope edits it in place. |
| `natives.json` | The version and hash of upstream's prebuilt native addon. `omp-pin-release` writes it. Do not edit it by hand. |

## Extensions

| File | What it adds |
| --- | --- |
| `branch-ref.ts` | `##name` in the prompt: a fuzzy list of the local and remote git branches that inserts "branch `name`" so the model reads it as a branch. It is off in drafts that omp runs as shell or Python code. |
| `model-preset.ts` | [`/preset`](#model-presets), a model preset switch for one session. |
| `k8s-status.ts` | The kubectl context and namespace in the omp status line. It reads the files in `KUBECONFIG`, so it follows `kubie ctx` and `kubie ns`. |
| `emphasis/` | [Reply emphasis](#reply-emphasis): pills, label icons, and colored bold text. |

## Commands

omp loads only the `*.md` files in `commands/` as commands.

| File | Command |
| --- | --- |
| `eval.md` | [`/eval`](#model-and-skill-evals), a guided command to create test cases and compare models or skill versions. |
| `pre-pr.md` | `/pre-pr`, an adversarial review of a branch, a PR, a commit, or a range. |
| `review-loop.md` | `/review-loop`, runs the `review-loop` skill for automated multi-model Orca review and fix passes. |
| `impeccable.md` | `/impeccable`, the name that the `impeccable` skill uses for itself. |
| `explainer-video.md` | [`/explainer-video`](#explainer-video) for narrated Manim videos. |
| `tldr.md` | `/tldr`, a 2- or 3-sentence version of the last answer. Its `side: true` frontmatter makes it a `/btw` side question, so it stays off the transcript and can run while a turn streams. |
| `ask.md` | `/ask <question>`, an answer in the transcript with read-only research and no change. |

`/pre-pr` reviews the current branch with its working tree, or a PR, a branch, a commit, or a range. The models you tag with `^` try to break the change in their own clones, and only findings that a rerun proves go into the report. `pre-pr.sh` does its git steps (snapshot, clones, guard, cleanup). Test it with `bash omp/commands/pre-pr.test.sh`.

## Model and skill evals

1. Run `/eval create` in the project where you want to keep the cases. Describe a task and what counts as success. OMP drafts the inputs and checks. Approve them to save `.omp/evals/<name>/evals.json`.
1. Run `/eval <name>` and select one or more models. To skip the picker, use explicit selectors, for example `/eval review ^openai-codex/gpt-6.3-astra:high --trials 2`.
1. Check the models, versions, and number of trials before you approve the run. Each model receives the same cases in a fresh working directory. Use only trusted tasks and fixtures. The working directory is not a sandbox.
1. Open the `report.md` path in the reply. Compare results for the same task and check the cited evidence. Trial files, transcripts, and the approved suite snapshot stay under `$XDG_STATE_HOME/omp/evals/` (default `~/.local/state/omp/evals/`).

The command follows Anthropic's [Skill Creator](https://github.com/anthropics/skills/tree/main/skills/skill-creator) baseline comparison. OMP uses its own manifest with named instruction versions and inline text fixtures. A version can be empty to measure the model without skill instructions. This tests task performance with the supplied instructions, not whether OMP selects a skill from its description.

`not run` means the worker did not start. `failed` means it started but did not finish successfully. A dated Claude snapshot can count for its matching public model name. If Anthropic returns an internal identifier with no confirmed public mapping, the report keeps the answer and its grades under `unverified`, outside the model's score. A different public model is a `mismatch` and receives no credit.

Test the command and runner with `python3 omp/commands/evals/test_workflow.py`. It uses the installed OMP and a local test provider. It does not need model credentials.

## Explainer video

Build the offline media runtime once from this repository root:

```sh
mkdir -p "$HOME/.cache/omp/explainer-video"
nix build .#explainer-video-env --out-link "$HOME/.cache/omp/explainer-video/runtime"
```

Deploy the command and skill with `just switch`, then restart omp. In the directory where the output should go, run `/explainer-video Estimar pi con puntos in Spanish from Spain`. The command writes the checked MP4 to `videos/`. The [explainer skill](../agents/skills/explainer-video/SKILL.md) owns the storyboard format, render steps, and job files. The package in `packages/explainer-video/` owns the tools and voice pins. The build can fetch dependencies. The runtime runs the media tools without network access.

Render jobs wait when all local slots are in use. The final H.264 encode uses VA-API when available and falls back to CPU encoding. Manim still draws scenes with Cairo.

To run the audio and mux fixtures from this repository:

```sh
"$HOME/.cache/omp/explainer-video/runtime/bin/explainer-video-env" \
	python3 -B agents/skills/explainer-video/test-video.py
```

## Theme

`config.yml` selects the theme `desktop`. `modules/_desktop-themes.nix` makes it from the upstream `titanium` theme with the colors of a desktop theme in `themes/`, so other upstream changes still arrive. Answer text is brighter than thinking text. On desktop hosts, `~/.omp/agent/themes/desktop.json` links to the theme that `theme-set` selects, or to catppuccin-mocha before the first selection, and omp loads it again on each switch. Other hosts show catppuccin-mocha.

## Reply emphasis

`extensions/emphasis/` is a self-contained, display-only OMP package adapted from pi-emphasis. It owns pills, label icons, and colored bold text without adding prompt instructions. The native assistant text hook uses its renderer. Stored messages and exports keep the original Markdown.

See its [package documentation](extensions/emphasis/README.md) for controls, ownership, and focused checks.

## Model routing

`config.yml` owns the default model assignments and reasoning effort. The `task` role selects the model for generic task workers. `task.agentModelOverrides` assigns models to bundled specialists without copying their prompts.

There are no custom worker agents. To run a worker on a model, tag the model with `^provider/model` in the prompt. Add `:level` to pin its initial reasoning level, for example `^anthropic/claude-opus-5-5:high`. A tag without a level keeps the level that omp uses without one. Upstream omp supports the suffix and its completion: type `^opus:` before accepting a model completion to list matching models and their supported levels.

A tagged worker has no fallback model for provider errors, such as capacity or rate limits. It retries its own model and then fails with an error that names that model. The main session has no fallback either. `modules/omp.nix` fixes this with an empty `retry.fallbackChains.default`, which a runtime settings edit cannot change. The chains of the named roles, such as `task` and `advisor`, stay in `config.yml`. One path stays open: when the tagged model has no usable login at spawn time, omp starts the worker on the main session's model and reports no error.

`task.enableEffort` is `false`, so a caller cannot set `effort` per spawn. The `effort` field would map `lo`, `med`, and `hi` to the lowest, middle, and highest level of the model, so `hi` would run at `max`.

A session model switch does not change explicit worker assignments. Role aliases resolve at use time. An alias to `@default` can follow a session model switch, so use an explicit selector when a worker must stay on one model.

Keep providers available for manual selection when only their default routes change. Define custom providers in `modules/omp.nix`, separate from role assignments. Use the module to generate `~/.omp/agent/models.yml`. Keep API keys outside the repository.

### Model presets

`config.yml` also holds the named presets under `modelPresets`. There are two ways to switch:

- `/preset [name]` switches the current session only, and `config.yml` does not change. Without a name, it shows a list. The session records the preset, so a resumed session gets its roles back. A new session or a fork in the same omp process stays on the preset.
- `/modelpreset switch <name>` is the built-in command. It writes the roles into `config.yml`, so use it to change the default for all sessions, and commit the result.

`/preset` keeps the roles in the runtime layer that `--model` and `--smol` use. It imports omp internals that the extension API does not cover, so check it after an omp update: `omp -p -e omp/extensions/model-preset.ts "/preset <name>"` must leave `config.yml` unchanged.

## Command approval

`modules/omp.nix` generates a `bash.patterns` overlay. omp asks before a `kubectl` or `helm` command that changes a cluster and before `git push`, also when a flag comes before the verb (`git -C dir push`) or the command runs inside `bash -c`. A headless subagent cannot answer, so it gets a refusal. Change the rules there, not in `config.yml`, so a settings edit cannot remove them.

The rules are an approval policy, not containment. They do not cover `eval` or a verb that is not listed. A command that only contains the text of a listed command also asks, and so does `git -C dir stash push`.

## Plannotator

OMP loads the pinned Plannotator extension unless you pass `--no-tools` or run an eval worker. Use `/plannotator-plan-mode` to review plans in a browser. The extension also provides code review and document annotation commands. Its npm dependencies are pinned in `plannotator/package-lock.json`.

## Logins

One host can set `omp.authBroker.enable` to run `omp auth-broker serve` as a system service. That host keeps the logins in `~/.omp/agent/agent.db` and refreshes the OAuth tokens. OMP on the broker host connects over loopback. Other hosts connect through Tailscale Serve. OMP needs the broker to start on all these hosts. Run `omp auth-broker login <provider>` on the broker host to add or renew a login. All hosts read the bearer token from `~/.omp/auth-broker.token`, which sops-nix writes from `omp-auth-broker-token` in the `nixos-secrets` file `secrets/common.yaml`.

A sandbox VM that `sandbox-vm` starts is not on the tailnet and gets neither the broker address nor its token. A workstation runs `omp auth-gateway serve` for the VMs as the user service `sandbox-vm-gateway`. OMP in a VM sends its Anthropic and Codex requests to that gateway through an SSH tunnel that the workstation opens, so the VM uses the broker's logins and holds no credential. The token in the VM's `models.yml` is valid only for model requests to that gateway.

## Subscription usage

Run `omp usage` or `/usage` for the account quota and reset times. Run `omp usage --history` for quota history, `omp stats --summary` for local session statistics, and `omp usage clients` for broker-observed requests and tokens by machine. The dollar estimates are not subscription charges.

After deployment, restart OMP on each machine. Run `omp-usage-report` to see its local usage. On the broker host, the command also shows remaining capacity and recent quota changes. Open **OMP subscriptions** in Grafana for history across machines. The quota collector reads OMP quota reports and usage tables. It does not make model calls.

Quota applies to the account, not to a machine. Activity next to a quota increase shows which machines reported matching requests, not what fraction each machine consumed. An increase with no matching activity is unattributed. Other clients, missing records, and delayed provider updates can cause this. The observed percentage points per million recorded tokens describe a sample, not a conversion rate. The collector does not compare across resets or assign provider-wide counters to one of several accounts.

The collector compares samples only when it reads the usage counters within one minute of each quota sample. Cached samples still show remaining capacity, but do not establish which machines were active at the time.

Each machine collects its own OMP request traces, even when it uses the auth broker for login. The collector keeps counts by provider, model, and requested effort. It does not store prompts or replies. Use **Thinking-level host** in Grafana to filter the thinking-level panels without changing the account quota panels. Calls made before trace collection started, and calls from other clients, have no thinking-level history. If a trace omits effort or the reasoning token count, the report shows it as unknown. Reasoning tokens are part of output and do not add to the total.

### Private AI history

The `ai-history` service on `fium` stores daily token counts in SQLite. The endpoint accepts requests from the configured workstations and servers over Tailscale. Each machine reports only its own counts. The service stores the provider, client, model, date, and token categories, not prompts or replies. It treats each provider as one subscription. It cannot distinguish two accounts with the same provider.

`ai-history-sync` refreshes the local OMP index and reads offline `ccusage` reports for Claude Code, Codex, and Antigravity. It sends the retained history again after a machine reconnects. A repeat upload replaces counts instead of adding them. If a source fails, the server keeps its previous counts and the widget flags the missing source. Broker token counters do not contribute to these totals.

The broker supplies separate weekly quota samples for Claude and Codex. Unattributed points can include web and mobile use, OMP advisor calls, and background tasks that the broker did not record. They do not identify a device or establish a token count.

The [AI usage widget](../hyprland/README.md#ai-usage) reads the last 30 days from the service. In Grafana, open **Selfhosted > AI usage** to filter the same records by subscription, computer, and date. The quota panels apply to the whole subscription, even when you select one computer.

Check `systemctl status ai-history-sync` on a machine that has not synced. Check `systemctl status ai-history` on `fium` if the chart cannot load.

## Configuration or package?

Change `modules/omp.nix` for the package, wrapper settings that runtime edits must not override, or which files are installed. Change this folder for the content of those files. The `oh-my-pi` flake input provides omp. The `pstack` input pins the pstack plugin package. `modules/omp.nix` also owns the skill catalog and pstack skills that omp, Antigravity CLI, and Codex share. See [`agents/README.md`](../agents/README.md) for where each harness reads them.

The `oh-my-pi` input is a release tag, not `main`. Upstream publishes the native addon for each release on npm, and the package uses that addon, so no host compiles Rust for omp. The addon matches only the tagged source. `omp-pin-release` in [`packages/`](../packages/README.md) moves the tag in `flake.nix` and `natives.json` to the newest release together. The `update` alias and the cache host's automatic updates run it.

## Applying changes

Run `just switch` from the repository root to deploy Nix-managed changes, then restart omp to load them. Edit the source here rather than linked files under `~/.omp/agent/`.

Session history, authentication, caches, and generated artifacts are runtime data, not configuration to commit here.
