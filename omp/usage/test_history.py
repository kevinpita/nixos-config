import tempfile
import unittest
from contextlib import closing
from datetime import date, timedelta
from pathlib import Path

from aiohttp.test_utils import TestClient, TestServer
from history import create_app, open_store, upload


class TokenHistory(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.path = Path(scratch.name) / "history.db"
        db = open_store(self.path)
        self.addCleanup(db.close)
        peers = {"laptop": "127.0.0.1", "server": "127.0.0.1", "offline": "192.0.2.1"}
        self.client = TestClient(TestServer(create_app(db, peers, "server")))
        self.addAsyncCleanup(self.client.close)
        await self.client.start_server()
        self.today = date.today()
        self.row = {"date": self.today.isoformat(), "source": "omp", "provider": "claude", "model": "opus",
                        "input": 10, "output": 5, "cache_read": 70, "cache_write": 15, "unclassified": 0}

    async def history(self):
        async with self.client.get("/v1/history/laptop") as response:
            self.assertEqual(response.status, 200)
            return await response.json()

    async def test_merge_hosts_retry_partial_and_backfill(self):
        first = self.today - timedelta(days=29)
        archive = dict(self.row, date=(first - timedelta(days=1)).isoformat())
        codex = dict(self.row, date=first.isoformat(), provider="codex", source="codex")
        url = str(self.client.make_url("/v1/history/laptop"))
        for _ in range(2):
            await upload(url, {"rows": [self.row, codex, archive], "missing": []})
        await upload(url, {"rows": [dict(self.row, model="corrected", output=9)], "missing": ["codex"]})
        weekly = {"date": self.row["date"], "provider": "claude", "used": 35, "unattributed": 2, "fetched": 123}
        await upload(str(self.client.make_url("/v1/history/server")),
                     {"rows": [self.row, dict(self.row, source="claude")], "missing": [], "weekly": [weekly]})
        result = await self.history()
        self.assertEqual(len(result["days"]), 30)
        self.assertEqual(result["days"][0]["date"], first.isoformat())
        self.assertEqual(result["days"][0]["usage"][0]["provider"], "codex")
        self.assertEqual(result["days"][1]["usage"], [])
        today = result["days"][-1]
        self.assertEqual(sorted((r["host"], r["source"], r["output"]) for r in today["usage"]),
                         [("laptop", "omp", 9), ("server", "claude", 5), ("server", "omp", 5)])
        self.assertEqual(today["quotas"], [{"provider": "claude", "used": 35, "unattributed": 2}])
        hosts = {h["name"]: h for h in result["hosts"]}
        self.assertIsNone(hosts["offline"]["updated"])
        self.assertEqual(hosts["laptop"]["missing"], ["codex"])
        with closing(open_store(self.path)) as db:
            self.assertEqual(db.execute("SELECT output FROM usage WHERE date = ?", (archive["date"],)).fetchone()[0], 5)

    async def test_wrong_peer_and_non_broker_quota_are_rejected(self):
        payload = {"rows": [self.row], "missing": []}
        for host in ("offline", "unknown"):
            async with self.client.put(f"/v1/history/{host}", json=payload) as response:
                self.assertEqual(response.status, 403)
            async with self.client.get(f"/v1/history/{host}") as response:
                self.assertEqual(response.status, 403)
        async with self.client.put("/v1/history/laptop", json=dict(payload, weekly=[{}])) as response:
            self.assertEqual(response.status, 403)
        self.assertEqual((await self.history())["days"][-1]["usage"], [])

    async def test_invalid_upload_cannot_partially_replace_a_day(self):
        url = "/v1/history/laptop"
        await upload(str(self.client.make_url(url)), {"rows": [self.row], "missing": []})
        for change in ({"input": -1}, {"output": True}, {"date": "bad"}, {"source": "web"}, {"model": None}):
            rows = [dict(self.row, output=1000), dict(self.row, **change)]
            async with self.client.put(url, json={"rows": rows, "missing": []}) as response:
                self.assertEqual(response.status, 400)
        self.assertEqual((await self.history())["days"][-1]["usage"][0]["output"], 5)
