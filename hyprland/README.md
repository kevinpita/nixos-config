# Desktop configuration

This folder owns the shared Hyprland behavior and DankMaterialShell (DMS) interface. Change it for key bindings, window behavior, shell preferences, and local plugin UI. Packages, system services, permissions, and installation wiring belong in `modules/hyprland/` instead.

## Where to make a change

| Path | What belongs here |
| --- | --- |
| `hyprland.lua` | Shared compositor settings, shortcuts, window rules, and workspace behavior |
| `settings.json` | DMS appearance and shell preferences, including changes saved through its UI |
| `plugin_settings.json` | Plugin preferences and enabled state |
| `plugins/` | Local DMS plugin source and UI behavior |
| `patches/` | Changes applied to packaged upstream code when a setting or local plugin cannot provide the behavior |
| `dictate-stream.cpp` | Streaming PulseAudio-to-Whisper transcription binary compiled by `modules/hyprland/dictation.nix` |
| `dictate-toggle.sh` | Dictation toggle and clipboard wrapper packaged by `modules/hyprland/dictation.nix` |

Machine-specific settings belong in `hosts/<hostname>/hyprland.lua`, not in shared rules with host-name checks. The generated Hyprland entry point loads that host file first, then this folder's `hyprland.lua`.

## Live files versus packaged code

Hyprland reads Lua directly from `~/nixos-config`. DMS settings and plugin preferences are writable links to the JSON files here. UI changes can therefore appear in `git diff`. Review them before committing, and reload the relevant desktop component when needed.

Local plugin source, helper commands, and upstream patches are installed through Nix. Editing those files does not replace the running packaged copy. Rebuild with `just switch` from the repository root and restart the relevant component if needed.

<p align="center">
  <img src="../docs/diagrams/hyprland.svg" alt="The Nix-generated Hyprland entry loads the host Lua, then the shared Lua, live from the checkout. DankMaterialShell reads settings JSON through writable links and receives plugins and patches through Nix after just switch." width="100%">
</p>

> [!IMPORTANT]
> A Nix generation rollback does not restore live Lua or JSON files. Restore their Git contents separately if you need to undo a desktop change.

## Adding or changing a plugin

Use `plugins/` for a local DMS feature. Its matching module under `modules/hyprland/` registers the plugin in `programs.nixos-hyprland.dmsPlugins` and supplies helper executables or service integration. The option links the plugin and restarts DMS when it changes. A directory here alone does not install a plugin. Keep external command dependencies in Nix rather than relying on whatever happens to be in the shell's PATH.

Use `patches/` only for changes to upstream packaged behavior. The module that applies a patch owns its build integration. Recheck a patch when updating the source it changes, because upstream changes can make it fail to apply.

Keep shared preferences in Git. Store per-user history and frequently changing runtime state outside the checkout.

## Screen sharing

Apps open the share menu through the Hyprland portal. `modules/hyprland/desktop.nix` configures the menu and adds a **Workspaces** page to it with a patch. The portal does not tell the menu whether the app asked for a window or a screen, so the menu always opens on **Windows**.

**Allow a restore token** lets the app reuse the choice. Chrome needs it, or the menu opens a second time. If the chosen window closes before the app reuses the choice, the portal shares another window of the same app without asking. Clear the checkbox when that would matter.

Run `share-test` to check what a call would receive without joining one. `share-test meet` opens the test page in the browser. `share-test slack` opens it in Electron and requests the screen the way Slack does. The page reports the received size, the image rate, and a black or missing image. It does not reproduce the servers or the video compression of Meet and Slack.

## AI usage

The **AI usage** widget adapts [Gimeno's Quickshell panel](https://github.com/GodGMN/arch-rice-dotfiles/tree/main/home/.config/quickshell) to DMS. Open the panel and use **Show in bar** to select Claude, Codex, or either Antigravity model group. Keep at least one quota selected. DMS saves the selection locally. The bar shows the weekly quota left. If a weekly percentage is missing, it shows the lowest available percentage.

The panel always shows all available accounts and model groups. The outer ring shows the week and the inner ring shows five hours. A single limit uses the outer ring. The red mark shows how much quota would remain at an even pace, measured at midnight for the week and now for five hours.

OMP and the official Antigravity CLI supply quotas and reset times. The widget shows saved resets but cannot apply them or switch accounts.

The 30-day chart reads [private AI history](../omp/README.md#private-ai-history) across computers. Each bar covers one calendar day. Select a subscription or computer to filter the chart. Hover over a day for the breakdown or select it to keep it in view. Switch from **Cache included** to **Input + output only** to exclude cache reads, cache writes, and tokens without a reported category.

**7-day quota used** shows the last weekly quota sample for each day, not the tokens used that day. Unattributed points are quota increases without an identified computer in the broker records. These can include OMP advisors and background tasks.

## Usage log

`hyprland.lua` appends one JSON line to `~/nixos-config-log/<hostname>.jsonl` for each bind press, window open, and workspace switch. The log stays on the machine and records window classes, never titles or typed text. Use it to find unused binds and apps that deserve one. A window open does not record how the app was launched, so compare bind and window counts as clues only.
