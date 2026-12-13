import argparse
import asyncio
import json
import socket
import sqlite3
from contextlib import closing
from datetime import date, timedelta
from pathlib import Path

from aiohttp import ClientSession, ClientTimeout, web
from sources import SOURCES, collect


def open_store(path):
    db = sqlite3.connect(path)
    db.row_factory = sqlite3.Row
    db.executescript("""
        CREATE TABLE IF NOT EXISTS hosts (
            name TEXT PRIMARY KEY, updated INTEGER NOT NULL, missing TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS usage (
            date TEXT, host TEXT, source TEXT, provider TEXT, model TEXT,
            input INTEGER, output INTEGER, cache_read INTEGER, cache_write INTEGER, unclassified INTEGER,
            PRIMARY KEY (date, host, source, provider, model)
        ) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS weekly (
            date TEXT, provider TEXT, fetched INTEGER, used REAL, unattributed REAL,
            PRIMARY KEY (date, provider)
        ) WITHOUT ROWID;
    """)
    return db


def valid_day(value):
    day = date.fromisoformat(value)
    return day.isoformat() == value and day <= date.today()


def record(db, host, payload):
    missing = payload["missing"]
    rows = payload["rows"]
    weekly = payload.get("weekly", [])
    if not all(isinstance(items, list) for items in (missing, rows, weekly)) or not set(missing) <= set(SOURCES):
        raise ValueError("Invalid sources")
    for row in rows:
        if (not valid_day(row["date"]) or row["source"] not in SOURCES or row["source"] in missing
                or not all(isinstance(row[k], str) and 0 < len(row[k]) <= 256 for k in ("provider", "model"))
                or not all(type(row[k]) is int and 0 <= row[k] < 2**53
                           for k in ("input", "output", "cache_read", "cache_write", "unclassified"))):
            raise ValueError("Invalid usage row")
    for row in weekly:
        points = row["unattributed"]
        if (not valid_day(row["date"]) or row["provider"] not in ("claude", "codex")
                or type(row["fetched"]) is not int or not 0 < row["fetched"] < 2**53
                or type(row["used"]) not in (int, float) or not 0 <= row["used"] <= 100
                or points is not None and (type(points) not in (int, float) or not 0 <= points < 2**53)):
            raise ValueError("Invalid quota row")
    # A source can correct model labels. Replace each reported day, but retain days no longer in its logs.
    with db:
        db.executemany("DELETE FROM usage WHERE date = ? AND host = ? AND source = ?",
                       {(row["date"], host, row["source"]) for row in rows})
        db.executemany("""
            INSERT INTO usage VALUES (:date, :host, :source, :provider, :model,
                                      :input, :output, :cache_read, :cache_write, :unclassified)
        """, (dict(row, host=host) for row in rows))
        db.executemany("""
            INSERT INTO weekly VALUES (:date, :provider, :fetched, :used, :unattributed)
            ON CONFLICT DO UPDATE SET fetched=excluded.fetched, used=excluded.used, unattributed=excluded.unattributed
            WHERE excluded.fetched > fetched
        """, weekly)
        db.execute("INSERT OR REPLACE INTO hosts VALUES (?, unixepoch(), ?)", (host, json.dumps(missing)))


def history(db, peers):
    today = date.today()
    start = today - timedelta(days=29)
    days = {(start + timedelta(days=i)).isoformat(): {"usage": [], "quotas": []} for i in range(30)}
    bounds = (start.isoformat(), today.isoformat())
    for row in db.execute("SELECT * FROM usage WHERE date BETWEEN ? AND ?", bounds):
        usage = dict(row)
        days[usage.pop("date")]["usage"].append(usage)
    for row in db.execute("SELECT date, provider, used, unattributed FROM weekly WHERE date BETWEEN ? AND ?", bounds):
        quota = dict(row)
        days[quota.pop("date")]["quotas"].append(quota)
    hosts = {name: {"name": name, "updated": None, "missing": []} for name in peers}
    for name, updated, missing in db.execute("SELECT * FROM hosts"):
        hosts[name] = {"name": name, "updated": updated, "missing": json.loads(missing)}
    return {"days": [{"date": day, **values} for day, values in days.items()], "hosts": list(hosts.values())}


def create_app(db, peers, broker):
    async def handle(request):
        host = request.match_info["host"]
        if host not in peers or "Origin" in request.headers:
            raise web.HTTPForbidden()
        # Only the tailnet and loopback can reach the listener. Never trust a forwarded address.
        addresses = await asyncio.get_running_loop().getaddrinfo(peers[host], None, family=socket.AF_INET)
        if not any(request.remote == address[4][0] for address in addresses):
            raise web.HTTPForbidden()
        if request.method == "GET":
            return web.json_response(history(db, peers))
        try:
            payload = await request.json()
            if not isinstance(payload, dict):
                raise TypeError("Expected an object")
            if "weekly" in payload and host != broker:
                raise web.HTTPForbidden()
            record(db, host, payload)
        except (KeyError, TypeError, ValueError, sqlite3.IntegrityError) as error:
            raise web.HTTPBadRequest(text="Invalid history snapshot") from error
        return web.Response(status=204)

    app = web.Application(client_max_size=8 * 1024 * 1024)
    app.router.add_get("/v1/history/{host}", handle, allow_head=False)
    app.router.add_put("/v1/history/{host}", handle)
    return app


async def upload(url, payload):
    async with (
        ClientSession(timeout=ClientTimeout(total=15)) as session,
        session.put(url, json=payload, allow_redirects=False) as response,
    ):
        if response.status != 204:
            raise SystemExit(f"History upload failed: HTTP {response.status}")


def main():
    parser = argparse.ArgumentParser(description="Synchronize daily AI usage across the tailnet.")
    modes = parser.add_subparsers(dest="mode", required=True)
    serve = modes.add_parser("serve")
    serve.add_argument("--port", type=int, required=True)
    serve.add_argument("--db", type=Path, required=True)
    serve.add_argument("--broker", required=True)
    serve.add_argument("--peers", type=json.loads, required=True)
    sync = modes.add_parser("sync")
    sync.add_argument("--url", required=True)
    sync.add_argument("--omp", required=True)
    sync.add_argument("--ccusage", required=True)
    sync.add_argument("--quota-file", type=Path)
    args = parser.parse_args()
    if args.mode == "serve":
        with closing(open_store(args.db)) as db:
            web.run_app(create_app(db, args.peers, args.broker), host="0.0.0.0", port=args.port, access_log=None)
    else:
        payload = collect(args.omp, args.ccusage, date.today())
        if args.quota_file and args.quota_file.exists():
            payload["weekly"] = json.loads(args.quota_file.read_text()).get("weekly", [])
        asyncio.run(upload(args.url, payload))


if __name__ == "__main__":
    main()
