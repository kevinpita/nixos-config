# Agent instructions and skills

This folder owns agent content that does not depend on one harness. Harness modules, such as `modules/omp.nix`, install these files into the location that each harness reads.

## What belongs here

| Path | Change it for |
| --- | --- |
| `AGENTS.md` | Global instructions for all projects. Project-specific rules belong in the relevant project's instruction file. |
| `RULES.md` | Environment facts and hard rules that every agent must follow, also a subagent. Keep it short. |
| `skills/` | Reusable task guidance and its supporting references. Extend the existing skill when it already owns the task. |
| `evals/` | Not in this repository. Eval suites live in a separate local repository, and no harness installs them. |

Harness settings and files that use harness-specific syntax belong in the folder of that harness, for example [`omp/`](../omp/README.md).

## Where the files go

| Harness | `AGENTS.md` | `RULES.md` | `skills/` |
| --- | --- | --- | --- |
| omp | `~/.omp/agent/AGENTS.md` (with `omp/AGENTS.md` appended) | `~/.omp/agent/RULES.md` | `~/.omp/agent/skills` |
| Antigravity CLI | `~/.gemini/config/AGENTS.md` | the end of `~/.gemini/config/AGENTS.md` | `~/.gemini/config/skills.json` |
| Claude Code | `~/.claude/CLAUDE.md` | the end of `~/.claude/CLAUDE.md` | `~/.claude/skills/gh-pr-artifact` only |
| Codex | `~/.codex/AGENTS.md` | the end of `~/.codex/AGENTS.md` | `~/.codex/skills/shared` |

omp gives `AGENTS.md` to the main session only. Task subagents get `RULES.md`, so a rule that a subagent must follow belongs there.

omp, Antigravity CLI, and Codex use the same catalog in [`modules/omp.nix`](../modules/omp.nix). It includes:

- The skills in this directory.
- The `forklab` and [`gh-pr-artifact`](https://github.com/github/gh-pr-artifact) skills from their CLI packages.
- The `impeccable` skill from [`pbakaus/impeccable`](https://github.com/pbakaus/impeccable) with its pinned engine binary.
- Selected skills from these repositories:
  - [`felipebasurto/unslop-ui`](https://github.com/felipebasurto/unslop-ui)
  - [`obsidianmd/obsidian-skills`](https://github.com/obsidianmd/obsidian-skills)
  - [`grafana/skills`](https://github.com/grafana/skills)
  - [`github/gh-stack`](https://github.com/github/gh-stack)
  - [`github/awesome-copilot`](https://github.com/github/awesome-copilot)
  - [`mattpocock/skills`](https://github.com/mattpocock/skills)
  - [`marekkirejczyk/skills`](https://github.com/marekkirejczyk/skills)
  - [`cursor/plugins`](https://github.com/cursor/plugins)

Flake inputs pin the remaining external skills. omp and Antigravity CLI load the pstack plugin. Codex reads its skills from `~/.codex/skills/pstack` and Orca's skills from `~/.agents/skills`.

## PR evidence

`RULES.md` tells agents to publish verification reports in the PR's **Artifacts** tab and send you the link. Enable [Pull Request Artifacts](https://docs.github.com/en/pull-requests/how-tos/review-pull-requests/adding-artifacts-to-a-pull-request) under **Feature preview** on GitHub.com. The Git module installs the extension. `packages/gh-pr-artifact/package.nix` pins the extension and the skill to the same release.

## Codex in Orca

The `codex-cli-nix` input supplies the native `.#codex` package. `nix flake update` updates it with the other inputs. To update only Codex, run `nix flake update codex-cli-nix`.

Run `codex login` on the host that runs the workspace. Codex keeps its own `config.toml`, login, and sessions on that host. In Orca, open a **Codex** chat, choose **GPT-6.3 Astra**, and select **Persistent** in the effort menu for long tasks.

## Applying changes

Run `just switch` from the repository root to deploy changes, then restart the harness to load them. Edit the source here rather than the installed files.
