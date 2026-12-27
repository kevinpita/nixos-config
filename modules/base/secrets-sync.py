import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import yaml


DEFAULT_VAULT = "nixos-secrets"
DEFAULT_SECRETS_REPO = Path.home() / "nixos-secrets"
DEFAULT_CONFIG_REPO = Path.home() / "nixos-config"
DEFAULT_PAT_FILE = Path.home() / ".config" / "secrets-sync" / "pat.age"
DEFAULT_IDENTITY_FILE = Path.home() / ".config" / "secrets-sync" / "identity.txt"
SYNC_STATE_FILE = ".proton-sync.json"

SAFE_ITEM_NAME_RE = re.compile(r"^[A-Za-z0-9._-]+$")
TRAILING_NEWLINE_PREFIXES = (
    "-----BEGIN ",
    "ssh-ed25519 ",
    "ssh-rsa ",
    "ecdsa-sha2-",
    "sk-ssh-",
    "sk-ecdsa-",
)


class LiteralDumper(yaml.SafeDumper):
    pass


def _represent_str(dumper: yaml.SafeDumper, data: str) -> yaml.ScalarNode:
    if "\n" in data:
        return dumper.represent_scalar("tag:yaml.org,2002:str", data, style="|")
    return dumper.represent_scalar("tag:yaml.org,2002:str", data)


LiteralDumper.add_representer(str, _represent_str)


def dump_yaml(data: object) -> str:
    return yaml.dump(
        data,
        Dumper=LiteralDumper,
        sort_keys=False,
        allow_unicode=True,
        width=10000,
    )


def run(
    cmd: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    input_text: str | None = None,
    capture: bool = True,
) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        cmd,
        cwd=cwd,
        env=env,
        input=input_text,
        text=True,
        capture_output=capture,
    )
    if result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip()
        raise RuntimeError(f"Command failed ({' '.join(cmd)}): {detail}")
    return result


def load_pat(pat_file: Path, identity_file: Path) -> str:
    env_pat = os.environ.get("PROTON_PASS_PERSONAL_ACCESS_TOKEN", "").strip()
    if env_pat:
        return env_pat

    if not pat_file.is_file():
        raise RuntimeError(
            f"PAT file not found: {pat_file}. "
            "Encrypt it with `age -p -o ~/.config/secrets-sync/pat.age` "
            "or pass PROTON_PASS_PERSONAL_ACCESS_TOKEN."
        )

    cmd = ["age", "-d"]
    if identity_file.is_file():
        cmd.extend(["-i", str(identity_file)])
    cmd.append(str(pat_file))

    result = subprocess.run(cmd, text=True, stdout=subprocess.PIPE)
    if result.returncode != 0:
        raise RuntimeError(f"Failed to decrypt PAT file: {pat_file}")

    pat = result.stdout.strip()
    if not pat:
        raise RuntimeError(f"Decrypted PAT file is empty: {pat_file}")
    return pat


class PassSession:
    def __init__(self, pat: str) -> None:
        self._pat = pat
        self._tmpdir: tempfile.TemporaryDirectory[str] | None = None
        self.env: dict[str, str] = {}

    def __enter__(self) -> "PassSession":
        base_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
        self._tmpdir = tempfile.TemporaryDirectory(dir=base_dir, prefix="secrets-sync.")
        os.chmod(self._tmpdir.name, 0o700)

        self.env = os.environ.copy()
        self.env.pop("PROTON_PASS_PERSONAL_ACCESS_TOKEN", None)
        self.env.update(
            {
                "PROTON_PASS_SESSION_DIR": self._tmpdir.name,
                "PROTON_PASS_KEY_PROVIDER": "fs",
                "PROTON_PASS_NO_UPDATE_CHECK": "1",
                "PROTON_PASS_DISABLE_TELEMETRY": "1",
            }
        )

        login_env = self.env.copy()
        login_env["PROTON_PASS_PERSONAL_ACCESS_TOKEN"] = self._pat
        run(["pass-cli", "login"], env=login_env)
        self._pat = ""
        return self

    def __exit__(self, *_: object) -> None:
        try:
            subprocess.run(
                ["pass-cli", "logout"],
                env=self.env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
        finally:
            if self._tmpdir is not None:
                self._tmpdir.cleanup()

    def list_items(self, vault: str, *, show_secrets: bool) -> list[dict]:
        cmd = ["pass-cli", "item", "list", vault, "--output", "json"]
        if show_secrets:
            cmd.append("--show-secrets")
        out = run(cmd, env=self.env).stdout
        payload = json.loads(out)
        if isinstance(payload, dict) and isinstance(payload.get("items"), list):
            return payload["items"]
        if isinstance(payload, list):
            return payload
        raise RuntimeError(f"Unexpected JSON structure from pass-cli item list: {type(payload).__name__}")

    def create_from_template(self, kind: str, vault: str, template: dict) -> None:
        run(
            [
                "pass-cli",
                "item",
                "create",
                kind,
                "--vault-name",
                vault,
                "--from-template",
                "-",
            ],
            env=self.env,
            input_text=json.dumps(template),
        )


def normalize_item_name(title: str) -> str:
    raw = title.strip()
    if raw.endswith(".yaml"):
        raw = raw[:-5]
    if not raw or raw in {".", ".."} or not SAFE_ITEM_NAME_RE.match(raw):
        raise RuntimeError(f"Unsupported Proton Pass item title for filename: {title!r}")
    return raw


def normalize_field_value(value: str) -> str:
    # Proton Pass strips trailing newlines from custom fields, which breaks OpenSSH keys.
    if ("\n" in value or value.startswith(TRAILING_NEWLINE_PREFIXES)) and not value.endswith("\n"):
        return value + "\n"
    return value


def extract_field_value(item_title: str, field: dict) -> tuple[str, str]:
    name = (field.get("name") or field.get("field_name") or "").strip()
    if not name:
        raise RuntimeError(f"Item {item_title!r} has a field with an empty name.")

    if "content" in field and isinstance(field["content"], dict):
        content = field["content"]
        if "Hidden" in content:
            return name, normalize_field_value(str(content["Hidden"]))
        if "Text" in content:
            return name, normalize_field_value(str(content["Text"]))
        field_types = ", ".join(content.keys()) or "unknown"
        raise RuntimeError(
            f"Item {item_title!r}, field {name!r}: unsupported field type ({field_types}). "
            "Use Hidden or Text fields."
        )

    if "value" in field:
        return name, normalize_field_value(str(field["value"]))

    raise RuntimeError(f"Item {item_title!r}, field {name!r}: cannot parse field structure.")


def item_to_yaml(item: dict) -> tuple[str, str]:
    outer = item.get("content") or {}
    title = outer.get("title") or ""
    name = normalize_item_name(title)
    body = outer.get("content") or {}

    if "Note" in body:
        note_text = outer.get("note") or ""
        parsed = yaml.safe_load(note_text)
        if not isinstance(parsed, dict) or not parsed:
            raise RuntimeError(
                f"Note item {title!r} must contain a non-empty YAML mapping."
            )
        return name, dump_yaml(parsed)

    if "Custom" in body:
        custom = body.get("Custom") or {}
        entries: dict[str, str] = {}

        def add_field(field: dict) -> None:
            key, value = extract_field_value(title, field)
            if key in entries:
                raise RuntimeError(f"Item {title!r} has duplicate field name {key!r}.")
            entries[key] = value

        for section in custom.get("sections") or []:
            for field in section.get("section_fields") or section.get("fields") or []:
                add_field(field)

        for field in outer.get("extra_fields") or []:
            add_field(field)

        if not entries:
            raise RuntimeError(f"Custom item {title!r} has no fields.")

        return name, dump_yaml(entries)

    kinds = ", ".join(body.keys()) or "unknown"
    raise RuntimeError(
        f"Item {title!r} has unsupported item type ({kinds}). Use Custom or Note items."
    )


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def encrypt_yaml(secrets_repo: Path, rel_path: str, plaintext_yaml: str) -> str:
    result = run(
        [
            "sops",
            "--config",
            str(secrets_repo / ".sops.yaml"),
            "--encrypt",
            "--filename-override",
            rel_path,
            "--input-type",
            "yaml",
            "--output-type",
            "yaml",
            "/dev/stdin",
        ],
        cwd=secrets_repo,
        input_text=plaintext_yaml,
    )
    return result.stdout


def atomic_write(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(content)
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def flake_secrets_rev(config_repo: Path) -> str | None:
    lock_path = config_repo / "flake.lock"
    if not lock_path.is_file():
        return None
    lock = json.loads(lock_path.read_text(encoding="utf-8"))
    node = (lock.get("nodes") or {}).get("nixos-secrets") or {}
    return (node.get("locked") or {}).get("rev")


def git_status_lines(repo: Path) -> list[str]:
    out = run(["git", "status", "--porcelain"], cwd=repo).stdout
    return [line for line in out.splitlines() if line.strip()]


def cmd_sync(args: argparse.Namespace) -> int:
    secrets_repo: Path = args.secrets_repo.resolve()
    config_repo: Path = args.config_repo.resolve()
    sops_config = secrets_repo / ".sops.yaml"
    secrets_dir = secrets_repo / "secrets"
    state_path = secrets_repo / SYNC_STATE_FILE

    if not sops_config.is_file():
        raise RuntimeError(f"Missing {sops_config}")

    dirty_secrets = [
        line
        for line in git_status_lines(secrets_repo)
        if not line[3:].strip().startswith(".sops.yaml")
    ]
    if dirty_secrets and not args.dry_run:
        raise RuntimeError(
            f"{secrets_repo} has uncommitted changes:\n" + "\n".join(dirty_secrets)
        )

    if not args.dry_run and not args.no_push:
        run(["git", "pull", "--ff-only"], cwd=secrets_repo)

    pat = load_pat(args.pat_file, args.identity_file)
    with PassSession(pat) as session:
        raw_items = session.list_items(args.vault, show_secrets=True)

    active_items = [item for item in raw_items if item.get("state") == "Active"]
    if not active_items:
        raise RuntimeError(f"Vault {args.vault!r} has no active items; refusing to sync.")

    prev_state: dict = {}
    if state_path.is_file():
        prev_state = json.loads(state_path.read_text(encoding="utf-8"))

    sops_hash = sha256_file(sops_config)
    sops_changed = prev_state.get("sops_config_sha256") != sops_hash
    prev_items: dict = prev_state.get("items") or {}

    seen: dict[str, dict] = {}
    to_encrypt: list[tuple[str, str, str]] = []

    for item in active_items:
        name, plaintext = item_to_yaml(item)
        if name in seen:
            raise RuntimeError(f"Duplicate active item mapping to secrets/{name}.yaml.")

        meta = {
            "id": item.get("id", ""),
            "modify_time": item.get("modify_time", ""),
        }
        seen[name] = meta

        target = secrets_dir / f"{name}.yaml"
        needs_write = (
            args.force
            or sops_changed
            or not target.is_file()
            or prev_items.get(name) != meta
        )
        if needs_write:
            reason = (
                "forced"
                if args.force
                else "new"
                if not target.is_file()
                else ".sops.yaml changed"
                if sops_changed
                else "updated"
            )
            to_encrypt.append((name, plaintext, reason))

    existing_stems = {p.stem for p in secrets_dir.glob("*.yaml")}
    orphans = sorted(existing_stems - set(seen.keys()))

    if args.dry_run:
        for name, _, reason in sorted(to_encrypt):
            print(f"[dry-run] would encrypt secrets/{name}.yaml ({reason})")
        for name in orphans:
            action = "would delete" if args.prune else "orphan (kept; pass --prune to delete)"
            print(f"[dry-run] {action}: secrets/{name}.yaml")
        if not to_encrypt and not (args.prune and orphans):
            print("[dry-run] nothing to encrypt.")
        return 0

    encrypted_names: list[str] = []
    for name, plaintext, reason in sorted(to_encrypt):
        rel_path = f"secrets/{name}.yaml"
        encrypted = encrypt_yaml(secrets_repo, rel_path, plaintext)
        atomic_write(secrets_dir / f"{name}.yaml", encrypted)
        encrypted_names.append(name)
        print(f"Encrypted {rel_path} ({reason})")

    pruned_names: list[str] = []
    for name in orphans:
        if args.prune:
            (secrets_dir / f"{name}.yaml").unlink()
            pruned_names.append(name)
            print(f"Removed secrets/{name}.yaml")
        else:
            print(
                f"Warning: secrets/{name}.yaml is not in vault {args.vault!r} "
                "(kept; pass --prune to delete).",
                file=sys.stderr,
            )

    new_state = {
        "sops_config_sha256": sops_hash,
        "items": dict(sorted(seen.items())),
    }
    if new_state != prev_state:
        atomic_write(state_path, json.dumps(new_state, indent=2) + "\n")

    changed_secrets = git_status_lines(secrets_repo)
    if changed_secrets:
        if not args.no_push:
            paths_to_add = ["secrets", SYNC_STATE_FILE]
            if any(line[3:].strip() == ".sops.yaml" for line in changed_secrets):
                paths_to_add.append(".sops.yaml")
                print("Including modified .sops.yaml in commit")
            run(["git", "add", "--", *paths_to_add], cwd=secrets_repo)
            staged = run(
                ["git", "diff", "--cached", "--name-only"], cwd=secrets_repo
            ).stdout.strip()
            if staged:
                summary = ", ".join(encrypted_names + [f"-{n}" for n in pruned_names])
                msg = (
                    f"chore: sync secrets ({summary})"
                    if summary and len(summary) <= 48
                    else "chore: sync secrets from proton pass"
                )
                run(["git", "commit", "-m", msg], cwd=secrets_repo)
                run(["git", "push"], cwd=secrets_repo)
                print(f"Pushed {secrets_repo}")
    else:
        print("No changes in Proton Pass.")

    if args.no_flake_update or args.no_push:
        return 0

    head_rev = run(["git", "rev-parse", "HEAD"], cwd=secrets_repo).stdout.strip()
    locked_rev = flake_secrets_rev(config_repo)
    if head_rev == locked_rev:
        print("flake.lock already points to latest nixos-secrets.")
        return 0

    dirty_before = git_status_lines(config_repo)
    if not dirty_before:
        run(["git", "pull", "--ff-only"], cwd=config_repo)

    run(["nix", "flake", "update", "nixos-secrets"], cwd=config_repo, capture=False)
    print(f"Updated nixos-secrets in {config_repo / 'flake.lock'}")

    dirty_after = git_status_lines(config_repo)
    non_lock = [
        line for line in dirty_after if line[3:].strip() != "flake.lock"
    ]
    if dirty_before or non_lock:
        print(
            f"Skipped commit/push in {config_repo} because other files are modified."
        )
        return 0

    run(["git", "add", "flake.lock"], cwd=config_repo)
    run(["git", "commit", "-m", "chore: update nixos-secrets"], cwd=config_repo)
    run(["git", "push"], cwd=config_repo)
    print(f"Committed and pushed flake.lock in {config_repo}")

    return 0


def cmd_import(args: argparse.Namespace) -> int:
    secrets_repo: Path = args.secrets_repo.resolve()
    secrets_dir = secrets_repo / "secrets"
    if not args.dry_run:
        run(["git", "pull", "--ff-only"], cwd=secrets_repo)
    files = sorted(secrets_dir.glob("*.yaml"))
    if not files:
        raise RuntimeError(f"No YAML files found in {secrets_dir}")

    pat = load_pat(args.pat_file, args.identity_file)
    with PassSession(pat) as session:
        existing_items = session.list_items(args.vault, show_secrets=True)
        existing_names = {
            normalize_item_name(
                (item.get("content") or {}).get("title") or item.get("title") or ""
            )
            for item in existing_items
            if item.get("state") == "Active"
            and (
                (item.get("content") or {}).get("title") or item.get("title") or ""
            ).strip()
        }

        for path in files:
            name = path.stem
            if name in existing_names:
                print(f"Skipping {name}: already exists in vault {args.vault!r}.")
                continue

            plaintext = run(
                ["sops", "--decrypt", str(path)], cwd=secrets_repo
            ).stdout
            parsed = yaml.safe_load(plaintext)
            if not isinstance(parsed, dict) or not parsed:
                raise RuntimeError(f"{path} did not decrypt to a YAML mapping.")

            is_flat = all(
                not isinstance(v, (dict, list)) for v in parsed.values()
            ) and not name.startswith("kube-")

            if is_flat:
                template = {
                    "title": name,
                    "note": "",
                    "sections": [
                        {
                            "section_name": "Secrets",
                            "fields": [
                                {
                                    "field_name": str(k),
                                    "field_type": "hidden",
                                    "value": "" if v is None else str(v),
                                }
                                for k, v in parsed.items()
                            ],
                        }
                    ],
                    "extra_fields": [],
                }
                if args.dry_run:
                    print(f"[dry-run] would create Custom item {name!r} ({len(parsed)} fields)")
                else:
                    session.create_from_template("custom", args.vault, template)
                    print(f"Imported {path.name} -> Custom item {name!r} ({len(parsed)} fields)")
            else:
                template = {
                    "title": name,
                    "note": dump_yaml(parsed),
                    "extra_fields": [],
                }
                if args.dry_run:
                    print(f"[dry-run] would create Note item {name!r}")
                else:
                    session.create_from_template("note", args.vault, template)
                    print(f"Imported {path.name} -> Note item {name!r}")

    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="update-secrets",
        description="Sync Proton Pass vault secrets into sops-nix YAML files.",
    )
    sub = parser.add_subparsers(dest="command")

    def add_common(p: argparse.ArgumentParser) -> None:
        p.add_argument("--vault", default=DEFAULT_VAULT, help="Proton Pass vault name")
        p.add_argument(
            "--secrets-repo",
            type=Path,
            default=DEFAULT_SECRETS_REPO,
            help="Path to nixos-secrets repo",
        )
        p.add_argument(
            "--pat-file",
            type=Path,
            default=DEFAULT_PAT_FILE,
            help="Path to age-encrypted PAT file",
        )
        p.add_argument(
            "--identity-file",
            type=Path,
            default=DEFAULT_IDENTITY_FILE,
            help="Optional age identity file (for example age-plugin-yubikey)",
        )
        p.add_argument(
            "--dry-run",
            action="store_true",
            help="Show what would happen without modifying files or repos",
        )

    p_sync = sub.add_parser("sync", help="Sync Proton Pass vault -> sops YAML files")
    add_common(p_sync)
    p_sync.add_argument(
        "--config-repo",
        type=Path,
        default=DEFAULT_CONFIG_REPO,
        help="Path to nixos-config repo",
    )
    p_sync.add_argument(
        "--force",
        action="store_true",
        help="Re-encrypt every item even if unchanged",
    )
    p_sync.add_argument(
        "--prune",
        action="store_true",
        help="Delete secrets/*.yaml files that no longer exist in the vault",
    )
    p_sync.add_argument(
        "--no-push",
        action="store_true",
        help="Encrypt files locally without committing, pushing, or updating flake.lock",
    )
    p_sync.add_argument(
        "--no-flake-update",
        action="store_true",
        help="Skip `nix flake update nixos-secrets` in nixos-config",
    )

    p_import = sub.add_parser(
        "import",
        help="One-time import of existing sops YAML files into Proton Pass",
    )
    add_common(p_import)

    return parser


def main(argv: list[str] | None = None) -> int:
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    if not raw_argv or raw_argv[0] not in {"sync", "import", "-h", "--help"}:
        raw_argv = ["sync", *raw_argv]

    parser = build_parser()
    args = parser.parse_args(raw_argv)

    try:
        if args.command == "import":
            return cmd_import(args)
        return cmd_sync(args)
    except RuntimeError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
