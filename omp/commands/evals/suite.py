import json
import os
import re
from pathlib import Path
from tempfile import NamedTemporaryFile


def suite_path(name):
    if name == "create" or not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,63}", name):
        raise ValueError("use a short lowercase suite name other than 'create'")
    path = Path.cwd() / ".omp/evals" / name / "evals.json"
    if path.resolve() != path:
        raise ValueError(f"suite path contains a symbolic link: {path}")
    return path


def save(name: str, draft: Path) -> Path:
    path = suite_path(name)
    manifest = read_manifest(draft, name)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=path.parent, mode="w", encoding="utf-8") as tmp:
        json.dump(manifest, tmp, ensure_ascii=False, indent=2)
        tmp.write("\n")
        tmp.flush()
        os.link(tmp.name, path)
    return path


def load(name: str) -> dict:
    return read_manifest(suite_path(name), name)


def parse_model(model: str) -> tuple[str, str | None]:
    head, _, tail = model.rpartition(":")
    level = tail if head and tail in {"off", "minimal", "low", "medium", "high", "xhigh", "max", "auto"} else None
    model = head if level else model
    if not re.fullmatch(r"[\w.-]+(?:/[\w~][\w.:@+~-]*)+", model) or model.startswith("-") or model.endswith(":"):
        raise ValueError(f"expected provider/model[:level], got {model!r}")
    return model, level


def unique_keys(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate key in suite")
    return result


def text(value):
    return isinstance(value, str) and bool(value.strip())


def read_manifest(path, name):
    manifest = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)
    if not isinstance(manifest, dict) or manifest.keys() != {"skill_name", "variants", "evals"}:
        raise ValueError("suite needs skill_name, variants, and evals")
    if manifest["skill_name"] != name:
        raise ValueError(f"skill_name must be {name!r}")
    variants = manifest["variants"]
    if not isinstance(variants, dict) or not variants or any(
        not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,63}", key) or not isinstance(value, str)
        for key, value in variants.items()
    ):
        raise ValueError("variants must map short lowercase names to instruction text")
    cases = manifest["evals"]
    if not isinstance(cases, list) or not cases:
        raise ValueError("suite needs at least one case")
    ids = set()
    required = {"id", "prompt", "expected_output", "expectations"}
    for case in cases:
        if not isinstance(case, dict) or not required <= case.keys() <= required | {"files"}:
            raise ValueError("each case needs id, prompt, expected_output, expectations, and optionally files")
        key = case["id"]
        if type(key) is not int or key < 1 or key in ids:
            raise ValueError(f"expected a unique positive case id, got {key!r}")
        ids.add(key)
        if not text(case["prompt"]) or not text(case["expected_output"]):
            raise ValueError(f"case {key}: missing prompt or expected output")
        checks = case["expectations"]
        if not isinstance(checks, list) or not checks or not all(map(text, checks)):
            raise ValueError(f"case {key}: expected a nonempty list of checks")
        files = case.get("files", {})
        if not isinstance(files, dict):
            raise ValueError(f"case {key}: files must map relative paths to text")
        for filename, content in files.items():
            if (not filename.isprintable() or any(p in ("", ".", "..") for p in filename.split("/"))
                    or not isinstance(content, str) or any(str(p) in files for p in Path(filename).parents)):
                raise ValueError(f"case {key}: invalid fixture {filename!r}")
    return manifest
