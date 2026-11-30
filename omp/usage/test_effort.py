import gzip
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from aiohttp.test_utils import TestClient, TestServer
from effort import create_app, open_store
from opentelemetry.proto.collector.trace.v1.trace_service_pb2 import (
    ExportTraceServiceRequest,
)
from track import read_effort


class EffortTracking(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.db = Path(scratch.name) / "effort.db"

        db = open_store(self.db)
        self.addCleanup(db.close)
        self.client = TestClient(TestServer(create_app(db)))
        self.addAsyncCleanup(self.client.close)
        await self.client.start_server()

    def add_span(self, spans, span_id, effort, reasoning, *, operation="chat", model="gpt-6.2-sol"):
        span = spans.add(trace_id=b"t" * 16, span_id=span_id.to_bytes(8))
        fields = {
            "gen_ai.operation.name": operation,
            "gen_ai.provider.name": "openai",
            "gen_ai.request.model": model,
            "omp.gen_ai.request.reasoning.effort": effort,
            "gen_ai.usage.input_tokens": 120,
            "gen_ai.usage.cache_read.input_tokens": 50,
            "gen_ai.usage.cache_creation.input_tokens": 20,
            "gen_ai.usage.output_tokens": 30,
            "gen_ai.usage.reasoning.output_tokens": reasoning,
            "gen_ai.input.messages": "private-prompt-should-not-be-stored",
        }
        for key, value in fields.items():
            if value is None:
                continue
            attribute = span.attributes.add(key=key)
            if isinstance(value, str):
                attribute.value.string_value = value
            else:
                attribute.value.int_value = value

    async def send(self, payload, compressed=False):
        headers = {"Content-Type": "application/x-protobuf"}
        body = payload.SerializeToString()
        if compressed:
            headers["Content-Encoding"] = "gzip"
            body = gzip.compress(body)

        async def chunks():
            yield body[:5]
            yield body[5:]

        async with self.client.post("/v1/traces", data=chunks(), headers=headers) as response:
            self.assertEqual(response.status, 200)

    async def test_split_levels_deduplicate_and_keep_unknown_reasoning(self):
        payload = ExportTraceServiceRequest()
        scopes = payload.resource_spans.add().scope_spans
        scopes.add().scope.name = "instrumented-child"
        self.add_span(scopes[0].spans, 7, "high", 12)
        local = scopes.add()
        local.scope.name = "@oh-my-pi/pi-agent-core"
        spans = local.spans
        self.add_span(spans, 1, "high", 12)
        self.add_span(spans, 2, "high", None)
        self.add_span(spans, 3, "medium", 0)
        self.add_span(spans, 4, None, None)
        self.add_span(spans, 5, "high", 8, model="gpt-6.2-astra")
        self.add_span(spans, 6, "high", 12, operation="other")
        await self.send(payload)
        await self.send(payload, compressed=True)
        rows = read_effort(self.db)
        self.assertEqual(rows, [
            ("openai", "gpt-6.2-astra", "high", 1, 0, 50, 50, 20, 30, 8),
            ("openai", "gpt-6.2-sol", "high", 2, 1, 100, 100, 40, 60, 12),
            ("openai", "gpt-6.2-sol", "medium", 1, 0, 50, 50, 20, 30, 0),
            ("openai", "gpt-6.2-sol", "unknown", 1, 1, 50, 50, 20, 30, None),
        ])

        def run_cli(mode):
            return subprocess.run(
                [sys.executable, str(Path(__file__).with_name("track.py")), "--state-dir", str(self.db.parent), mode],
                check=True, capture_output=True, text=True, timeout=5,
            ).stdout

        usage_file = self.db.with_name("usage.prom")
        usage_file.write_text("omp_quota_used_percent 50\n")
        run_cli("collect-effort")
        export = usage_file.read_text()
        self.assertNotIn("omp_quota_used_percent", export)
        self.assertIn("omp_effort_collection_timestamp_seconds ", export)
        self.assertIn('model="gpt-6.2-sol",effort="high",kind="output"} 60', export)
        self.assertIn('model="gpt-6.2-sol",effort="high",kind="reasoning_output"} 12', export)
        self.assertIn('model="gpt-6.2-sol",effort="medium",kind="reasoning_output"} 0', export)
        self.assertNotIn('effort="unknown",kind="reasoning_output"', export)
        self.assertIn('model="gpt-6.2-sol",effort="high",reasoning="unknown"} 1', export)
        report = run_cli("report")
        self.assertIn("This machine, since trace collection began:", report)
        self.assertIn("Reasoning within output: 12 reported. Unknown on 1/2 calls.", report)
        self.db.with_name("usage.json").write_text('{"collected": 0, "quotas": []}')
        stale_report = run_cli("report")
        self.assertIn("OMP subscription quota collection is stale.", stale_report)
        self.assertIn(report, stale_report)
        self.assertNotIn(b"private-prompt-should-not-be-stored", self.db.with_suffix(".db-wal").read_bytes())


if __name__ == "__main__":
    unittest.main()
