import argparse
import sqlite3
from contextlib import closing
from pathlib import Path

from aiohttp import web
from google.protobuf.message import DecodeError
from opentelemetry.proto.collector.trace.v1.trace_service_pb2 import (
    ExportTraceServiceRequest,
)

MAX_BODY_BYTES = 8 * 1024 * 1024
STORE = web.AppKey("store", sqlite3.Connection)
ATTRIBUTES = {
    "gen_ai.operation.name": ("operation", "string_value"),
    "gen_ai.provider.name": ("provider", "string_value"),
    "gen_ai.request.model": ("model", "string_value"),
    "omp.gen_ai.request.reasoning.effort": ("effort", "string_value"),
    "gen_ai.usage.input_tokens": ("input", "int_value"),
    "gen_ai.usage.output_tokens": ("output", "int_value"),
    "gen_ai.usage.cache_read.input_tokens": ("cache_read", "int_value"),
    "gen_ai.usage.cache_creation.input_tokens": ("cache_write", "int_value"),
    "gen_ai.usage.reasoning.output_tokens": ("reasoning", "int_value"),
}


def usage_spans(request):
    for resource in request.resource_spans:
        for scope in resource.scope_spans:
            if scope.scope.name != "@oh-my-pi/pi-agent-core":
                continue
            for span in scope.spans:
                fields = {}
                for attribute in span.attributes:
                    field = ATTRIBUTES.get(attribute.key)
                    if field and attribute.value.WhichOneof("value") == field[1]:
                        fields[field[0]] = getattr(attribute.value, field[1])
                if (fields.get("operation") != "chat" or not fields.get("provider") or not fields.get("model")
                        or "input" not in fields or "output" not in fields
                        or len(span.trace_id) != 16 or len(span.span_id) != 8):
                    continue
                cache_read = fields.get("cache_read", 0)
                cache_write = fields.get("cache_write", 0)
                input_tokens = fields["input"] - cache_read - cache_write
                output_tokens = fields["output"]
                if min(input_tokens, cache_read, cache_write, output_tokens) < 0:
                    continue
                reasoning = fields.get("reasoning")
                if reasoning is not None and not 0 <= reasoning <= output_tokens:
                    reasoning = None
                yield span.trace_id + span.span_id, (
                    fields["provider"], fields["model"], fields.get("effort") or "unknown",
                    int(reasoning is None), input_tokens, cache_read, cache_write, output_tokens, reasoning,
                )


def open_store(path):
    path.touch(mode=0o600, exist_ok=True)
    db = sqlite3.connect(path)
    db.executescript("""
        PRAGMA journal_mode = WAL;
        CREATE TABLE IF NOT EXISTS seen (
            id BLOB PRIMARY KEY NOT NULL,
            received INTEGER NOT NULL DEFAULT (unixepoch())
        );
        CREATE INDEX IF NOT EXISTS seen_received ON seen(received);
        CREATE TABLE IF NOT EXISTS effort_usage (
            provider TEXT NOT NULL,
            model TEXT NOT NULL,
            effort TEXT NOT NULL,
            requests INTEGER NOT NULL,
            unknown_reasoning INTEGER NOT NULL,
            input INTEGER NOT NULL,
            cache_read INTEGER NOT NULL,
            cache_write INTEGER NOT NULL,
            output INTEGER NOT NULL,
            reasoning_output INTEGER,
            PRIMARY KEY (provider, model, effort)
        ) WITHOUT ROWID;
    """)
    return db


def record(db, request):
    with db:
        db.execute("DELETE FROM seen WHERE received < unixepoch() - 86400")
        for key, usage in usage_spans(request):
            if not db.execute("INSERT OR IGNORE INTO seen(id) VALUES (?)", (key,)).rowcount:
                continue
            db.execute("""
                INSERT INTO effort_usage VALUES (?, ?, ?, 1, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(provider, model, effort) DO UPDATE SET
                    requests = requests + 1,
                    unknown_reasoning = unknown_reasoning + excluded.unknown_reasoning,
                    input = input + excluded.input,
                    cache_read = cache_read + excluded.cache_read,
                    cache_write = cache_write + excluded.cache_write,
                    output = output + excluded.output,
                    reasoning_output = CASE WHEN excluded.reasoning_output IS NULL THEN reasoning_output
                                            ELSE coalesce(reasoning_output, 0) + excluded.reasoning_output END
            """, usage)


async def receive(request):
    try:
        batch = ExportTraceServiceRequest.FromString(await request.read())
    except DecodeError as error:
        raise web.HTTPBadRequest(text="Invalid OTLP trace batch") from error
    record(request.app[STORE], batch)
    return web.Response(body=b"", content_type="application/x-protobuf")


def create_app(db):
    app = web.Application(client_max_size=MAX_BODY_BYTES)
    app[STORE] = db
    app.router.add_post("/v1/traces", receive)
    return app


def main():
    parser = argparse.ArgumentParser(description="Record OMP thinking-level usage from local OTLP traces.")
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("db", type=Path)
    args = parser.parse_args()
    with closing(open_store(args.db)) as db:
        web.run_app(create_app(db), host="127.0.0.1", port=args.port, access_log=None)


if __name__ == "__main__":
    main()
