import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from contextlib import closing
from datetime import date, datetime, timedelta


CLI = Path(__file__).with_name("token_history.py")


class TokenHistory(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.omp = self.root / "omp"
        self.ccusage = self.root / "ccusage"
        self.today = date.today()

    def run_cli(self):
        result = subprocess.run(
            [sys.executable, CLI, self.omp, self.ccusage], env=dict(os.environ, HOME=str(self.root)),
            capture_output=True, text=True, check=True, timeout=3,
        )
        self.assertEqual(result.stderr, "")
        return json.loads(result.stdout)

    def test_calendar_days_include_today_and_keep_providers_separate(self):
        self.omp.write_text(f"#!{sys.executable}\nimport sys\nassert sys.argv[1:] == ['stats', '--summary']\n")
        self.omp.chmod(0o755)
        start = self.today - timedelta(days=29)
        first = int(datetime.combine(start, datetime.min.time()).timestamp() * 1000)
        (self.root / ".omp").mkdir()
        with closing(sqlite3.connect(self.root / ".omp/stats.db")) as db:
            db.execute("CREATE TABLE messages (timestamp INTEGER, provider TEXT, total_tokens INTEGER)")
            db.executemany("INSERT INTO messages VALUES (?, ?, ?)", [
                (first - 1, "anthropic", 500), (first, "anthropic", 30), (first + 1, "anthropic", 12),
                (first, "openai-codex", 7), (first, "antigravity-cli", 100),
            ])
            db.commit()
        data = {"daily": [{"date": self.today.isoformat(), "totalTokens": 123}]}
        self.ccusage.write_text(f"#!{sys.executable}\nimport sys\n"
                                "assert sys.argv[1:] == ['antigravity', 'daily', '--offline', '--json']\n"
                                f"print({json.dumps(data)!r})\n")
        self.ccusage.chmod(0o755)
        result = self.run_cli()
        self.assertEqual(result["missing"], [])
        self.assertEqual(len(result["days"]), 30)
        self.assertEqual(result["days"][0], {"date": start.isoformat(), "claude": 42, "codex": 7})
        self.assertEqual(result["days"][1], {"date": (start + timedelta(days=1)).isoformat()})
        self.assertEqual(result["days"][-1], {"date": self.today.isoformat(), "antigravity": 123})

        self.ccusage.unlink()
        partial = self.run_cli()
        self.assertEqual(partial["missing"], ["Antigravity"])
        self.assertEqual(partial["days"][0], result["days"][0])


if __name__ == "__main__":
    unittest.main()
