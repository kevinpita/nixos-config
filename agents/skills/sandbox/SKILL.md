---
name: sandbox
description: Create, use, and remove isolated sandboxes with sandbox-vm (a VM for an agent or a long task) or sandbox-run (one command without network). Use when the user asks for a sandbox or a sandbox VM, or to run untrusted code in isolation.
---

# Sandbox

Two tools exist. `sandbox-vm --help` and `sandbox-run --help` are the full reference. Read the help before you use an option that this skill does not show.

| Request | Tool |
|---|---|
| "create a sandbox", a VM, a place where an agent works alone, a task that needs the internet or many commands | `sandbox-vm` |
| Run one untrusted command, script, or test suite without network | `sandbox-run` |

If the request fits both, use `sandbox-vm`.

## sandbox-vm

1. **Check the host.** Run `command -v sandbox-vm`. If it is missing, this host does not import the `incus` aspect. Tell the user that `modules/hosts/<hostname>.nix` must import `config.flake.modules.nixos.incus`, as `t14g6.nix` does, and stop. Do not make that change unless the user asks.
1. **Start the VM.** Run `sandbox-vm up [DIR]` for the git repository of the request (default: the current directory). Add `--name`, `--mem`, `--cpu`, or `--with` only when the user asks for them or when `up` rejects the default:
   - `--name`: the name must be lowercase letters, digits, and hyphens. Repository directory names with dots or uppercase letters need it.
   - `--with PATH`: adds an untracked file. Pass only files that the user names and that hold no credential. The VM is on the internet, so a key, a token, or a `.env` file can leak from it.
   - `--mem`, `--cpu`, and `--with` work only when `up` creates the VM. For a VM that exists, run `up` without them. To change them, the VM must be removed and created again (see step 6).
   - The first `up` on a host builds the guest image and takes some minutes. Use a long timeout.
1. **Report access.** Give the user the `ssh`, `herdr --remote`, and `git fetch` lines that `up` prints. The copy of the repository is in `~/work/NAME` in the VM.
1. **Run work in the VM** when the user asks you to: `ssh sbx-NAME 'cd ~/work/NAME && COMMAND'`. The user has passwordless sudo in the VM. An interactive agent in the VM runs through `herdr --remote sbx-NAME`.
1. **Get the work back.** `git fetch` copies only commits. Commit in the VM first. The guest shows the uncommitted host changes from `up` and the `--with` files as uncommitted too, so stage only the changes made in the VM:
   ```sh
   ssh sbx-NAME 'cd ~/work/NAME && git status --short && git diff'
   ssh sbx-NAME 'cd ~/work/NAME && git add -- PATHS && git commit -m "WORK SUMMARY"'
   git -C REPO fetch sbx-NAME:work/NAME '+refs/heads/*:refs/remotes/sbx-NAME/*'
   ```
   If a file has both host changes and VM changes, ask the user which hunks to commit. Merge or cherry-pick the fetched branch only when the user asks.
1. **Stop or remove.** `sandbox-vm down NAME` stops the VM and keeps its disk. `sandbox-vm rm NAME` deletes the VM and all work in it that you did not fetch. Ask the user before `rm`, and say what you did not fetch.

After a change to `modules/hosts/sandbox.nix` or the `ephemeral` role, run `sandbox-vm image`. Only new VMs use the new image.

## sandbox-run

Run `sandbox-run --target DIR -- COMMAND`. The command gets no network and an empty environment. It sees `DIR` read-only at `/target`, and it can write only in `/scratch`, which is gone when the command ends. Print the results to stdout. Set limits with the `SANDBOX_*` variables from `sandbox-run --help`. The help also shows the Go test command.
