import json
import math
import os
import subprocess
import sys
import time
from datetime import datetime


PROVIDERS = {"openai-codex": "chatgpt", "anthropic": "claude"}
FRESH_MS = 15 * 60_000  # Same limit as the broker usage tracker.
CLAUDE_WINDOWS = {
    "anthropic:5h": "5h",
    "anthropic:7d": "Weekly",
    "anthropic:7d:fable": "Fable weekly",
    "anthropic:7d:mythos": "Mythos weekly",
}
CODEX_WINDOWS = {
    "openai-codex:primary": "Primary window",
    "openai-codex:secondary": "Secondary window",
    "openai-codex:spark:primary": "Spark primary window",
    "openai-codex:spark:secondary": "Spark secondary window",
}


def records(value):
    if isinstance(value, list):
        yield from (item for item in value if isinstance(item, dict))


def number(value):
    return (type(value) is int and abs(value) < 2**53) or (type(value) is float and math.isfinite(value))


def count(value):
    return value if type(value) is int and 0 <= value < 2**53 else None


def window_usage(limit, label, now, *, credits=False):
    window = limit.get("window")
    reset = window.get("resetsAt") if isinstance(window, dict) else None
    if number(reset) and reset <= now:
        return None

    row = {"label": label}
    if number(reset):
        row["resetAt"] = reset / 1000
    amount = limit.get("amount")
    if isinstance(amount, dict) and amount.get("unit") == ("credits" if credits else "percent"):
        remaining = amount.get("remaining")
        used = amount.get("used")
        fraction = amount.get("usedFraction")
        if credits and number(remaining) and remaining >= 0:
            row["remaining"] = remaining
        elif not credits and number(used) and used >= 0:
            row["used"] = min(used, 100)
        elif number(fraction) and fraction >= 0:
            row["used"] = min(fraction, 1) * 100
    return row if len(row) > 1 else None


def quota_windows(report, provider, now):
    limits = list(records(report.get("limits")))
    claude = provider == "anthropic"
    labels = CLAUDE_WINDOWS if claude else CODEX_WINDOWS
    scoped_count = sum(limit.get("id") in ("anthropic:7d:fable", "anthropic:7d:mythos") for limit in limits) if claude else 0
    for limit in limits:
        limit_id = limit.get("id")
        if not isinstance(limit_id, str):
            continue
        spend_cap = limit_id == "openai-codex:spend-cap" and not claude
        if spend_cap:
            label = "Spend-cap credits"
        else:
            label = labels.get(limit_id)
            if label is None:
                continue
            if claude and scoped_count == 1 and limit_id in ("anthropic:7d:fable", "anthropic:7d:mythos"):
                # A lone scoped weekly row gates both families in the pinned CLI.
                label = "Fable / Mythos weekly"
            if not claude:
                window = limit.get("window")
                window_id = window.get("id") if isinstance(window, dict) else None
                if window_id in ("5h", "7d"):
                    period = "5h" if window_id == "5h" else "Weekly"
                    label = f"Spark {period}" if limit_id.startswith("openai-codex:spark:") else period
        row = window_usage(limit, label, now, credits=spend_cap)
        if row is not None:
            yield row


def expiry_ms(value):
    if isinstance(value, str):
        try:
            stamp = datetime.fromisoformat(value)
            if stamp.tzinfo is not None:
                return stamp.timestamp() * 1000
        except (ValueError, OverflowError):
            pass
    return None


def reset_details(report, provider, now, heading):
    grants = report.get("resetCredits")
    if not isinstance(grants, dict):
        return
    banked = count(grants.get("availableCount"))
    usable = count(grants.get("redeemableCount"))
    total = expired = expired_usable = 0
    for credit in records(grants.get("credits")):
        if credit.get("status") in ("redeemed", "expired"):
            continue
        # Codex reports one reset per detail; a Claude grant has its own count.
        remaining = count(credit.get("remainingCount", 1 if provider == "openai-codex" else None))
        if remaining is None:
            continue
        total += remaining
        expiry = expiry_ms(credit.get("expiresAt"))
        if expiry is not None and expiry <= now:
            expired += remaining
            if credit.get("usable") is True:
                expired_usable += remaining
    if expired and banked is not None:
        # The aggregate may already exclude expired entries. Don't subtract twice,
        # or guess how a partial detail list relates to the aggregate.
        banked = min(banked, total - expired) if banked <= total else None
    if usable is not None:
        usable = max(0, usable - expired_usable)
        if banked is not None:
            usable = min(usable, banked)
    prefix = f"{heading} · " if heading else ""
    if banked is not None:
        value = str(banked) if usable is None or usable == banked else f"{banked} ({usable} usable now)"
        yield {"label": f"{prefix}Saved resets", "value": value}
    elif usable is not None:
        yield {"label": f"{prefix}Resets usable now", "value": str(usable)}


def normalize(payload, now):
    result = dict.fromkeys(PROVIDERS.values())
    if not isinstance(payload, dict) or not isinstance(payload.get("reports"), list):
        return result
    reports = list(records(payload["reports"]))
    unreported = list(records(payload.get("accountsWithoutUsage")))
    for provider, key in PROVIDERS.items():
        accounts = [report for report in reports if report.get("provider") == provider]
        multiple = len(accounts) > 1 or any(account.get("provider") == provider for account in unreported)
        groups, details = [], []
        for index, report in enumerate(accounts, 1):
            fetched = report.get("fetchedAt")
            if not number(fetched) or not 0 <= now - fetched < FRESH_MS:
                continue
            heading = f"Account {index}" if multiple else ""
            windows = list(quota_windows(report, provider, now))
            if windows:
                groups.append({"label": heading, "windows": windows})
            details.extend(reset_details(report, provider, now, heading))
        if groups or details:
            result[key] = {"groups": groups, "details": details}
    return result


def read_usage(omp):
    try:
        result = subprocess.run(
            [omp, "usage", "--json", "--redact", "--no-extensions"],
            # The configured wrapper otherwise injects an explicit extension.
            env={**os.environ, "OMP_EVAL_WORKER": "1"},
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            check=True, timeout=45,
        )
        return json.loads(result.stdout)
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


if __name__ == "__main__":
    payload = read_usage(sys.argv[1]) if len(sys.argv) == 2 and os.path.isabs(sys.argv[1]) else None
    print(json.dumps(normalize(payload, time.time_ns() // 1_000_000), allow_nan=False))
