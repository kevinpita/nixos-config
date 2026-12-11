import json
import os
import socket
import struct
import sys
import time
from pathlib import Path


PORTABLE_SETTINGS = (
    "agentDefaultSurface",
    "agentStatusHooksEnabled",
    "antigravityServerAutoUpdateEnabled",
    "branchPrefix",
    "branchPrefixCustom",
    "codexShareHistoryAcrossAccounts",
    "defaultTuiAgent",
    "deleteAgentTranscriptsWithWorkspace",
    "deleteChatHistoryWithWorkspace",
    "deleteOrcaChatsWithWorkspace",
    "disabledTuiAgents",
    "nativeChatAutoContinueAfterUsageLimit",
    "nativeChatIdleStopMinutes",
    "nativeChatInheritShellEnvironment",
    "nativeChatQueueFollowUps",
    "nativeChatShellEnvironmentVariables",
    "nestWorkspaces",
    "refreshLocalBaseRefOnWorktreeCreate",
    "terminalThemeDark",
    "terminalThemeLight",
    "terminalUseSeparateLightTheme",
)


def settings_rpc(root, method, params=None):
    runtime = json.loads((root / "orca-runtime.json").read_text())
    endpoint = next(t["endpoint"] for t in runtime["transports"] if t["kind"] == "unix")
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(4)
        conn.connect(endpoint)
        # Do not send Orca's local auth token to a socket owned by another user.
        credentials = struct.Struct("iII")
        _, peer_uid, _ = credentials.unpack(
            conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, credentials.size)
        )
        if peer_uid != os.getuid():
            raise PermissionError("Orca socket peer belongs to another user")
        request = {"id": method, "method": method, "authToken": runtime["authToken"]}
        if params is not None:
            request["params"] = params
        conn.sendall((json.dumps(request) + "\n").encode())
        with conn.makefile() as lines:
            for line in lines:
                reply = json.loads(line)
                if "_keepalive" in reply:
                    continue
                if reply.get("id") != method:
                    raise ValueError(f"{method}: unexpected reply ID")
                if reply["ok"]:
                    return reply["result"]["settings"]
                code = reply["error"]["code"]
                if code == "runtime_unavailable":
                    raise ConnectionError(f"{method}: {code}")
                raise ValueError(f"{method}: {code}")
        raise ConnectionError(f"{method}: no reply from Orca")


def wait_for_settings(root):
    deadline = time.monotonic() + 20
    while True:
        try:
            return settings_rpc(root, "settings.get")
        except (FileNotFoundError, ConnectionError, TimeoutError):
            if time.monotonic() >= deadline:
                raise
            time.sleep(0.25)


def main(args):
    root = Path(os.environ.get("ORCA_USER_DATA_PATH") or (
        Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "orca"
    ))
    match args:
        case ["export"]:
            live = settings_rpc(root, "settings.get")
            print(json.dumps({key: live[key] for key in PORTABLE_SETTINGS}, indent=2))
        case ["apply", path]:
            desired = json.loads(Path(path).read_text())
            if not isinstance(desired, dict) or desired.keys() - PORTABLE_SETTINGS:
                raise ValueError("Expected a JSON object with portable Orca server settings only")
            live = wait_for_settings(root)
            changes = {key: value for key, value in desired.items() if live[key] != value}
            if changes:
                applied = settings_rpc(root, "settings.update", changes)
                if any(applied[key] != value for key, value in changes.items()):
                    raise ValueError("Orca did not apply the requested server settings")
        case _:
            print("Usage: orca-server-settings export | apply FILE", file=sys.stderr)
            return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError, KeyError, StopIteration) as error:
        sys.exit(f"orca-server-settings: {error}")
