import argparse
from collections import Counter
from contextlib import closing
from datetime import datetime
import json
import math
from pathlib import Path
import sqlite3
import subprocess
import sys
from tempfile import NamedTemporaryFile
import time


PROVIDERS = ("anthropic", "openai-codex")
TOKEN_KINDS = ("input", "cache_read", "cache_write", "output")
FRESH_MS = 15 * 60_000
MAX_INTERVAL_MS = 12 * 60_000
MAX_COUNTER_SKEW_MS = 60_000
CLAUDE_FABLE_TIERS = ("fable", "mythos")
ORIGINS = ("this_machine", "other_machine", "unknown_host")
NAMES = {
    "this_machine": "This machine",
    "other_machine": "Other machines",
    "unknown_host": "Unknown host",
    "unattributed": "No matching broker activity",
    "mixed": "Multiple sources",
}


def read_usage(db, hostname):
    with closing(sqlite3.connect(db.resolve().as_uri() + "?mode=ro", uri=True)) as connection:
        return connection.execute(
            """SELECT provider, model,
                      CASE WHEN hostname = ? THEN 'this_machine'
                           WHEN hostname IS NULL OR hostname = '' THEN 'unknown_host'
                           ELSE 'other_machine' END AS origin,
                      SUM(requests), SUM(input_tokens), SUM(cache_read_tokens),
                      SUM(cache_write_tokens), SUM(output_tokens)
                 FROM client_usage LEFT JOIN clients USING (install_id)
                WHERE provider IN (?, ?)
                GROUP BY provider, model, origin
                ORDER BY provider, model, origin""",
            (hostname, *PROVIDERS),
        ).fetchall()


def read_effort(db):
    if not db.exists():
        return []
    with closing(sqlite3.connect(db.resolve().as_uri() + "?mode=ro", uri=True)) as connection:
        return connection.execute(
            """SELECT provider, model, effort, requests, unknown_reasoning, input,
                      cache_read, cache_write, output, reasoning_output
                 FROM effort_usage ORDER BY provider, model, effort"""
        ).fetchall()


def read_reports(omp):
    result = subprocess.run(
        [omp, "usage", "--json", "--redact", "--no-extensions"],
        check=True, stdout=subprocess.PIPE, timeout=45,
    )
    payload = json.loads(result.stdout)
    if not isinstance(payload, dict) or not isinstance(payload.get("reports"), list):
        raise ValueError("omp usage did not return a report list")
    return payload


def number(value):
    return type(value) in (int, float) and math.isfinite(value)


def quota_meter(provider, limit, split_fable_tiers):
    limit_id = limit["id"]
    if provider == "openai-codex":
        if limit_id in ("openai-codex:primary", "openai-codex:secondary"):
            return "codex-chat"
        if limit_id in ("openai-codex:spark:primary", "openai-codex:spark:secondary"):
            return "codex-spark"
        return None
    scope = limit["scope"]
    if scope.get("modelId") is not None or scope.get("sharedGroup") is not None:
        return None
    if scope.get("shared") is True:
        return "all"
    tier = scope.get("tier")
    if tier in CLAUDE_FABLE_TIERS and not split_fable_tiers:
        return "fable-mythos"
    return tier if tier in (*CLAUDE_FABLE_TIERS, "opus", "sonnet") else None


def snapshots(payload, now):
    accounts = Counter(
        report["provider"] for field in ("reports", "accountsWithoutUsage")
        for report in payload.get(field, [])
    )
    for report in payload["reports"]:
        provider = report["provider"]
        if provider not in PROVIDERS:
            continue
        fetched = report["fetchedAt"]
        if not number(fetched) or not 0 <= now - fetched < FRESH_MS:
            continue
        metadata = report.get("metadata", {})
        account = metadata.get("credentialId")
        if type(account) is not int and accounts[provider] != 1:
            continue
        tiers = {limit["scope"].get("tier") for limit in report["limits"]}
        split_fable_tiers = all(tier in tiers for tier in CLAUDE_FABLE_TIERS)
        for limit in report["limits"]:
            amount = limit["amount"]
            fraction = amount.get("usedFraction")
            if amount["unit"] != "percent" or not number(fraction) or fraction < 0:
                continue
            window = limit.get("window", {})
            reset = window.get("resetsAt")
            if number(reset) and reset <= now:
                continue
            label = f'Codex {limit["label"]}' if provider == "openai-codex" else limit["label"]
            yield {
                "provider": provider, "account": str(account) if type(account) is int else "default",
                "window": limit["id"], "label": label, "used": fraction * 100,
                "reset": reset if number(reset) else None, "fetched": fetched,
                "meter": quota_meter(provider, limit, split_fable_tiers) if accounts[provider] == 1 else None,
                "weekly": limit["id"] == "anthropic:7d" or (
                    limit["id"] in ("openai-codex:primary", "openai-codex:secondary") and window.get("id") == "7d"
                ),
            }


def quota_key(quota):
    return (quota["provider"], quota["account"], quota["window"])


def matches_meter(model, meter):
    if meter == "all":
        return True
    if meter in ("codex-chat", "codex-spark"):
        return ("-spark" in model) == (meter == "codex-spark")
    families = CLAUDE_FABLE_TIERS if meter == "fable-mythos" else (meter,)
    return any(model.startswith(f"claude-{family}-") for family in families)


def usage_by_origin(rows, provider, meter):
    totals = {origin: [0, 0] for origin in ORIGINS}
    for name, model, origin, requests, *tokens in rows:
        if name == provider and matches_meter(model, meter):
            totals[origin][0] += requests
            totals[origin][1] += sum(tokens)
    return totals


def compare(previous, current):
    if previous["totals"] is None or current["totals"] is None:
        return None
    elapsed = current["fetched"] - previous["fetched"]
    old_reset, new_reset = previous["reset"], current["reset"]
    points = round(current["used"] - previous["used"], 6)
    if (not 0 < elapsed <= MAX_INTERVAL_MS or old_reset is None or new_reset is None
            or abs(new_reset - old_reset) > 30_000 or current["fetched"] >= old_reset or points <= 0):
        return None
    changes = {
        origin: [new - old for new, old in zip(current["totals"][origin], previous["totals"][origin])]
        for origin in ORIGINS
    }
    if any(value < 0 for counters in changes.values() for value in counters):
        return None
    active = [origin for origin, (requests, _) in changes.items() if requests > 0]
    recorded_activity = active[0] if len(active) == 1 else "mixed" if active else "unattributed"
    local_tokens = changes["this_machine"][1]
    return {
        "points": points, "elapsed": elapsed, "recorded_activity": recorded_activity, "activity": changes,
        "observed_ratio": points * 1_000_000 / local_tokens if recorded_activity == "this_machine" and local_tokens else None,
    }


def collect(payload, rows, previous, now):
    old = {quota_key(quota): quota for quota in previous.get("quotas", [])}
    quotas = []
    for quota in snapshots(payload, now):
        before = old.get(quota_key(quota))
        meter = quota["meter"]
        same_meter = before is not None and before.get("meter") == meter
        quota["totals"] = None
        quota["change"] = None
        if meter and same_meter and before["fetched"] == quota["fetched"]:
            quota["totals"] = before["totals"]
            quota["change"] = before["change"]
        elif meter and now - quota["fetched"] <= MAX_COUNTER_SKEW_MS:
            quota["totals"] = usage_by_origin(rows, quota["provider"], meter)
            if same_meter:
                quota["change"] = compare(before, quota)
        quotas.append(quota)
    # Keep daily samples locally so a failed upload cannot lose a quota change.
    weekly = {(row["date"], row["provider"]): row for row in previous.get("weekly", [])}
    for quota in quotas:
        if not quota["weekly"] or not quota["meter"]:
            continue
        day = datetime.fromtimestamp(quota["fetched"] / 1000).date().isoformat()
        provider = "claude" if quota["provider"] == "anthropic" else "codex"
        last = weekly.get((day, provider))
        if last and last["fetched"] >= quota["fetched"]:
            continue
        unmatched = last["unattributed"] if last else None
        change = quota["change"]
        if change and change["recorded_activity"] in ("unattributed", "unknown_host"):
            unmatched = round((unmatched or 0) + change["points"], 6)
        weekly[day, provider] = {
            "date": day, "provider": provider, "fetched": quota["fetched"],
            "used": round(quota["used"], 6), "unattributed": unmatched,
        }
    return {"collected": now, "quotas": quotas, "weekly": list(weekly.values())}


def escape_label(value):
    return str(value).replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')


def sample(name, value, **labels):
    rendered = ",".join(f'{key}="{escape_label(item)}"' for key, item in labels.items())
    return f"{name}{{{rendered}}} {value}" if labels else f"{name} {value}"


def metrics(state, rows):
    yield "# HELP omp_usage_collection_timestamp_seconds Unix timestamp of the last successful collection."
    yield sample("omp_usage_collection_timestamp_seconds", state["collected"] / 1000)
    yield "# HELP omp_broker_requests_total Requests recorded by the OMP auth broker."
    yield "# TYPE omp_broker_requests_total counter"
    for provider, model, origin, requests, *_ in rows:
        yield sample("omp_broker_requests_total", requests, provider=provider, model=model, origin=origin)
    yield "# HELP omp_broker_tokens_total Tokens recorded by the OMP auth broker."
    yield "# TYPE omp_broker_tokens_total counter"
    for provider, model, origin, _, *tokens in rows:
        for kind, count in zip(TOKEN_KINDS, tokens):
            yield sample("omp_broker_tokens_total", count, provider=provider, model=model, origin=origin, kind=kind)
    yield "# HELP omp_quota_used_percent Share of the provider quota used, as a percentage."
    yield "# HELP omp_quota_snapshot_timestamp_seconds Unix timestamp of the provider quota sample."
    yield "# HELP omp_quota_reset_timestamp_seconds Unix timestamp of the provider quota reset."
    yield "# HELP omp_quota_increase_percentage_points Positive quota change between comparable samples."
    yield "# HELP omp_quota_observed_points_per_million_tokens Quota points per million recorded tokens for this sample."
    for quota in state["quotas"]:
        labels = dict(zip(("provider", "account", "window"), quota_key(quota)), label=quota["label"])
        yield sample("omp_quota_used_percent", round(quota["used"], 6), **labels)
        yield sample("omp_quota_snapshot_timestamp_seconds", quota["fetched"] / 1000, **labels)
        if quota["reset"] is not None:
            yield sample("omp_quota_reset_timestamp_seconds", quota["reset"] / 1000, **labels)
        if change := quota["change"]:
            yield sample("omp_quota_increase_percentage_points", change["points"], **labels,
                         recorded_activity=change["recorded_activity"])
            if change["observed_ratio"] is not None:
                yield sample("omp_quota_observed_points_per_million_tokens", change["observed_ratio"], **labels)


def effort_metrics(rows):
    yield "# HELP omp_effort_collection_timestamp_seconds Unix timestamp of the last local trace export."
    yield sample("omp_effort_collection_timestamp_seconds", time.time_ns() / 1_000_000_000)
    yield "# HELP omp_effort_requests_total Requests in local OMP traces, split by reasoning reporting status."
    yield "# TYPE omp_effort_requests_total counter"
    for provider, model, effort, requests, unknown, *_ in rows:
        labels = {"provider": provider, "model": model, "effort": effort}
        yield sample("omp_effort_requests_total", requests - unknown, **labels, reasoning="reported")
        yield sample("omp_effort_requests_total", unknown, **labels, reasoning="unknown")
    yield "# HELP omp_effort_tokens_total Tokens in local OMP traces by model, requested thinking level and kind."
    yield "# TYPE omp_effort_tokens_total counter"
    for provider, model, effort, _, _, *tokens in rows:
        labels = {"provider": provider, "model": model, "effort": effort}
        for kind, count in zip((*TOKEN_KINDS, "reasoning_output"), tokens):
            if count is not None:
                yield sample("omp_effort_tokens_total", count, **labels, kind=kind)


def atomic_write(path, text):
    with NamedTemporaryFile(mode="w", dir=path.parent, encoding="utf-8", delete=False) as stream:
        temporary = Path(stream.name)
        try:
            stream.write(text)
            stream.close()
            temporary.chmod(0o644)
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def print_quota_report(state, now):
    quotas = [quota for quota in state["quotas"] if now - quota["fetched"] < FRESH_MS
              and (quota["reset"] is None or quota["reset"] > now)]
    for provider in PROVIDERS:
        windows = [quota for quota in quotas if quota["provider"] == provider]
        if not windows:
            print(f"{provider}: no fresh quota data")
        for quota in windows:
            reset = quota["reset"]
            reset_text = datetime.fromtimestamp(round(reset / 1000)).astimezone().isoformat(timespec="minutes") if reset else "unknown"
            left = max(0, 100 - quota["used"])
            print(f'{provider} #{quota["account"]} · {quota["label"]}: {left:g}% left. Reset: {reset_text}.')
            if change := quota["change"]:
                minutes = change["elapsed"] / 60_000
                print(f'  +{change["points"]:g} percentage points in {minutes:.1f} min.')
                print(f'  Recorded activity: {NAMES[change["recorded_activity"]]}.')
                for origin, (requests, tokens) in change["activity"].items():
                    if requests:
                        print(f"  {NAMES[origin]}: {requests:,} recorded requests, {tokens:,} tokens.")
                if change["observed_ratio"] is not None:
                    print(f'  Observed {change["observed_ratio"]:.2g} points per 1M recorded tokens. Not a conversion rate.')
    return bool(quotas)


def print_effort_report(rows):
    print("This machine, since trace collection began:")
    for provider, model, effort, requests, unknown, input_tokens, cache_read, cache_write, output, reasoning in rows:
        reasoning_text = "unknown" if reasoning is None else f"{reasoning:,} reported"
        print(f"  {provider}/{model} [{effort}]: {requests:,} calls. "
              f"Tokens: {input_tokens:,} input, {cache_read:,} cache read, {cache_write:,} cache write, {output:,} output.")
        print(f"    Reasoning within output: {reasoning_text}. Unknown on {unknown:,}/{requests:,} calls.")


def main():
    parser = argparse.ArgumentParser(description="Report local OMP thinking-level usage and broker subscription quotas.")
    parser.add_argument("--state-dir", type=Path, default=Path("/var/lib/omp-usage-tracking"))
    modes = parser.add_subparsers(dest="mode", required=True)
    scan = modes.add_parser("collect")
    scan.add_argument("--omp", required=True)
    scan.add_argument("--db", type=Path, required=True)
    scan.add_argument("--hostname", required=True)
    modes.add_parser("collect-effort")
    modes.add_parser("report")
    args = parser.parse_args()
    state_file = args.state_dir / "usage.json"
    effort_db = args.state_dir / "effort.db"
    try:
        if args.mode == "collect-effort":
            # Replaces the old combined file on the broker to avoid duplicate samples.
            atomic_write(args.state_dir / "usage.prom", "\n".join(effort_metrics(read_effort(effort_db))) + "\n")
            return 0
        previous = json.loads(state_file.read_text()) if state_file.exists() else {}
        if args.mode == "report":
            rows = read_effort(effort_db)
            now = time.time_ns() // 1_000_000
            has_quotas = False
            if previous:
                if now - previous["collected"] < FRESH_MS:
                    has_quotas = print_quota_report(previous, now)
                else:
                    print("OMP subscription quota collection is stale.")
            if rows:
                if previous:
                    print()
                print_effort_report(rows)
            elif not previous:
                print("No local OMP trace usage collected yet.")
            return 0 if has_quotas or rows else 1
        payload = read_reports(args.omp)
        rows = read_usage(args.db, args.hostname)
        state = collect(payload, rows, previous, time.time_ns() // 1_000_000)
        atomic_write(args.state_dir / "broker.prom", "\n".join(metrics(state, rows)) + "\n")
        atomic_write(state_file, json.dumps(state) + "\n")
        return 0
    except (OSError, ValueError, KeyError, TypeError, sqlite3.Error, subprocess.SubprocessError) as error:
        print(f"omp-usage-report: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
