import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


CLI = Path(__file__).with_name("agy_usage.py")


def envelope(*groups):
    return {
        "status": "SUCCESS",
        "response": "private-account@example.test",
        "command": {"name": "usage", "data": {"groups": groups}},
    }


class AntigravityUsage(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.agy = self.root / "agy"
        opener = self.root / "xdg-open"
        opener.touch(mode=0o755)

    def run_cli(self, stdout, *, stderr="", status=0):
        self.agy.write_text(
            f"#!{sys.executable}\n"
            "import os, shutil, sys\n"
            "assert sys.argv[1:] == ['usage', '--json']\n"
            "assert os.environ.get('AGY_CLI_DISABLE_AUTO_UPDATE') == 'true'\n"
            "assert shutil.which('xdg-open') is None\n"
            "assert os.environ.get('BROWSER') == os.devnull\n"
            "assert 'DISPLAY' not in os.environ and 'WAYLAND_DISPLAY' not in os.environ\n"
            "assert not sys.stdin.read()\n"
            f"sys.stdout.write({stdout!r})\n"
            f"sys.stderr.write({stderr!r})\n"
            f"sys.exit({status})\n"
        )
        self.agy.chmod(0o755)
        result = subprocess.run(
            [sys.executable, CLI, self.agy],
            env=dict(os.environ, PATH=str(self.root), DISPLAY=":0", WAYLAND_DISPLAY="wayland-0"),
            text=True,
            capture_output=True,
            check=True,
            timeout=3,
        )
        self.assertEqual(result.stderr, "")
        return json.loads(result.stdout)

    def test_both_model_pools_keep_their_own_windows(self):
        payload = envelope(
            {"name": "Gemini Models", "buckets": [
                {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.66,
                 "reset_time": "2026-12-10T13:00:00+01:00"},
                {"id": "gemini-5h", "window": "5h", "remaining_fraction": 1,
                 "reset_time": "1970-01-01T00:00:00Z"},
            ]},
            {"name": "Claude and GPT models", "buckets": [
                {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.7525,
                 "reset_time": "0001-01-01T00:00:00Z"},
                {"id": "3p-5h", "window": "5h", "remaining_fraction": 0,
                 "reset_time": "2026-12-10T12:00:00.123Z"},
            ]},
        )
        self.assertEqual(self.run_cli(json.dumps(payload, indent=2)), {"antigravity": {
            "groups": [
                {"label": "Gemini models", "windows": [
                    {"label": "5h", "used": 0},
                    {"label": "7d", "used": 34, "resetAt": 1796904000},
                ]},
                {"label": "Claude / GPT models", "windows": [
                    {"label": "5h", "used": 100, "resetAt": 1796904000},
                    {"label": "7d", "used": 24.75},
                ]},
            ],
            "details": [],
        }})

    def test_count_is_not_a_percentage_and_zero_is_not_missing(self):
        payload = envelope({"name": "Claude and GPT models", "buckets": [
            {"window": "weekly", "remaining_amount": 12},
            {"window": "5h", "remaining_amount": 0},
        ]})
        self.assertEqual(self.run_cli(f"starting up\n{json.dumps(payload)}\n"), {"antigravity": {
            "groups": [{"label": "Claude / GPT models", "windows": [
                {"label": "5h", "remaining": 0},
                {"label": "7d", "remaining": 12},
            ]}],
            "details": [],
        }})

    def test_no_data_does_not_invent_quota_or_copy_labels(self):
        payload = envelope(
            {"name": "Gemini models", "buckets": [
                {"window": "weekly", "disabled": True, "remaining_fraction": 0},
                {"window": "5h", "remaining_amount": False, "remaining_fraction": -0.5},
                {"window": "weekly", "reset_time": "0001-01-01T00:00:00Z"},
                {"window": "unknown", "remaining_fraction": 0},
            ]},
            {"name": "private-account@example.test", "buckets": [
                {"window": "5h", "remaining_fraction": 0.5},
            ]},
        )
        self.assertEqual(self.run_cli(json.dumps(payload)), {"antigravity": None})

    def test_failed_or_signed_out_cli_only_emits_null(self):
        for stdout, status in (
            ("Go to https://accounts.google.com/authorize?code=private-code", 1),
            ('{"status":"ERROR","error":"sign in with private-code"}', 0),
            ('{"status":"SUCCESS","command":{"name":"other","data":{"groups":[]}}}', 0),
        ):
            with self.subTest(status=status):
                self.assertEqual(self.run_cli(stdout, stderr="private-code", status=status), {"antigravity": None})


if __name__ == "__main__":
    unittest.main()
