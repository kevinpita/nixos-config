import json
import os
import sqlite3
import subprocess
import sys
from contextlib import closing
from datetime import date, datetime, timedelta
from pathlib import Path


def omp_daily(omp, start):
    # Sync the incremental stats index. The CLI time series combines providers.
    subprocess.run(
        [omp, "stats", "--summary"], env=dict(os.environ, OMP_EVAL_WORKER="1"),
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        timeout=45, check=True,
    )
    db = Path.home() / ".omp/stats.db"
    with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)) as connection:
        return connection.execute("""
            SELECT date(timestamp / 1000, 'unixepoch', 'localtime'),
                   CASE provider WHEN 'anthropic' THEN 'claude' ELSE 'codex' END,
                   SUM(total_tokens)
              FROM messages
             WHERE timestamp >= ? AND provider IN ('anthropic', 'openai-codex', 'codex')
             GROUP BY 1, 2
        """, (int(datetime.combine(start, datetime.min.time()).timestamp() * 1000),)).fetchall()


def agy_daily(ccusage):
    result = subprocess.run(
        [ccusage, "antigravity", "daily", "--offline", "--json"],
        env=dict(os.environ, ANTIGRAVITY_DATA_DIR=str(Path.home() / ".gemini/antigravity-cli")),
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        timeout=12, check=True,
    )
    return [(row["date"], "antigravity", row["totalTokens"]) for row in json.loads(result.stdout)["daily"]]


def history(omp, ccusage, today):
    start = today - timedelta(days=29)
    days = {(start + timedelta(days=i)).isoformat(): {} for i in range(30)}
    missing = []
    try:
        rows = omp_daily(omp, start)
    except (OSError, sqlite3.Error, subprocess.SubprocessError):
        rows = []
        missing.append("OMP")
    try:
        rows.extend(agy_daily(ccusage))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        missing.append("Antigravity")
    for day, provider, tokens in rows:
        if isinstance(day, str) and day in days and type(tokens) is int and tokens >= 0:
            days[day][provider] = tokens
    return {"days": [{"date": day, **values} for day, values in days.items()], "missing": missing}


if __name__ == "__main__":
    print(json.dumps(history(sys.argv[1], sys.argv[2], date.today())))
