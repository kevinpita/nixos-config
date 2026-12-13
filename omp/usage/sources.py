import json
import os
import sqlite3
import subprocess
from contextlib import closing
from datetime import date
from pathlib import Path

SOURCES = ("omp", "claude", "codex", "antigravity")


def _row(day, source, provider, model, input_tokens, output, cache_read, cache_write, unclassified=0):
    if not isinstance(model, str) or not isinstance(provider, str):
        raise TypeError("Invalid usage label")
    if any(type(n) is not int or n < 0 for n in (input_tokens, output, cache_read, cache_write, unclassified)):
        raise ValueError("Invalid token count")
    return {"date": day, "source": source, "provider": provider, "model": model or "unknown",
                "input": input_tokens, "output": output, "cache_read": cache_read, "cache_write": cache_write,
                "unclassified": unclassified}


def _omp_daily(omp, today, env):
    # Sync the incremental index; the CLI time series combines providers.
    subprocess.run(
        [omp, "stats", "--summary"], env=dict(env, OMP_EVAL_WORKER="1"),
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        timeout=45, check=True,
    )
    db = Path.home() / ".omp/stats.db"
    with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)) as connection:
        rows = connection.execute("""
            SELECT date(timestamp / 1000, 'unixepoch', 'localtime') AS day,
                   CASE trim(provider)
                       WHEN 'anthropic' THEN 'claude'
                       WHEN 'openai-codex' THEN 'codex'
                       WHEN 'google-ai-ultra' THEN 'antigravity'
                       WHEN 'antigravity-cli' THEN 'antigravity'
                       WHEN 'nan' THEN 'unknown'
                       WHEN 'nologin' THEN 'unknown'
                       ELSE coalesce(nullif(trim(provider), ''), 'unknown')
                   END,
                   coalesce(nullif(trim(model), ''), 'unknown'),
                   sum(input_tokens), sum(output_tokens),
                   sum(cache_read_tokens), sum(cache_write_tokens),
                   sum(max(0, total_tokens - input_tokens - output_tokens - cache_read_tokens - cache_write_tokens))
              FROM messages
             WHERE day <= ?
             GROUP BY 1, 2, 3
        """, (today.isoformat(),))
        return [_row(day, "omp", *values) for day, *values in rows]


def _models(report):
    if report.get("modelBreakdowns"):
        for model in report["modelBreakdowns"]:
            yield model["modelName"], model
    elif report.get("models"):
        if not isinstance(report["models"], dict):
            raise ValueError("Invalid Codex models")
        yield from report["models"].items()
    else:
        yield "unknown", report


def _cc_daily(ccusage, source, today, env):
    result = subprocess.run(
        [ccusage, source, "daily", "--offline", "--json"], env=env,
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        timeout=45, check=True,
    )
    daily = json.loads(result.stdout)["daily"]
    if not isinstance(daily, list):
        raise TypeError("Invalid daily usage")
    rows = {}
    for report in daily:
        parsed = date.fromisoformat(report["date"])
        if parsed > today:
            continue
        day = parsed.isoformat()
        # Focused ccusage reports already split cached input and include reasoning in output.
        classified = 0
        for name, usage in _models(report):
            row = _row(day, source, source, name, usage["inputTokens"], usage["outputTokens"],
                       usage["cacheReadTokens"], usage["cacheCreationTokens"])
            key = day, row["model"]
            if key in rows:
                raise ValueError("Duplicate daily model usage")
            rows[key] = row
            classified += row["input"] + row["output"] + row["cache_read"] + row["cache_write"]
        # Some reports give a larger daily total without a breakdown of the remainder.
        total = report.get("totalTokens", classified)
        if type(total) is not int or total < 0:
            raise ValueError("Invalid daily total")
        if total > classified:
            key = day, "unknown"
            if key not in rows:
                rows[key] = _row(day, source, source, "unknown", 0, 0, 0, 0)
            rows[key]["unclassified"] += total - classified
    return rows.values()


def collect(omp, ccusage, today):
    env = dict(os.environ, DO_NOT_TRACK="1", OTEL_SDK_DISABLED="true", OTEL_EXPORTER_OTLP_TRACES_ENDPOINT="")
    # Let ccusage discover desktop and CLI logs together and deduplicate them.
    env.pop("ANTIGRAVITY_DATA_DIR", None)
    rows = []
    missing = []
    for source in SOURCES:
        try:
            if source == "omp":
                rows.extend(_omp_daily(omp, today, env))
            else:
                rows.extend(_cc_daily(ccusage, source, today, env))
        except (OSError, sqlite3.Error, subprocess.SubprocessError, ValueError, KeyError, TypeError):
            missing.append(source)
    return {"rows": rows, "missing": missing}
