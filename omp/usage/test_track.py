from datetime import datetime
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest


CLI = (
    sys.executable, "-c",
    "import runpy, sys, time; now = int(sys.argv.pop(2)); time.time_ns = lambda: now * 10**6; "
    "sys.argv.pop(0); runpy.run_path(sys.argv[0], run_name='__main__')",
    str(Path(__file__).with_name("track.py")),
)
MINUTE = 60_000
CLAUDE = "anthropic"
CODEX = "openai-codex"
FABLE = "anthropic:7d:fable"


class Tracking(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.db = self.root / "agent.db"
        self.omp = self.root / "omp"
        self.omp.write_text(f"#!{sys.executable}\nfrom pathlib import Path\nprint(Path(__file__).with_name('response.json').read_text())\n")
        self.omp.chmod(0o755)
        with sqlite3.connect(self.db) as db:
            db.executescript("""
                CREATE TABLE clients (install_id, hostname);
                INSERT INTO clients VALUES ('local', 'minidesk'), ('remote', 'laptop'), ('anonymous', NULL);
                CREATE TABLE client_usage (
                    install_id, provider, model, requests, input_tokens, cache_read_tokens,
                    cache_write_tokens, output_tokens
                );
            """)
        self.now = 1_796_000_000_000
        self.reset = self.now + 2 * 24 * 60 * MINUTE

    def run_cli(self, *args, status=0, now=None):
        result = subprocess.run([*CLI, str(self.now if now is None else now), "--state-dir", str(self.root), *args],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return result.stdout

    def quota(self, provider, used, minutes=0, *, window=None, tier=None, reset=None, account=1):
        return {
            "provider": provider, "fetchedAt": self.now - minutes * MINUTE,
            "metadata": {"credentialId": account, "email": "do-not-export@example.com"},
            "limits": [{
                "id": window or ("openai-codex:primary" if provider == CODEX else "anthropic:7d"),
                "label": "Weekly Fable" if tier == "fable" else "Weekly",
                "amount": {"unit": "percent", "usedFraction": used},
                "window": {"resetsAt": self.reset if reset is None else reset},
                "scope": {"shared": tier in (None, "spark"), "tier": tier,
                          "modelId": "bengalfox" if tier == "spark" else None},
            }],
        }

    def collect(self, *reports, unreported=(), now=None):
        (self.root / "response.json").write_text(json.dumps({"reports": reports, "accountsWithoutUsage": unreported}))
        self.run_cli("collect", "--omp", str(self.omp), "--db", str(self.db), "--hostname", "minidesk", now=now)
        return (self.root / "broker.prom").read_text()

    def record(self, install, model="claude-fable-5-2", provider=CLAUDE):
        with sqlite3.connect(self.db) as db:
            db.execute("INSERT INTO client_usage VALUES (?, ?, ?, 3, 100000, 600000, 100000, 200000)", (install, provider, model))

    def test_cached_sample_does_not_move_baseline(self):
        earlier = self.quota(CLAUDE, .30, minutes=5, window=FABLE, tier="fable")
        self.collect(earlier, now=self.now - 5 * MINUTE)
        self.record("local", model="claude-mythos-5")
        self.record("remote", model="claude-opus-5-5")
        self.collect(earlier)
        metrics = self.collect(self.quota(CLAUDE, .32, window=FABLE, tier="fable"))
        self.assertIn('recorded_activity="this_machine"} 2.0', metrics)
        self.assertIn('omp_quota_observed_points_per_million_tokens{provider="anthropic",account="1",window="anthropic:7d:fable",label="Weekly Fable"} 2.0', metrics)
        self.assertIn('model="claude-mythos-5",origin="this_machine",kind="cache_read"} 600000', metrics)
        self.assertIn('model="claude-opus-5-5",origin="other_machine"} 3', metrics)
        report = self.run_cli("report")
        self.assertIn("Weekly Fable: 68% left", report)
        self.assertIn("3 recorded requests, 1,000,000 tokens", report)
        self.assertIn("Not a conversion rate", report)
        self.assertNotIn("do-not-export", metrics + report + (self.root / "usage.json").read_text())

    def test_distinguishes_reported_and_unattributed_activity(self):
        for installs, expected in (((), "unattributed"), (("remote",), "other_machine"),
                                   (("anonymous",), "unknown_host"), (("local", "remote"), "mixed")):
            with self.subTest(installs=installs):
                self.collect(self.quota(CODEX, .10, minutes=5), now=self.now - 5 * MINUTE)
                for install in installs:
                    self.record(install, model="gpt-6.2-sol", provider=CODEX)
                metrics = self.collect(self.quota(CODEX, .12))
                self.assertIn(f'recorded_activity="{expected}"}} 2.0', metrics)
                self.assertNotIn("omp_quota_observed_points_per_million_tokens{", metrics)

    def test_weekly_history_counts_unmatched_changes_once(self):
        def report(used, minutes):
            codex = self.quota(CODEX, used, minutes)
            codex["limits"][0]["window"]["id"] = "7d"
            return codex

        self.collect(report(.30, 5), now=self.now - 5 * MINUTE)
        self.collect(report(.32, 0))
        self.collect(report(.32, 0))
        self.record("remote", model="gpt-6.3-astra", provider=CODEX)
        self.collect(report(.35, -5), self.quota(CLAUDE, .4, -5, window=FABLE), now=self.now + 5 * MINUTE)
        weekly = json.loads((self.root / "usage.json").read_text())["weekly"]
        self.assertEqual(len(weekly), 1)
        self.assertEqual(weekly[0]["provider"], "codex")
        self.assertEqual(weekly[0]["used"], 35)
        self.assertEqual(weekly[0]["unattributed"], 2)

    def test_weekly_history_prunes_old_entries(self):
        day_ms = 24 * 60 * MINUTE
        timestamps = [self.now, self.now + 50 * day_ms, self.now + 91 * day_ms]
        for idx, ts in enumerate(timestamps):
            self.now = ts
            self.reset = ts + 2 * day_ms
            codex = self.quota(CODEX, 0.1 * (idx + 1))
            codex["limits"][0]["window"]["id"] = "7d"
            self.collect(codex, now=ts)
        weekly = json.loads((self.root / "usage.json").read_text())["weekly"]
        expected_dates = {datetime.fromtimestamp(ts / 1000).date().isoformat() for ts in timestamps[1:]}
        self.assertEqual({row["date"] for row in weekly}, expected_dates)

    def test_changed_and_expired_windows(self):
        self.collect(self.quota(CLAUDE, .90, minutes=5, reset=self.reset - 24 * 60 * MINUTE), now=self.now - 5 * MINUTE)
        self.record("remote")
        metrics = self.collect(self.quota(CLAUDE, .92))
        self.assertNotIn("omp_quota_increase_percentage_points{", metrics)
        metrics = self.collect(self.quota(CLAUDE, .95, reset=self.now - 1))
        self.assertNotIn("omp_quota_used_percent{", metrics)
        self.assertIn("anthropic: no fresh quota data", self.run_cli("report", status=1))

    def test_multiple_accounts_have_quota_but_no_attribution(self):
        unreported = [{"provider": CODEX}]
        self.collect(self.quota(CODEX, .30, minutes=5), unreported=unreported, now=self.now - 5 * MINUTE)
        self.record("local", model="gpt-6.2-sol", provider=CODEX)
        metrics = self.collect(self.quota(CODEX, .35), unreported=unreported)
        self.assertIn('label="Codex Weekly"} 35.0', metrics)
        self.assertNotIn("omp_quota_increase_percentage_points{", metrics)

    def test_cached_quota_freshness_does_not_prove_aligned_usage(self):
        self.collect(self.quota(CLAUDE, .30, minutes=5))
        self.record("local")
        metrics = self.collect(self.quota(CLAUDE, .32))
        self.assertIn('label="Weekly"} 32.0', metrics)
        self.assertNotIn("omp_quota_increase_percentage_points{", metrics)

    def test_codex_spark_and_chat_compare_separate_activity(self):
        spark = "openai-codex:spark:primary"

        def codex_report(used, minutes):
            report = self.quota(CODEX, used, minutes)
            report["limits"] += self.quota(CODEX, used, minutes, window=spark, tier="spark")["limits"]
            return report

        self.collect(codex_report(.20, 5), now=self.now - 5 * MINUTE)
        self.record("local", model="gpt-5.3-codex-spark-20261103", provider=CODEX)
        self.record("remote", model="gpt-6.2-sol", provider=CODEX)
        changes = [line for line in self.collect(codex_report(.23, 0)).splitlines()
                   if line.startswith("omp_quota_increase_percentage_points{")]
        self.assertEqual(len(changes), 2)
        self.assertIn('window="openai-codex:primary",label="Codex Weekly",recorded_activity="other_machine"} 3.0', changes[0])
        self.assertIn('window="openai-codex:spark:primary",label="Codex Weekly",recorded_activity="this_machine"} 3.0', changes[1])

    def test_stale_report_does_not_publish_quota(self):
        metrics = self.collect(self.quota(CLAUDE, .30, minutes=16), self.quota(CODEX, 0))
        self.assertNotIn('provider="anthropic"', metrics)
        self.assertIn("openai-codex #1 · Codex Weekly: 100% left", self.run_cli("report"))
        self.assertIn("collection is stale", self.run_cli("report", status=1, now=self.now + 15 * MINUTE))


if __name__ == "__main__":
    unittest.main()
