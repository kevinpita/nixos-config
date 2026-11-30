import { closeOverlay, exec, notify, openOverlay, panes, spaces } from "herdr";

const paneMove = (pane, space) => ({ action: "pane", pane: pane.pane, tab: pane.tab, space });

export function moveItems({ tab, target }) {
  const allSpaces = spaces();
  switch (tab) {
    case "pane": {
      const allPanes = panes();
      const pane = allPanes.find(p => p.pane === target.pane);
      if (!pane || allPanes.filter(p => p.tab === pane.tab).length < 2) return [];
      const space = allSpaces.find(s => s.tabs.some(t => t.id === pane.tab));
      return space ? [["Move to new tab", "moves.apply", paneMove(pane, space.id)]] : [];
    }
    case "tab": {
      const items = [["Move to space…", "moves.choose", { tab: "move-tab", target }]];
      const tabPanes = panes().filter(p => p.tab === target.id);
      if (tabPanes.length > 1 && tabPanes.some(p => p.mod)) {
        items.push(["Move pane to new tab…", "moves.choose", { tab: "move-pane", target }]);
      }
      return items;
    }
    case "move-tab": {
      const source = allSpaces.find(s => s.id === target.space);
      if (!source) return [];
      const moveTo = (name, id) => [name, "moves.apply", {
        action: "tab", tab: target.id, space: source.id, target: id,
      }];
      return [moveTo("New space", null), ...allSpaces
        .filter(s => s.id !== source.id && s.machine === source.machine)
        .map(s => moveTo(s.name, s.id))];
    }
    case "move-pane":
      return panes().filter(p => p.tab === target.id).map((p, i) => [
        `${i + 1}. ${p.name || p.title || p.terminal}`,
        "moves.apply", paneMove(p, target.space),
      ]);
    default:
      return [];
  }
}

export function runMove(command, args, cx, overlay) {
  if (command === "moves.choose") {
    closeOverlay(overlay);
    openOverlay({ mod: "move-menu", kind: "popup", width: 260, props: args });
    return;
  }
  cx.spawn(async () => {
    try {
      const result = await exec("@python@", ["@helper@", "@hc@", JSON.stringify(args)]);
      if (result.code !== 0) throw new Error(result.stderr.trim() || "The move did not complete.");
    } catch (error) {
      notify({ title: "Herdr move", body: error.message, level: "error" });
    } finally {
      closeOverlay(overlay);
    }
  });
}
