import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


CLI = (
    sys.executable, "-c",
    "import runpy, sys, time; now = int(sys.argv.pop(2)); time.time_ns = lambda: now * 10**6; "
    "sys.argv.pop(0); runpy.run_path(sys.argv[0], run_name='__main__')",
    str(Path(__file__).with_name("omp_usage.py")),
)
NOW = 1_796_000_000_000
RESET = NOW + 3_600_000
CODEX = "openai-codex"
CLAUDE = "anthropic"
MISSING = {"chatgpt": None, "claude": None}


def limit(id_, window, fraction=None, *, reset=RESET, unit="percent", **amount):
    if fraction is not None:
        amount["usedFraction"] = fraction
    return {
        "id": id_, "label": "not-for-the-widget@example.test",
        "amount": {"unit": unit, **amount},
        "scope": {"provider": id_.split(":")[0], "orgId": "not-for-the-widget"},
        "window": {"id": window, "label": "not-for-the-widget", "resetsAt": reset},
    }


def report(provider, *limits, fetched=NOW, grants=None):
    result = {
        "provider": provider, "fetchedAt": fetched, "limits": limits,
        "metadata": {"email": "no*", "credentialId": 1234, "accountId": "not-for-the-widget"},
    }
    if grants is not None:
        result["resetCredits"] = grants
    return result


def meter(label, percent):
    return {"label": label, "used": percent, "resetAt": RESET / 1000}


class OmpUsage(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.omp = self.root / "omp fixture"
        self.omp.write_text(f"#!{sys.executable}\n" """\
import os
from pathlib import Path
import sys
if sys.argv[1:] != ["usage", "--json", "--redact", "--no-extensions"] or os.environ.get("OMP_EVAL_WORKER") != "1":
    sys.exit(2)
sys.stderr.write("not-for-the-widget@example.test")
path = Path(__file__).with_name("response.json")
if path.exists():
    sys.stdout.buffer.write(path.read_bytes())
    sys.exit(0)
sys.exit(1)
""")
        self.omp.chmod(0o755)
        self.response = self.root / "response.json"

    def run_cli(self, omp=None):
        result = subprocess.run([*CLI, str(NOW), str(self.omp if omp is None else omp)],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        return json.loads(result.stdout)

    def collect(self, *reports, unreported=()):
        self.response.write_text(json.dumps({"generatedAt": NOW, "reports": reports, "accountsWithoutUsage": unreported}))
        return self.run_cli()

    def test_reads_both_providers_and_keeps_saved_resets_separate_from_window_timers(self):
        codex = report(CODEX,
                       limit(f"{CODEX}:primary", "5h", 0, used=0, remaining=100),
                       limit(f"{CODEX}:secondary", "7d", 0.25),
                       limit(f"{CODEX}:spark:primary", "5h", 0.5),
                       limit(f"{CODEX}:spend-cap", "spend-cap", 1, unit="credits", remaining=0),
                       grants={"availableCount": 0})
        # Wallet balance is not a normalized field; the spend cap is a separate meter.
        codex["raw"] = {"credits": {"balance": "489.25"}}
        claude = report(CLAUDE,
                        limit(f"{CLAUDE}:5h", "5h", 0.125),
                        limit(f"{CLAUDE}:7d", "7d", 0.5),
                        limit(f"{CLAUDE}:7d:fable", "7d", 0.875),
                        grants={"availableCount": 3, "redeemableCount": 0,
                                "reason": "not-for-the-widget", "nextCreditId": "not-for-the-widget"})
        self.assertEqual(self.collect(codex, claude), {
            "chatgpt": {"groups": [{"label": "", "windows": [
                meter("5h", 0), meter("Weekly", 25), meter("Spark 5h", 50),
                {"label": "Spend-cap credits", "remaining": 0, "resetAt": RESET / 1000},
            ]}], "details": [{"label": "Saved resets", "value": "0"}]},
            "claude": {"groups": [{"label": "", "windows": [
                meter("5h", 12.5), meter("Weekly", 50), meter("Fable / Mythos weekly", 87.5),
            ]}], "details": [{"label": "Saved resets", "value": "3 (0 usable now)"}]},
        })

    def test_keeps_reports_separate_even_when_redacted_identities_match(self):
        first = report(CODEX, limit(f"{CODEX}:primary", "7d", 0.125), grants={"availableCount": 2})
        second = report(CODEX, limit(f"{CODEX}:primary", "5h", 0.875), grants={"availableCount": 0})
        self.assertEqual(self.collect(first, second, unreported=[{"provider": CODEX, "email": "no*"}]), {
            "chatgpt": {
                "groups": [{"label": "Account 1", "windows": [meter("Weekly", 12.5)]},
                           {"label": "Account 2", "windows": [meter("5h", 87.5)]}],
                "details": [{"label": "Account 1 · Saved resets", "value": "2"},
                            {"label": "Account 2 · Saved resets", "value": "0"}],
            },
            "claude": None,
        })

    def test_skips_stale_reports_expired_windows_and_unmeasured_rows(self):
        stale = report(CODEX, limit(f"{CODEX}:primary", "5h", 0), fetched=NOW - 15 * 60_000,
                       grants={"availableCount": 3})
        future = report(CODEX, limit(f"{CODEX}:secondary", "7d", 0), fetched=NOW + 1)
        fresh = report(CLAUDE,
                       limit(f"{CLAUDE}:5h", "5h", 0.75, reset=NOW),
                       limit(f"{CLAUDE}:7d", "7d", True, reset=None, remaining=100),
                       limit(f"{CLAUDE}:7d:fable", "7d", 0.5, reset=None))
        self.assertEqual(self.collect(stale, future, fresh), {
            "chatgpt": None,
            "claude": {"groups": [{"label": "", "windows": [{"label": "Fable / Mythos weekly", "used": 50}]}],
                       "details": []},
        })

    def test_removes_expired_grants_without_turning_missing_into_zero(self):
        expired = report(CLAUDE, grants={"availableCount": 3, "redeemableCount": 2, "credits": [
            {"id": "not-for-the-widget", "remainingCount": 2, "usable": True, "status": "available",
             "expiresAt": "2026-01-01T00:00:00.000Z"},
            {"remainingCount": 1, "usable": False, "status": "paused", "expiresAt": "2027-01-01T00:00:00.000Z"},
        ]})
        missing = report(CODEX, grants={"eligible": False, "reason": "not-for-the-widget"})
        self.assertEqual(self.collect(missing, expired), {
            "chatgpt": None,
            "claude": {"groups": [], "details": [{"label": "Saved resets", "value": "1 (0 usable now)"}]},
        })

    def test_unavailable_cli_output_is_quiet(self):
        self.assertEqual(self.run_cli(), MISSING)  # Nonzero status and diagnostic on stderr.
        self.response.write_bytes(b"not JSON: not-for-the-widget\xff")
        self.assertEqual(self.run_cli(), MISSING)
        self.assertEqual(self.run_cli(self.root / "not-installed"), MISSING)


if __name__ == "__main__":
    unittest.main()
