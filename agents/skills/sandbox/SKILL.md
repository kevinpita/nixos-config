---
name: sandbox
description: Run untrusted commands, scripts, or test suites in an isolated sandbox without network using sandbox-run. Use when the user asks for a sandbox or to run untrusted code in isolation.
---

# Sandbox

Use `sandbox-run` to run an untrusted command, script, or test suite without network. `sandbox-run --help` is the full reference. Read the help before you use an option that this skill does not show.

Run `sandbox-run --target DIR -- COMMAND`. The command gets no network and an empty environment. It sees `DIR` read-only at `/target`, and it can write only in `/scratch`, which is gone when the command ends. Print the results to stdout. Set limits with the `SANDBOX_*` variables from `sandbox-run --help`. The help also shows the Go test command.
