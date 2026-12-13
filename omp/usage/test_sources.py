import json
import os
import sqlite3
import sys
import tempfile
import unittest
from contextlib import closing
from datetime import date, datetime
from pathlib import Path
from unittest.mock import patch

from sources import collect

TODAY = date(2026, 8, 15)


class Sources(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        env = patch.dict(os.environ, HOME=str(self.root), ANTIGRAVITY_DATA_DIR="cli-only")
        env.start()
        self.addCleanup(env.stop)
        self.omp = self.root / "omp"
        self.omp.write_text(f"#!{sys.executable}\n" + """
import os, sys
from pathlib import Path
assert sys.argv[1:] == ['stats', '--summary']
assert os.environ['OTEL_SDK_DISABLED'] == 'true'
root = Path.home() / '.omp'
(root / 'pending.db').replace(root / 'stats.db')
""")
        self.omp.chmod(0o755)
        self.ccusage = self.root / "ccusage"
        self.ccusage.write_text(f"#!{sys.executable}\n" + """
import os, sys
from pathlib import Path
source = sys.argv[1]
assert sys.argv[2:] == ['daily', '--offline', '--json']
assert 'ANTIGRAVITY_DATA_DIR' not in os.environ
print((Path.home() / source).read_text())
""")
        self.ccusage.chmod(0o755)
        (self.root / ".omp").mkdir()
        self.db = self.root / ".omp/pending.db"
        with closing(sqlite3.connect(self.db)) as db:
            db.execute("""CREATE TABLE messages (
                timestamp, provider, model, input_tokens, output_tokens,
                cache_read_tokens, cache_write_tokens, purpose,
                total_tokens AS (input_tokens + output_tokens + cache_read_tokens + cache_write_tokens)
            )""")
        for source in ("claude", "codex", "antigravity"):
            self.report(source)

    def report(self, source, *days):
        (self.root / source).write_text(json.dumps({"daily": days}))

    def test_sync_includes_old_days_local_midnight_and_all_purposes(self):
        midnight = int(datetime(2026, 8, 16).timestamp() * 1000)
        old = int(datetime(2025, 1, 1, 12).timestamp() * 1000)
        with closing(sqlite3.connect(self.db)) as db:
            db.executemany("INSERT INTO messages VALUES (?, ?, ?, ?, ?, ?, ?, ?)", [
                (old, 'anthropic', 'a', 1, 2, 3, 4, 'advisor'),
                (old, 'openai-codex', 'b', 1, 2, 3, 4, 'aux'),
                (old, 'codex', 'b', 4, 3, 2, 1, 'main'),
                (old, 'google-ai-ultra', 'c', 1, 2, 3, 4, 'main'),
                (old, 'antigravity-cli', 'd', 1, 2, 3, 4, 'main'),
                (old, 'other-provider', 'a', 1, 2, 3, 4, 'main'),
                (midnight - 1, ' ', None, 1, 2, 3, 4, 'main'),
                (midnight, 'anthropic', 'a', 100, 0, 0, 0, 'main'),
            ])
            db.commit()
        result = collect(self.omp, self.ccusage, TODAY)
        self.assertEqual(result['missing'], [])
        self.assertCountEqual(result['rows'], [
            {"date": day, "source": 'omp', "provider": provider, "model": model,
                 "input": i, "output": o, "cache_read": r, "cache_write": w, "unclassified": 0}
            for day, provider, model, i, o, r, w in [
                ('2025-01-01', 'claude', 'a', 1, 2, 3, 4),
                ('2025-01-01', 'codex', 'b', 5, 5, 5, 5),
                ('2025-01-01', 'antigravity', 'c', 1, 2, 3, 4),
                ('2025-01-01', 'antigravity', 'd', 1, 2, 3, 4),
                ('2025-01-01', 'other-provider', 'a', 1, 2, 3, 4),
                ('2026-08-15', 'unknown', 'unknown', 1, 2, 3, 4),
            ]
        ])

    def test_focused_reports_count_each_model_once(self):
        usage = {"inputTokens": 3, "outputTokens": 7, "cacheReadTokens": 30, "cacheCreationTokens": 2}
        day = dict(date='2026-08-15', **usage, totalTokens=42)
        self.report('claude', dict(day, modelBreakdowns=[dict(usage, modelName='a')]))
        self.report('codex', dict(day, models={'b': dict(usage, reasoningOutputTokens=5, totalTokens=42)}))
        self.report('antigravity', {"date": '2025-02-01', "totalTokens": 84, "modelBreakdowns": [
            dict(usage, modelName='c'), dict(usage, modelName='d'),
        ]}, dict(day, date='2026-08-16'))
        result = collect(self.omp, self.ccusage, TODAY)
        self.assertEqual(result['missing'], [])
        self.assertCountEqual(result['rows'], [
            {"date": day, "source": source, "provider": source, "model": model,
                 "input": 3, "output": 7, "cache_read": 30, "cache_write": 2, "unclassified": 0}
            for day, source, model in [
                ('2026-08-15', 'claude', 'a'), ('2026-08-15', 'codex', 'b'),
                ('2025-02-01', 'antigravity', 'c'), ('2025-02-01', 'antigravity', 'd'),
            ]
        ])

    def test_partial_reports_are_not_mistaken_for_empty_or_complete_sources(self):
        self.omp.unlink()
        day = {"date": '2026-08-15', "inputTokens": 3, "outputTokens": 7, "cacheReadTokens": 30, "cacheCreationTokens": 2}
        self.report('claude', day, dict(day, date='2026-08-14', inputTokens=False))
        self.report('codex', day)
        result = collect(self.omp, self.ccusage, TODAY)
        self.assertEqual(result, {'missing': ['omp', 'claude'], 'rows': [
            {"date": '2026-08-15', "source": 'codex', "provider": 'codex', "model": 'unknown',
                 "input": 3, "output": 7, "cache_read": 30, "cache_write": 2, "unclassified": 0},
        ]})

    def test_daily_total_includes_tokens_without_a_reported_category(self):
        model = {"inputTokens": 3, "outputTokens": 7, "cacheReadTokens": 30, "cacheCreationTokens": 2, "modelName": "gemini"}
        self.report("antigravity", {"date": "2026-08-15", "totalTokens": 49, "modelBreakdowns": [model]})
        result = collect(self.omp, self.ccusage, TODAY)
        self.assertEqual([(r["model"], r["unclassified"]) for r in result["rows"]], [("gemini", 0), ("unknown", 7)])

    def test_repeated_model_totals_do_not_inflate_a_snapshot(self):
        day = {"date": '2026-08-15', "inputTokens": 1, "outputTokens": 0, "cacheReadTokens": 2, "cacheCreationTokens": 0}
        self.report('claude', day, day)
        self.assertEqual(collect(self.omp, self.ccusage, TODAY), {'rows': [], 'missing': ['claude']})

    def test_no_logs_is_not_a_failure(self):
        self.assertEqual(collect(self.omp, self.ccusage, TODAY), {'rows': [], 'missing': []})


if __name__ == '__main__':
    unittest.main()
