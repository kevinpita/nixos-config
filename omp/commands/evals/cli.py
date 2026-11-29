import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

from suite import load, parse_model, save
from worker import run_trial


def write_json(path, data):
    with path.open("x", encoding="utf-8") as out:
        json.dump(data, out, indent=2, ensure_ascii=False)
        out.write("\n")


def catalog():
    rows = json.loads(subprocess.check_output(["omp", "models", "--json"], text=True))["models"]
    return {row["selector"]: row.get("thinking") or [] for row in rows if row["kind"] == "chat"}


def prepare(args):
    suite = load(args.name)
    models = list(dict.fromkeys(args.model))
    for model in models:
        parse_model(model)
    if args.trials < 1:
        raise ValueError("trials must be positive")
    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "omp/evals"
    state.mkdir(parents=True, exist_ok=True)
    directory = Path(tempfile.mkdtemp(prefix=f"{args.name}-", dir=state)).resolve()
    write_json(directory / "plan.json", {"suite": suite, "models": models, "trials": args.trials})
    cases, variants = len(suite["evals"]), len(suite["variants"])
    print(f"{directory}\n{', '.join(models)}\nVersions: {', '.join(suite['variants'])}")
    print(f"{len(models)} models x {variants} versions x {cases} cases x {args.trials} trials = "
          f"{len(models) * variants * cases * args.trials} runs")


def matrix(plan):
    suite = plan["suite"]
    return ((case, variant, model, trial) for case in suite["evals"]
            for trial in range(1, plan["trials"] + 1) for variant in suite["variants"]
            for model in plan["models"])


def execute(directory, plan):
    trials = directory / "trials"
    available = catalog()
    trials.mkdir()  # An approved plan can spend tokens only once.

    def attempt(item):
        index, (case, variant, model, trial) = item
        folder = trials / f"trial-{index:04}"
        selector, level = parse_model(model)
        if selector not in available or (level not in (None, "auto") and level not in available[selector]):
            folder.mkdir()
            result = {"status": "not run", "error": f"model or thinking level unavailable: {model}"}
        else:
            result = run_trial(folder, model, plan["suite"]["variants"][variant], case)
        write_json(folder / "result.json", result)
        return f"{folder.name}: {model} / {variant} / case {case['id']} / trial {trial}: {result['status']}"

    with ThreadPoolExecutor(max_workers=2) as pool:
        for line in pool.map(attempt, enumerate(matrix(plan), 1)):
            print(line, flush=True)


def report(directory, plan):
    for index, (case, variant, model, trial) in enumerate(matrix(plan), 1):
        folder = directory / "trials" / f"trial-{index:04}"
        result_file = folder / "result.json"
        print(f"\n{folder.name}: {model} / {variant} / case {case['id']} / trial {trial}")
        if not result_file.exists():
            print("  incomplete: no trial result")
            continue
        result = json.loads(result_file.read_text())
        if result["status"] != "completed":
            print(f"  {result['status']}: {result['error']}")
            if result["status"] != "unverified":
                continue
        grades_file = folder / "grading.json"
        if not grades_file.exists():
            print("  not graded")
            continue
        grades = json.loads(grades_file.read_text())["expectations"]
        if (not isinstance(grades, list) or len(grades) != len(case["expectations"]) or
                any(not isinstance(g, dict) or g.get("text") != text or type(g.get("passed")) is not bool or
                    not isinstance(g.get("evidence"), str) or not g["evidence"].strip()
                    for g, text in zip(grades, case["expectations"]))):
            raise ValueError(f"{grades_file}: expected one verdict with evidence per original expectation, in order")
        for g in grades:
            print(f"  {'PASS' if g['passed'] else 'FAIL'}: {g['text']} ({g['evidence']})")


def main():
    parser = argparse.ArgumentParser(description="Prepare and run OMP eval suites.")
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("models")
    new = sub.add_parser("save")
    new.add_argument("name")
    new.add_argument("draft", type=Path)
    plan = sub.add_parser("plan")
    plan.add_argument("name")
    plan.add_argument("--model", required=True, action="append")
    plan.add_argument("--trials", type=int, default=2)
    for name in ("run", "report"):
        sub.add_parser(name).add_argument("directory", type=Path)
    args = parser.parse_args()
    if args.action == "models":
        print("\n".join(catalog()))
    elif args.action == "save":
        print(save(args.name, args.draft))
    elif args.action == "plan":
        prepare(args)
    else:
        plan = json.loads((args.directory / "plan.json").read_text())
        (execute if args.action == "run" else report)(args.directory, plan)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"eval: {exc}")
