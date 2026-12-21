# Android lab

Reproducible Android emulator for intercepting traffic from apps you own.

The environment provides:

- An Android 15 (API 35) `google_apis` x86_64 emulator with `adb root`.
- mitmproxy (`mitmweb`) with its CA installed as a system CA on Android 14+.
- frida-server matching the host Frida version, plus `frida/ssl-unpin.js`, auto-attached to third-party app processes.
- Aurora Store for downloading apps from Google Play, and `apkeep`.
- ADB and Logcat for debugging.

## Prerequisites

- Linux with KVM access (`/dev/kvm` and membership in the `kvm` group).
- A graphical session for the emulator window.
- Network access the first time, to download the SDK, system image, frida-server and Aurora Store.

## Quick start

```bash
cd android-lab
devenv up
```

`devenv up` starts `mitmweb`, the emulator window and `unpin-all` in parallel. After Android boots, the emulator process:

1. Enables `adb root`.
1. Sets the system HTTP proxy to `10.0.2.2:8080`.
1. Injects the mitmproxy CA into the system store and the Conscrypt APEX namespaces.
1. Configures Chrome and WebView command-line flags to trust the mitmproxy CA despite Certificate Transparency, then restarts Chrome.
1. Downloads and starts frida-server.
1. Installs Aurora Store if it is missing.
1. `unpin-all` watches third-party packages (`pm list packages -3`) and attaches `frida/ssl-unpin.js` to each new app process.

Web UI: <http://127.0.0.1:8081/?token=android-lab>. The token is the fixed `web_password` for this local-only interface. Proxy: `127.0.0.1:8080`. The same link is printed whenever the devenv shell starts. `devenv up` opens the URL in the browser and sends a desktop notification when mitmweb is ready.

Hyprland floats and centers the emulator window through `hyprland/hyprland.lua`.

Emulator data, the AVD, the mitmproxy CA and downloaded APKs persist in `.state/` between runs. The system CA injection is re-applied on every boot.

## Commands

Run these inside `devenv shell` (or prefix with `devenv shell --`).

```bash
lab-aurora                 # download and install Aurora Store
lab-install app.apk        # adb install -r
lab-apk -d apkpure -a com.example.app .   # download an APK with apkeep
lab-unpin com.example.app  # spawn the app with Frida TLS unpinning (before startup)
lab-configure              # re-apply proxy, CA and frida-server on a running emulator
```

Useful direct tools available in the shell: `adb`, `emulator`, `avdmanager`, `frida`, `frida-ps`, `mitmweb`, `apkeep`, `logcat`.

## Sign in to Google and install apps

1. Open Settings in the emulator, then **Passwords & accounts -> Add account -> Google**.
1. Aurora Store is installed automatically on boot. If it is missing, run `lab-aurora`.
1. Launch Aurora Store normally; `unpin-all` attaches Frida automatically. If Aurora shows a pinning error, launch it with `lab-unpin com.aurora.store`.
1. Sign in with your Google account or an anonymous session, and install your app.

Google Play Store itself is not included: `google_apis` images include Play Services but not the Play Store app. `google_apis_playstore` images block `adb root`, which would break system CA injection and frida-server.

## SSL unpinning

`devenv up` also starts `unpin-all` (`scripts/unpin-all.py`). It polls third-party app processes and loads `frida/ssl-unpin.js` into each new PID, including apps installed from Play Store. Script output appears in the `devenv up` logs; attach failures are written to `.state/unpin-all.log`.

`unpin-all` attaches after the process appears, so an app that makes a pinned request in its first milliseconds can fail before the hooks are installed. System apps are not attached. Use the explicit command for spawn-time hooks:

```bash
lab-unpin com.example.app
```

This starts Frida, spawns the app and loads `frida/ssl-unpin.js`. The script disables:

- Conscrypt `TrustManagerImpl.verifyChain` and `SSLContext` trust checks.
- OkHttp `CertificatePinner` and hostname verifiers.
- Cleartext restrictions and certificate transparency requirements.
- WebView SSL errors.
- Native `X509_verify_cert` and `SSL_get_verify_result` symbols when exported.

Limits:

- Pinning implemented in native code without exported symbols, or custom Rust/Flutter/Go TLS stacks, may need a dedicated Frida script.
- Apps with Play Integrity, root detection or emulator detection can refuse to run or sign in. That detection is app-specific and not handled by this script.

## Files

- `devenv.nix`: packages, environment, processes and helper commands.
- `scripts/start-emulator.sh`: creates the AVD if needed and starts the emulator.
- `scripts/start-mitmweb.sh`: starts mitmweb and opens the web UI with a notification.
- `scripts/configure-device.sh`: host-side proxy, CA, Chrome trust and frida-server setup.
- `scripts/device-inject-ca.sh`: on-device Android 14+ system CA injection.
- `scripts/install-aurora.sh`: downloads and installs Aurora Store.
- `scripts/install-apk.sh`: installs APKs with `adb`.
- `scripts/unpin.sh`: starts Frida with `frida/ssl-unpin.js`.
- `scripts/unpin-all.py`: auto-attaches `frida/ssl-unpin.js` to third-party app processes.
- `frida/ssl-unpin.js`: Frida TLS unpinning script.
