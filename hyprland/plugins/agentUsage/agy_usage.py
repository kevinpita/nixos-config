from datetime import datetime
import json
import os
import subprocess
import sys


GROUP_LABELS = {
    "gemini models": "Gemini models",
    "claude and gpt models": "Claude / GPT models",
}
WINDOW_LABELS = {"5h": "5h", "weekly": "7d"}


def normalize_bucket(bucket):
    if not isinstance(bucket, dict) or bucket.get("disabled") is True:
        return None
    period = bucket.get("window")
    label = WINDOW_LABELS.get(period) if isinstance(period, str) else None
    if label is None:
        return None

    window = {"label": label}
    fraction = bucket.get("remaining_fraction")
    amount = bucket.get("remaining_amount")
    if type(fraction) in (int, float) and 0 <= fraction <= 1:
        window["used"] = 100 - fraction * 100
    elif type(amount) in (int, float) and 0 <= amount < 2**53:
        window["remaining"] = amount

    reset = bucket.get("reset_time")
    if isinstance(reset, str):
        try:
            time = datetime.fromisoformat(reset)
        except ValueError:
            pass
        else:
            if time.tzinfo is not None and (timestamp := int(time.timestamp())) > 0:
                window["resetAt"] = timestamp
    return window if len(window) > 1 else None


def normalize_usage(envelope):
    # Google documents that `usage --json` uses the `/usage` print envelope.
    if not isinstance(envelope, dict) or envelope.get("status") != "SUCCESS":
        return None
    command = envelope.get("command")
    if not isinstance(command, dict) or command.get("name") != "usage":
        return None
    data = command.get("data")
    if not isinstance(data, dict) or not isinstance(data.get("groups"), list):
        return None

    groups = []
    for group in data["groups"]:
        if not isinstance(group, dict) or not isinstance(group.get("buckets"), list):
            continue
        name = group.get("name")
        label = GROUP_LABELS.get(name.casefold()) if isinstance(name, str) else None
        if label is None:
            continue
        windows = [window for bucket in group["buckets"] if (window := normalize_bucket(bucket)) is not None]
        if windows:
            groups.append({"label": label, "windows": sorted(windows, key=lambda window: window["label"])})
    return {"groups": groups, "details": []} if groups else None


def read_usage(agy):
    if not os.path.isabs(agy):
        return None
    # Keep the native keyring session but prevent normal Linux browser launches.
    env = dict(os.environ, AGY_CLI_DISABLE_AUTO_UPDATE="true", BROWSER=os.devnull, PATH=os.devnull)
    env.pop("DISPLAY", None)
    env.pop("WAYLAND_DISPLAY", None)
    try:
        result = subprocess.run(
            [agy, "usage", "--json"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            cwd="/",
            env=env,
            start_new_session=True,
            timeout=12,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if result.returncode != 0:
        return None

    try:
        return normalize_usage(json.loads(result.stdout))
    except (ValueError, RecursionError):
        # Some CLI releases prefix the single-line envelope with startup diagnostics.
        for line in result.stdout.splitlines():
            if not line.lstrip().startswith(b"{"):
                continue
            try:
                usage = normalize_usage(json.loads(line))
            except (ValueError, RecursionError):
                continue
            if usage is not None:
                return usage
    return None


if __name__ == "__main__":
    print(json.dumps({"antigravity": read_usage(sys.argv[1]) if len(sys.argv) == 2 else None}))
