import json
import subprocess
import sys
from uuid import uuid4


def rpc(core, method, **params):
    core.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}) + "\n")
    core.stdin.flush()
    reply = json.loads(core.stdout.readline())
    if error := reply.get("error"):
        raise ValueError(error["message"])
    return reply["result"]


def panes(node):
    if node["type"] == "block":
        yield node
    elif node["type"] in ("row", "column"):
        for child in node["children"]:
            yield from panes(child)
    else:
        raise ValueError("Unsupported Herdr split layout")


def take_pane(node, target):
    children = node["children"]
    for i, child in enumerate(children):
        if child is target:
            children.pop(i)
            if children:
                neighbor = children[max(i - 1, 0)]
                a, b = target.get("size", {"weight": 1}), neighbor.get("size", {"weight": 1})
                if "weight" in a and "weight" in b:
                    neighbor["size"] = {"weight": a["weight"] + b["weight"]}
            return True
        if child["type"] in ("row", "column") and take_pane(child, target):
            if not child["children"]:
                children.pop(i)
            elif len(child["children"]) == 1:
                only = child["children"][0]
                only.pop("size", None)
                if "size" in child:
                    only["size"] = child["size"]
                children[i] = only
            return True
    return False


def move(core, request):
    def local(identifier):
        prefix, _, key = identifier.rpartition("/")
        if prefix != machine or not key:
            raise ValueError("Both spaces must be on the same machine")
        return key

    machine, _, source_id = request["space"].rpartition("/")
    document = rpc(core, "doc.get", name="herdr-app", on=machine or None)
    value = document["value"]
    if not isinstance(value, dict) or not isinstance(value.get("spaces"), list):
        raise ValueError("No compatible Herdr layout is available")
    spaces = value["spaces"]
    source = next((s for s in spaces if s["id"] == source_id), None)
    tab_id = local(request["tab"])
    tab = next((t for t in source["tabs"] if t["id"] == tab_id), None) if source else None
    if tab is None:
        raise ValueError("The tab is no longer in the original space")
    tab_panes = list(panes(tab["root"]))

    if request["action"] == "pane":
        pane_id = local(request["pane"])
        pane = next((p for p in tab_panes if p["id"] == pane_id), None)
        if pane is None or len(tab_panes) < 2:
            raise ValueError("Select a pane in a tab with more than one pane")
        take_pane(tab["root"], pane)
        pane.pop("size", None)
        tab_id = "tb" + uuid4().hex
        source["tabs"].insert(source["tabs"].index(tab) + 1, {
            "id": tab_id, "name": pane.get("title", ""),
            "root": {"id": tab_id, "type": "row", "children": [pane]},
        })
        target, moved = source, [pane]
    elif request["action"] == "tab":
        if request["target"] is None:
            target = {"id": "sp" + uuid4().hex, "name": "", "folder": source["folder"], "tabs": []}
            spaces.append(target)
        else:
            target_id = local(request["target"])
            target = next((s for s in spaces if s["id"] == target_id), None)
            if target is None or target is source:
                raise ValueError("Select another space on the same machine")
        target["tabs"].append(tab)
        source["tabs"].remove(tab)
        if not source["tabs"]:
            spaces.remove(source)
        moved = tab_panes
    else:
        raise ValueError("Unknown Herdr move action")

    addresses = [p["content"]["terminal"] for p in moved if "terminal" in p["content"]]
    rpc(core, "doc.set", name="herdr-app", value=value, version=document["version"], on=machine or None)
    failed = []
    for address in addresses:
        try:
            rpc(core, "terminal.label", terminal=f"{machine}/{address}" if machine else address,
                labels={"herdr.space": target["id"], "herdr.tab": tab_id})
        except (OSError, ValueError, KeyError) as error:
            failed.append(f"{address}: {error}")
    if failed:
        raise ValueError("Layout moved, but terminal labels did not update: " + "; ".join(failed))


def main():
    try:
        with subprocess.Popen([sys.argv[1], "connect"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              text=True, encoding="utf-8") as core:
            try:
                move(core, json.loads(sys.argv[2]))
            finally:
                core.terminate()
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(str(error))


if __name__ == "__main__":
    main()
