# System configuration

This is where NixOS and Home Manager settings are connected to machines. Change this folder when a feature needs packages, services, permissions, generated settings, or a different set of hosts. Application source and writable desktop preferences belong in their own top-level folders.

## How the pieces fit

`import-tree` loads Nix files below this directory as flake modules. Each named entry in `flake.modules.nixos` is an **aspect**. An aspect can be a feature, a role, or a host. Several files can contribute to the same aspect without importing each other.

- `hosts/<hostname>.nix` selects a machine's hardware files, roles, and additional features. Put a machine-only exception here rather than changing a shared default.
- `roles/` groups features. `desktop` includes `workstation` plus Hyprland. `server` provides the shared server environment. `ephemeral` is for a host that lives for one task, such as a sandbox VM. Add an aspect to a role when every machine with that role should receive it. Each role adds its name to `host.roles`, and `hostsWithRole "<role>"` returns the matching host names. Use it instead of listing hosts by hand.
- `base` is on every machine. Its `cli` aspect is the command-line environment: the shell, the tools, the editors, and the agent clients. Secrets, tailnet access, boot, and hardware settings go in `base` itself, not in `cli`, because `ephemeral` imports `cli` without `base`.
- Feature files define the settings themselves. Extend the existing aspect when the behavior belongs to it. Create a new aspect when it needs to be selected independently.

A new file is discovered automatically, but a new aspect must still be selected by a host or role. Do not add manual imports to `flake.nix`, and do not add another import just because a second file contributes to an existing aspect. Raw NixOS helper modules belong outside this directory.

## Where a change belongs

| Area | Change it for |
| --- | --- |
| `base/` | Shared accounts, secrets, boot defaults, networking, shell, and system tools |
| `dev/` | Development tools, Git, editors, and AI clients |
| `cloud/` | Cloud, cluster, and container tools |
| `net/` | Remote access and file sharing |
| `ui/` | Desktop applications and shared UI settings |
| `hyprland/` | Desktop session setup, DMS integration, plugin installation, and desktop helper services |
| `selfhosted/` | Hosted services, monitoring, alerts, dashboards, and storage integration |
| `services/` | Server deployment with Comin, the Nix binary cache, and its prebuild jobs |
| `virtualization/` | Virtual machines and system containers |
| `misc/` | Private work integration and specialized features that do not fit another category |
| `neovim.nix` | Wiring the [Neovim package](../neovim/README.md) into system and flake outputs |
| `omp.nix` | omp package, wrapper settings, and deployed files. Other aspects add opt-in omp skills and MCP servers through `omp.optInPluginDirs`. `omp --<name>` loads one for that run. |

The folder name does not decide which machines receive settings. The aspect name and its callers do. A file can define a feature or contribute directly to an existing role.

The `gaming` aspect in `ui/gaming.nix` enables Steam and installs PCSX2 on workstations. Open `Juegos PS2` for the full-screen controller interface or `PCSX2` for desktop mode. Both use the same local game library and settings.

Home Manager links the [PCSX2 patches](../pcsx2/patches/) for Juiced and Ratchet: Gladiator. It copies each [game profile](../pcsx2/gamesettings/) only if the profile is missing. You can change the settings in PCSX2 without losing them on the next switch.

## Shared wiring

`nixos-configurations.nix` discovers aspects named `hosts/<hostname>` and creates their NixOS outputs. It also owns the shared username, architecture, package overlays, and common module integration. Change it for system-wide construction rules, not individual host preferences.

`packages.nix` exposes local helpers as flake packages. Defining a package there does not install it on a host. The feature that uses it owns installation and service configuration.

Private work modules and encrypted secrets come from flake inputs. Change those repositories for their contents, then update the relevant lock entry here. For `nixos-secrets`, edit the Proton Pass vault and run `update-secrets` on a workstation. Do not put credentials in public modules.

## Applying changes

Run `nix fmt` from the repository root. `just switch` builds and activates the current host. `just check` evaluates every host with the real private inputs. Run it before a push that changes a server, because public CI uses dummy inputs and Comin deploys `main` unattended. A change to a shared aspect affects every host that imports it when that host is rebuilt. Keep existing `stateVersion` values unchanged during routine updates.

The cache host updates all flake inputs daily and when a new omp or herdr release appears:

1. The cache host updates all flake inputs on top of `main` and builds every workstation with them. The update also moves omp to its newest release, which changes the tag in `flake.nix` and the addon pin in `omp/natives.json`.
1. When every build passes, the cache host pushes a signed `chore: update flake.lock` commit to `main`. If `main` already ends with a `chore: update flake.lock` commit, it amends that commit instead of stacking consecutive update commits.
1. Comin deploys that update to the servers.

Every 2 hours the cache host checks for new omp and herdr releases. If either input changed, it runs the full update and publishes the changes together. If neither changed, it skips the full update.

On a workstation, run `git pull` and `just switch` to get the update. Every host downloads from the cache host, so a server also gets what the cache host built for the workstations, for example omp. Packages download from the cache only when their build inputs match what the cache host built, so local module changes that are not on `main` can still build locally, for example a change to the omp wrapper in `omp.nix`.

Run `update-git` for an immediate update. Inputs that moved since the last cache host run build locally. After you push that commit, the cache host builds the new `main` for the other workstations within about 10 minutes.

The cache host's checkout always resets to the remote `main`, including after a force push.

- If `main` moves during its builds, it puts the built update on top of the new `main`.
- If the new `main` changed `flake.lock`, `flake.nix`, or `omp/natives.json`, it discards its own update.

<p align="center">
  <img src="../docs/diagrams/updates.svg" alt="The daily timer or a new omp or herdr release triggers a full flake update. The cache host builds every workstation before it pushes a signed commit. Servers deploy it with Comin, and workstations pull it. A failed build or a changed lock on main discards the update. The cache host also prebuilds new main commits every 10 minutes." width="100%">
</p>
