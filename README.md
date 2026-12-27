# NixOS configuration

[Hosts](#hosts) • [Structure](#structure) • [Usage](#usage) • [Herdr mods](#herdr-mods) • [Documentation](#documentation)

My NixOS desktops, servers, and development environment. Built on [nixos-unstable](https://github.com/NixOS/nixpkgs), [Home Manager](https://github.com/nix-community/home-manager), and [flake-parts](https://flake.parts/).

Desktops use Hyprland and DankMaterialShell. The repo also contains Neovim configuration, omp settings and skills, container tools, and self-hosted services.

> [!NOTE]
> This is a personal configuration, not a starter template. It targets `x86_64-linux`, uses the account `kevin`, and depends on private secrets and work configuration. Desktop settings expect a checkout at `~/nixos-config`.

## Hosts

| Host | Purpose |
| --- | --- |
| [`amdep`](modules/hosts/amdep.nix) | Hyprland desktop, dual-boot with Windows |
| [`t14g6`](modules/hosts/t14g6.nix) | ThinkPad T14 Gen 6 AMD, Hyprland desktop |
| [`fium`](modules/hosts/fium.nix) | Self-hosted services, storage, and k3s |
| [`minidesk`](modules/hosts/minidesk.nix) | Development, work server, and the Nix binary cache |
| [`microg8`](modules/hosts/microg8.nix) | Server with Btrfs storage |
| [`installer`](modules/hosts/installer.nix) | Minimal installation ISO |
| [`sandbox`](modules/hosts/sandbox.nix) | Guest image of the isolated VMs that [`sandbox-vm`](modules/virtualization/sandbox-vm.nix) starts |

## Structure

[import-tree](https://github.com/vic/import-tree) loads the files under `modules/`. Features are named NixOS modules called **aspects**. Roles group aspects, and host entry points select the roles and features each machine needs.

<p align="center">
  <img src="docs/diagrams/hosts.svg" alt="Host composition: base feeds the desktop and server role lines. The desktop line passes workstation and desktop and ends at amdep and t14g6. The server line passes server and kubernetes-server and ends at fium, with branches to minidesk and microg8. Feature aspects join at workstation, desktop, and fium." width="100%">
</p>

Network and service topology diagrams are generated from the NixOS configuration by [`modules/topology.nix`](modules/topology.nix) ([main view](docs/diagrams/topology-main.svg), [network view](docs/diagrams/topology-network.svg)). Run `just topology` to refresh them.

Hosts can also import individual features, such as `development` on `minidesk`. The `cli` aspect holds the shared command-line environment imported by both `base` and `ephemeral` (so ephemeral sandbox VMs get the CLI without secrets or tailnet access). `installer` and `sandbox` are standalone image hosts that do not import `base`.

| Path | Contents |
| --- | --- |
| [`flake.nix`](flake.nix) | Inputs and module loading |
| [`modules/nixos-configurations.nix`](modules/nixos-configurations.nix) | Host discovery and shared package set |
| [`modules/hosts/`](modules/hosts/) | Host entry points |
| [`modules/roles/`](modules/roles/) | Desktop, workstation, server, Kubernetes server, and ephemeral roles |
| [`modules/`](modules/) | Feature settings grouped by area |
| [`hosts/`](hosts/) | Hardware, disk layouts, and host-specific desktop files |
| [`hyprland/`](hyprland/) | Desktop configuration, DMS settings, plugins, and patches |
| [`themes/`](themes/) | Desktop theme palettes and wallpapers |
| [`neovim/`](neovim/) | Neovim Lua configuration and Nix wrapper |
| [`herdr/`](herdr/) | herdr settings, linked writable into `~/.config/herdr` |
| [`orca/`](orca/) | Orca release pins and preferences shared separately by workstations and servers |
| [`orca-slicer/`](orca-slicer/) | Orca Slicer printer, process, and filament presets, linked writable into its configuration |
| [`pcsx2/`](pcsx2/) | PCSX2 patches and per-game settings profiles |
| [`sublime-text/`](sublime-text/) | Sublime Text user settings, linked writable into its configuration |
| [`exrpd/`](exrpd/) | `exrpd` network release pins (`mainnet`, `testnet`, `devnet`) |
| [`agents/`](agents/) | Harness-independent agent instructions and skills |
| [`agy/`](agy/) | Antigravity CLI settings, linked writable into `~/.gemini/antigravity-cli` |
| [`omp/`](omp/) | omp settings, extensions, and commands |
| [`packages/`](packages/) | Local helper packages |
| [`lib/`](lib/) | Shared Nix helpers |
| [`scripts/`](scripts/) | Maintenance scripts that `just` runs |
| [`justfile`](justfile) | Build, activation, and maintenance recipes |
| [`treefmt.nix`](treefmt.nix) | Formatters that `nix fmt` and the formatting check run |
| [`ci-dummy-input/`](ci-dummy-input/) | Stand-in for the private inputs in public CI |
| [`docs/`](docs/) | Documentation diagrams |

## Usage

```bash
just switch                  # build and activate the current host
just boot                    # build and select the configuration for the next boot
just check                   # evaluate every host and run the flake checks
just pins                    # compare manual pins with locked nixpkgs and upstream
just topology                # render nix-topology diagrams into docs/diagrams/
nix fmt                      # format the repository
nix build .#installer-iso    # build the installation ISO
sandbox-vm up                # start an isolated VM for the repository in this directory (on workstations importing incus)
```

`just pins` reads `flake.lock` without local overlays. `drop` means nixpkgs has caught up. Check that the package provides the features you need before removing the pin. `review` flags local integration work. `update` means the upstream version or revision differs. `unknown` means a lookup failed and the command exits with an error.

Servers deploy `main` automatically with [Comin](modules/services/comin.nix). The cache host updates the flake inputs daily and pushes the lock only when every workstation and server builds. See [Applying changes](modules/README.md#applying-changes).

## Orca ADE

Workstations run Orca Desktop and keep local workspaces as the default. Servers run headless Orca as a user service. Remote projects, tools, agent sign-ins, and sessions stay on the server.

Nix installs Orca's bundled agent skills on both roles. On workstations, Nix also registers the CLI in `~/.local/bin`, so Orca does not ask to install the CLI and skills. Use `orca-ide` for the CLI and the application menu to open Orca Desktop.

[`orca/settings.json`](orca/settings.json) holds the Orca Desktop `settings` and `ui` preferences shared by workstations. Orca Desktop keeps the file and its stored preferences in sync while it runs. A file edit or `git pull` takes effect without a NixOS switch. Account IDs, caches, migration flags, and temporary UI state such as panel widths and the selected host stay local. Orca does not write to the file while it contains invalid JSON.

[`orca/server-settings.json`](orca/server-settings.json) holds portable Orca server preferences, such as agent defaults and workspace rules. Each server applies the file at the next start of `orca-server.service` after deployment. A failed import appears in the service journal and leaves Orca running. Each server keeps its own credentials, pairings, projects, and sessions.

Run `orca-settings diff` to compare the live configuration with the file for the machine's role. Run `orca-settings capture` to update that file in the local NixOS configuration checkout and commit it if it changed. On Minidesk, run `orca-settings capture` after changing the settings in its running Orca service. Server edits do not go back to the file automatically.

Workstations pair with the server role over Tailscale SSH. Pairing needs unattended SSH as the same user and tailnet access to TCP 6768. Check the `orca-link-servers` user service on the workstation if a server does not appear under **Remote Orca Servers**.

For direct mobile pairing, connect the phone to Tailscale. In Orca Desktop, select the workstation's Tailscale IPv4 address in the **LAN** pairing flow. The Orca firewall rule applies only to the Tailscale interface.

## Herdr mods

Workstations install [herdr-lazygit](https://github.com/kevinpita/herdr-lazygit) as a pinned Herdr desktop mod. A user service merges its shortcut into Herdr's writable key file after Herdr creates it and when it changes. Other bindings stay user-managed.

Workstations also install [herdr-app-hoverfocus](https://github.com/monorkin/herdr-app-hoverfocus), which focuses the pane under the pointer. It is a third-party mod, so `flake.nix` pins it to an audited commit and the daily input update leaves it alone. The mod works only in a layout that names it as its pane header. Layouts stay user-managed.

Workstations also install the `main-moves` layout. Select it with `herdr-app do layout.switch --name main-moves`. Right-click a tab to move it to another space on the same machine or to a new space. Right-click a terminal pane in a split to give it its own tab. For a mod pane, use the tab's **Move pane to new tab…** menu. The moves leave running terminals in place on their machine. If you move a space's last tab, the source space disappears.

To use the moves in a personal layout, set its root `terminal_menu` to `move-menu`. Change the tab bar's `content.mod` from `tabs` to `move-tabs`.

## Documentation

- [Install a machine](INSTALL.md): new hosts, reinstalls, secrets, and first-boot setup.
- [System configuration](modules/README.md): aspects, roles, and where a change belongs.
- [Machine-specific files](hosts/README.md): hardware and disk layouts.
- [Desktop configuration](hyprland/README.md), [Neovim](neovim/README.md), [agent instructions and skills](agents/README.md), [omp configuration](omp/README.md), and [local packages](packages/README.md).
- [Public CI](.github/workflows/nix-config-check.yml): checks with dummy private inputs.
