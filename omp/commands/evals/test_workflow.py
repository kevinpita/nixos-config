"""Run with python3 omp/commands/evals/test_workflow.py. No provider credentials required."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from worker import verify

COMMANDS = Path(__file__).resolve().parents[1]
CLI = [sys.executable, str(COMMANDS / "evals/cli.py")]


class Provider(BaseHTTPRequestHandler):
    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        messages = json.dumps(data["messages"])
        if "User selection: create smoke" in messages:
            answer = "Suite authoring command loaded"
        elif "private-key-for-grader" in messages:
            answer = "Grading key leaked"
        elif "Return the long form" in messages:
            answer = "Paris, France"
        else:
            answer = "Paris"
        events = []
        stop = "length" if "Stop at the token limit." in messages else "stop"
        for delta, finish in [({"role": "assistant", "content": answer}, None), ({}, stop)]:
            event = {"id": "local-run", "object": "chat.completion.chunk", "created": 1,
                     "model": data["model"], "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
            events.append("data: " + json.dumps(event))
        body = ("\n\n".join([*events, "data: [DONE]", ""]) + "\n").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class Workflow(unittest.TestCase):
    def test_anthropic_served_ids(self):
        name = "claude-haiku-4-5"
        model = "anthropic/" + name
        with tempfile.TemporaryDirectory() as tmp:
            transcript = Path(tmp) / "transcript.jsonl"
            for served, status in [
                ("claude-haiku-4-5-20251001", "completed"),
                ("anthropic/claude-haiku-4-5-20251001", "completed"),
                ("numbat-v6-internal", "unverified"),
                ("claude-opus-5", "mismatch"),
            ]:
                with self.subTest(served=served):
                    turn = {"role": "assistant", "provider": "anthropic", "model": name,
                            "upstreamModel": served, "stopReason": "stop", "content": [{"type": "text", "text": "42"}]}
                    transcript.write_text("\n".join(map(json.dumps, [{"type": "session"},
                        {"type": "message_end", "message": turn}, {"type": "agent_end", "isTerminal": True}])))
                    result = verify(transcript, "anthropic", name, model, {})
                    self.assertEqual(result["status"], status)
                    if status != "mismatch":
                        self.assertEqual(result["answer"], "42")
                    if status != "completed":
                        self.assertIn(served, result["error"])

    def test_local_comparison(self):
        with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(("127.0.0.1", 0), Provider) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.shutdown)
            root = Path(tmp)
            agent = root / "home/.omp/agent"
            agent.mkdir(parents=True)
            (agent / "commands").symlink_to(COMMANDS)
            model_id = "gpt-4o-mini"
            model = f"eval-local/{model_id}"
            (agent / "models.yml").write_text(json.dumps({"providers": {"eval-local": {
                "baseUrl": f"http://127.0.0.1:{server.server_port}/v1", "apiKey": "local-only",
                "api": "openai-completions", "models": [{"id": model_id, "name": "Local test"}]
            }}}))
            env = {"PATH": os.environ["PATH"], "HOME": str(root / "home"), "PI_CODING_AGENT_DIR": str(agent),
                   "XDG_STATE_HOME": str(root / "state"), "PYTHONDONTWRITEBYTECODE": "1", "TERM": "dumb",
                   "OMP_AUTH_BROKER_URL": ""}

            def run(args, ok=True):
                result = subprocess.run(args, cwd=root, env=env, text=True, capture_output=True, timeout=55)
                self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
                return result.stdout

            self.assertIn(model, run([*CLI, "models"]).splitlines())
            reply = run(["omp", "-p", "--no-session", "--no-title", "--model", model, "/eval create smoke"])
            self.assertIn("Suite authoring command loaded", reply)
            suite = {"skill_name": "capitals", "variants": {"base": "", "new": "Return the long form.", "cut": "Stop at the token limit."},
                     "evals": [{"id": 1, "prompt": "Name the capital of France.", "expected_output": "Paris",
                                "files": {"notes/place.txt": "France"}, "expectations": ["private-key-for-grader"]}]}
            draft = root / "draft.json"
            draft.write_text(json.dumps(suite))
            path = Path(run([*CLI, "save", "capitals", draft]).strip())
            run([*CLI, "save", "capitals", draft], ok=False)
            args = [*CLI, "plan", "capitals", "--model", model, "--model", "missing-provider/unavailable", "--trials", "1"]
            plan, *_, size = run(args).splitlines()
            self.assertTrue(size.endswith("= 6 runs"), size)
            path.unlink()  # The approved snapshot, not the working copy, must drive all trials.
            run([*CLI, "run", plan])
            run([*CLI, "run", plan], ok=False)
            for index, expected in enumerate(["Paris", None, "Paris, France", None], 1):
                folder = Path(plan) / "trials" / f"trial-{index:04}"
                record = json.loads((folder / "result.json").read_text())
                if expected is None:
                    self.assertEqual(record["status"], "not run", record)
                    continue
                self.assertEqual(record, {"status": "completed", "answer": expected})
                self.assertEqual((folder / "work/notes/place.txt").read_text(), "France")
                (folder / "grading.json").write_text(json.dumps({"expectations": [
                    {"text": "private-key-for-grader", "passed": index == 3, "evidence": expected}]}))
            cut = json.loads((Path(plan) / "trials/trial-0005/result.json").read_text())
            self.assertEqual(cut["status"], "failed", cut)
            report = run([*CLI, "report", plan])
            self.assertIn("FAIL: private-key-for-grader (Paris)", report)
            self.assertIn("PASS: private-key-for-grader (Paris, France)", report)
            self.assertEqual(report.count("not run:"), 3)
            self.assertIn("failed:", report)
            grade = Path(plan) / "trials/trial-0001/grading.json"
            grade.write_text(json.dumps({"expectations": [{"text": "private-key-for-grader", "passed": True}]}))
            run([*CLI, "report", plan], ok=False)
            suite["evals"][0]["files"] = {"../answer-key": "outside the workspace"}
            draft.write_text(json.dumps(suite))
            run([*CLI, "save", "capitals", draft], ok=False)
            self.assertFalse(path.exists())


if __name__ == "__main__":
    unittest.main()
