import json
import shutil
import sys
from pathlib import Path


source, actions, out = map(Path, sys.argv[1:4])


def replace(text, before, after):
    if text.count(before) != 1:
        raise ValueError(f"Herdr defaults changed: expected exactly one {before!r}")
    return text.replace(before, after)


for original, name in (("tabs", "move-tabs"), ("menu", "move-menu")):
    folder = out / "mods" / name
    folder.mkdir(parents=True)
    shipped = source / "mods" / original
    shutil.copyfile(shipped / "mod.json", folder / "mod.json")
    code = (shipped / "main.js").read_text()
    if original == "tabs":
        code = replace(code, 'mod: "menu", kind: "popup"', 'mod: "move-menu", kind: "popup"')
    else:
        shutil.copyfile(actions, folder / "actions.js")
        code = 'import { moveItems, runMove } from "./actions.js";\n' + code
        code = replace(code, '    case "pane": {', '    case "move-tab":\n    case "move-pane":\n      return moveItems(p);\n    case "pane": {')
        code = replace(code, '        ...(inTab ? [["Close pane"', '        ...moveItems(p),\n        ...(inTab ? [["Close pane"')
        code = replace(code, '        ["Close", "tab.close"', '        ...moveItems(p),\n        ["Close", "tab.close"')
        code = replace(code, '    if (!it) return;\n', '    if (!it || this.moving) return;\n    if (it[1].startsWith("moves.")) {\n      this.moving = it[1] === "moves.apply";\n      runMove(it[1], it[2], cx, props()?.overlay);\n      return;\n    }\n')
        code = replace(code, 'v_flex, h_flex }', 'v_flex, h_flex, ScrollHandle }')
        code = replace(code, '    this.at = 0;', '    this.at = 0;\n    this.scroll = ScrollHandle.new();')
        code = replace(code, '      .min_h(0)\n', '      .min_h(0)\n      .when(props()?.tab?.startsWith("move-"), el => el\n        .h(Math.min(400, 10 + 31 * list.length)).overflow_y_scrollbar().track_scroll(this.scroll))\n')
        code = replace(code, '        else return;\n        cx.notify();', '        else return;\n        this.scroll.scroll_to_item(this.at);\n        cx.notify();')
        code = replace(code, '        list.map((it, i) =>\n          v_flex()', '        list.map((it, i) =>\n          v_flex().flex_none()')
        code = replace(code, '.child(it[0]))', '.truncate().child(it[0]))')
    (folder / "main.js").write_text(code)

layout = json.loads((source / "layouts/main.json").read_text())
layout["terminal_menu"] = "move-menu"
work = next(node for node in layout["children"] if node["id"] == "work")
next(node for node in work["children"] if node["id"] == "tabs")["content"]["mod"] = "move-tabs"
(out / "layouts").mkdir()
(out / "layouts/main-moves.json").write_text(json.dumps(layout, indent=2) + "\n")
