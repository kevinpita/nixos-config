#!/usr/bin/env python3
"""Attach frida/ssl-unpin.js to every third-party Android app process."""

import os
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

import frida
import frida_tools

SERIAL = os.environ.get("ANDROID_SERIAL", "emulator-5554")
LAB_ROOT = os.environ.get("ANDROID_LAB_ROOT")
if not LAB_ROOT:
    raise SystemExit("[unpin-all] ANDROID_LAB_ROOT is not set")

SCRIPT_PATH = os.path.join(LAB_ROOT, "frida", "ssl-unpin.js")
LOG_PATH = os.path.join(LAB_ROOT, ".state", "unpin-all.log")

with open(SCRIPT_PATH, encoding="utf-8") as fh:
    RAW_SCRIPT_SOURCE = fh.read()

BRIDGE_PATH = Path(frida_tools.__file__).resolve().parent / "bridges" / "java.js"
if not BRIDGE_PATH.is_file():
    raise SystemExit(f"[unpin-all] Java bridge not found at {BRIDGE_PATH}")
BRIDGE_SOURCE = BRIDGE_PATH.read_text(encoding="utf-8")
# Frida 17 removed the Java bridge from the core script runtime; frida-tools
# loads this bridge for the CLI. Inject the same bridge before our script.
SCRIPT_SOURCE = (
    "(function () {\n"
    + BRIDGE_SOURCE
    + "\nObject.defineProperty(globalThis, 'Java', { value: bridge });\n"
    + "})();\n"
    + RAW_SCRIPT_SOURCE
)

os.makedirs(os.path.dirname(LOG_PATH), exist_ok=True)
with open(LOG_PATH, "w", encoding="utf-8"):
    pass

log_lock = threading.Lock()
running = True


def stop(_signum, _frame):
    global running
    running = False


signal.signal(signal.SIGTERM, stop)
signal.signal(signal.SIGINT, stop)


def say(message):
    print(f"[unpin-all] {message}", flush=True)


def log_line(message):
    stamp = time.strftime("%Y-%m-%d %H:%M:%S")
    with log_lock:
        with open(LOG_PATH, "a", encoding="utf-8") as fh:
            fh.write(f"{stamp} {message}\n")


def adb_shell(*args):
    result = subprocess.run(
        ["adb", "-s", SERIAL, "shell", *args],
        capture_output=True,
        text=True,
        timeout=10,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"adb shell failed: {args}")
    return result.stdout


def frida_server_ready():
    try:
        return bool(adb_shell("pidof", "frida-server").strip())
    except Exception:
        return False


def third_party_packages():
    try:
        output = adb_shell("pm", "list", "packages", "-3")
    except Exception:
        return None
    packages = set()
    for line in output.splitlines():
        line = line.strip()
        if line.startswith("package:"):
            packages.add(line.split(":", 1)[1])
    return packages


def app_processes(packages):
    try:
        output = adb_shell("ps", "-A", "-o", "PID,NAME")
    except Exception:
        return None
    processes = {}
    for line in output.splitlines():
        parts = line.split(None, 1)
        if len(parts) != 2:
            continue
        try:
            pid = int(parts[0])
        except ValueError:
            continue
        name = parts[1].strip()
        if name.split(":", 1)[0] in packages:
            processes[pid] = name
    return processes


sessions = {}


def make_message_handler(pid, name):
    def on_message(message, _data):
        kind = message.get("type")
        if kind == "log":
            log_line(f"[{name}:{pid}] {message.get('payload', '')}")
        elif kind == "send":
            log_line(f"[{name}:{pid}] {message.get('payload', '')}")
        elif kind == "error":
            description = message.get("description", "script error")
            log_line(f"[{name}:{pid}] ERROR {description}")
            say(f"script error in {name} ({pid}): {description}")

    return on_message


def attach(device, pid, name):
    session = device.attach(pid)
    try:
        script = session.create_script(SCRIPT_SOURCE)
        script.on("message", make_message_handler(pid, name))

        def on_detached(*_args):
            if sessions.get(pid) is session:
                sessions.pop(pid, None)
                say(f"detached {name} (pid {pid})")

        session.on("detached", on_detached)
        script.load()
    except Exception:
        try:
            session.detach()
        except Exception:
            pass
        raise
    sessions[pid] = session
    say(f"attached {name} (pid {pid})")


def main():
    say(f"watching third-party apps on {SERIAL} (attach failures: {LOG_PATH})")
    device = None
    packages = set()
    last_package_refresh = 0.0
    failed_attach = {}

    while running:
        try:
            if device is None:
                if not frida_server_ready():
                    time.sleep(1)
                    continue
                try:
                    device = frida.get_usb_device(timeout=1)
                except Exception:
                    time.sleep(1)
                    continue
                say(f"connected to {device.name} ({device.id})")

            now = time.monotonic()
            if not packages or now - last_package_refresh >= 3:
                refreshed = third_party_packages()
                if refreshed is not None:
                    packages = refreshed
                    last_package_refresh = now

            processes = app_processes(packages)
            if processes is None:
                time.sleep(0.5)
                continue

            live_pids = set(processes)
            for pid in list(sessions):
                if pid not in live_pids:
                    session = sessions.pop(pid)
                    try:
                        session.detach()
                    except Exception:
                        pass
            for pid in list(failed_attach):
                if pid not in live_pids:
                    failed_attach.pop(pid, None)

            for pid, name in processes.items():
                if pid in sessions:
                    continue
                last_failure = failed_attach.get(pid)
                if last_failure is not None and now - last_failure < 5:
                    continue
                try:
                    attach(device, pid, name)
                except Exception as exc:
                    failed_attach[pid] = now
                    log_line(f"[{name}:{pid}] attach failed: {exc}")
                    if "device" in str(exc).lower() or "connection" in str(exc).lower():
                        for session in list(sessions.values()):
                            try:
                                session.detach()
                            except Exception:
                                pass
                        sessions.clear()
                        device = None
                        break
        except Exception as exc:
            log_line(f"loop error: {exc}")
            device = None
            sessions.clear()
            time.sleep(1)

        time.sleep(0.5)

    for session in list(sessions.values()):
        try:
            session.detach()
        except Exception:
            pass


if __name__ == "__main__":
    main()
