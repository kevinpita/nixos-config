import json
import os
import re
import signal
import subprocess
import time
from pathlib import Path

from suite import parse_model

TOOLS = "read,write,edit,bash,grep,glob"
TIMEOUT_SECONDS = 30 * 60
PARENT_SESSION_ENV = {
    "CLAUDECODE", "OMP_BASH_SESSION", "OMP_PLUGIN_ROOT", "PI_PANEL_RELAY_URL",
    "PI_SESSION_FILE", "PI_SESSION_ID", "PI_SESSION_ORIGIN", "PI_SUBPATH_REMAPS",
    "PI_TERMINAL_OWNER_PID", "PI_TOOL_CALL_ID",
}


def run_trial(directory: Path, model: str, instructions: str, case: dict) -> dict:
    """Run one case in a fresh headless OMP pinned to `model`; never raises, never prints."""
    diagnostics = {}
    try:
        directory.mkdir(mode=0o700)
    except OSError as exc:
        return {"status": "not run", "error": f"cannot create {directory}: {exc}"}
    try:
        result = trial(directory, model, instructions, case, diagnostics)
    except (OSError, ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as exc:
        status = "failed" if diagnostics.get("started") else "not run"
        result = {"status": status, "error": f"{type(exc).__name__}: {exc}"}
    try:
        (directory / "diagnostics.json").write_text(
            json.dumps(diagnostics, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    except OSError:
        pass
    return result


def trial(directory, model, instructions, case, diagnostics):
    model_id, level = parse_model(model)
    provider, _, name = model_id.partition("/")
    work = directory / "work"
    work.mkdir(mode=0o700)
    for relative, content in (case.get("files") or {}).items():
        path = work / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    # The prompt goes in on stdin: OMP never dispatches stdin as a CLI command,
    # and only a leading "/" would make the session expand it as a command.
    prompt = case["prompt"]
    if prompt.startswith("/"):
        prompt = "\n" + prompt
    # An explicit file, even empty, also stops discovery of the user's APPEND_SYSTEM.md.
    appended = directory / "instructions.md"
    appended.write_text(instructions, encoding="utf-8")
    settings = directory / "settings.yml"
    settings.write_text("advisor:\n  enabled: false\n", encoding="utf-8")

    env = {k: v for k, v in os.environ.items() if k not in PARENT_SESSION_ENV and not k.startswith("PI_TOOL_BRIDGE_")}
    env["OMP_EVAL_WORKER"] = "1"
    argv = [
        "omp", "--print", "--mode=json", f"--model={model_id}",
        *([f"--thinking={level}"] if level else []),
        "--no-tools", f"--tools={TOOLS}", "--no-skills", "--no-rules", "--no-context-files",
        "--no-extensions", "--no-lsp", "--no-pty", "--no-title", "--no-prewalk", "--offline",
        "--no-session", f"--config={settings}", f"--append-system-prompt={appended}",
    ]
    diagnostics["argv"] = argv
    transcript = directory / "transcript.jsonl"
    started = time.monotonic()
    with transcript.open("wb") as out, (directory / "stderr.log").open("wb") as err:
        process = subprocess.Popen(argv, cwd=work, env=env, stdin=subprocess.PIPE, stdout=out,
                                   stderr=err, start_new_session=True)
        diagnostics["started"] = True
        try:
            process.communicate(prompt.encode(), timeout=TIMEOUT_SECONDS)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
    diagnostics["exit_code"] = process.returncode
    diagnostics["seconds"] = round(time.monotonic() - started, 1)
    if process.returncode != 0:
        return {"status": "failed", "error": f"omp exited with {process.returncode}: {stderr_tail(directory)}"}
    return verify(transcript, provider, name, model_id, diagnostics)


def verify(transcript, provider, name, model_id, diagnostics):
    turns = []
    terminal = False
    with transcript.open(encoding="utf-8") as stream:
        for number, line in enumerate(stream, 1):
            event = json.loads(line)
            if number == 1 and event.get("type") != "session":
                raise ValueError("transcript has no session header")
            if event.get("type") == "message_end" and event["message"].get("role") == "assistant":
                turns.append(event["message"])
            elif event.get("type") == "agent_end":
                terminal = event.get("isTerminal") is True
    if not turns:
        raise ValueError("the model produced no assistant turn")
    opaque_ids = set()
    for index, turn in enumerate(turns, 1):
        served = turn.get("upstreamModel")
        if turn.get("provider") != provider or turn.get("model") != name:
            return {"status": "mismatch", "error": f"turn {index} used {turn.get('provider')}/{turn.get('model')}, not {model_id}"}
        if not served or served in (name, model_id):
            continue
        requested = name.removeprefix("anthropic/")
        actual = served.removeprefix("anthropic/") if requested.startswith("claude-") else served
        date = r"(?:\d{4}-\d{2}-\d{2}|\d{8})" if requested.startswith("claude-") else r"\d{4}-\d{2}-\d{2}"
        if actual == requested or re.fullmatch(re.escape(requested) + "-" + date, actual):
            continue
        if provider == "anthropic" and requested.startswith("claude-") and not actual.startswith("claude-"):
            opaque_ids.add(served)
            continue
        return {"status": "mismatch", "error": f"turn {index} reports {served}, not {model_id}"}

    if not terminal:
        raise ValueError("the run did not reach a terminal agent_end")
    final = turns[-1]
    if final.get("stopReason") != "stop":
        reason = final.get("errorMessage") or final.get("stopReason")
        raise ValueError(f"final response stopped with {reason}")

    answer = "\n".join(part["text"] for part in final.get("content", [])
                       if part.get("type") == "text" and isinstance(part.get("text"), str))
    if opaque_ids:
        return {"status": "unverified", "answer": answer,
                "error": f"{model_id} was requested; upstream identity not confirmed: {', '.join(sorted(opaque_ids))}"}
    return {"status": "completed", "answer": answer}


def stderr_tail(directory):
    lines = (directory / "stderr.log").read_text(encoding="utf-8", errors="replace").strip().splitlines()
    return lines[-1] if lines else "no error output"
