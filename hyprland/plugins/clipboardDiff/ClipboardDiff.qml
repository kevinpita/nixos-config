import QtQuick
import Quickshell.Io
import qs.Modules.Plugins

PluginComponent {
    id: root

    property int revision: 0
    property var result: null
    property string message: ""
    property string copiedPane: ""

    DiffWindow {
        id: review

        result: root.result
        message: root.message
        copiedPane: root.copiedPane
        onEdited: root.scheduleDiff()
        onCopyRequested: (pane, text) => {
            if (copy.running)
                return;
            root.copiedPane = "";
            copy.pane = pane;
            copy.payload = text;
            copy.stdinEnabled = true;
            copy.running = true;
        }
        onDismissed: {
            copyFeedback.stop();
            ++root.revision;
            refresh.stop();
            root.result = null;
            root.message = "";
            root.copiedPane = "";
        }
    }

    function scheduleDiff(): void {
        ++revision;
        result = null;
        message = "";
        refresh.restart();
    }

    Timer {
        id: refresh

        interval: 160
        onTriggered: {
            if (!review.visible || diff.running)
                return;
            if (review.leftText === review.rightText) {
                root.result = { left: [], right: [], removed: 0, added: 0 };
                return;
            }
            diff.submitted = root.revision;
            diff.stdinEnabled = true;
            diff.running = true;
        }
    }

    Timer {
        id: copyFeedback

        interval: 1600
        onTriggered: root.copiedPane = ""
    }

    Process {
        id: capture

        command: ["@python@", "@engine@", "capture", "@wlPaste@"]
        stdout: StdioCollector { id: captured }
        onExited: code => {
            const values = code === 0 ? JSON.parse(captured.text) : [null, null];
            review.showTexts(values[0] ?? "", values[1] ?? "");
            root.scheduleDiff();
        }
    }

    Process {
        id: diff

        property int submitted: 0
        command: ["@timeout@", "3s", "@python@", "@engine@", "compare"]
        stdout: StdioCollector { id: changes }
        onStarted: {
            write(JSON.stringify([review.leftText, review.rightText]) + "\n");
            stdinEnabled = false;
        }
        onExited: code => {
            if (!review.visible)
                return;
            if (submitted !== root.revision) {
                refresh.restart();
                return;
            }
            if (code === 0)
                root.result = JSON.parse(changes.text);
            else
                root.message = "Could not compare the text. Edit or shorten either side to try again.";
        }
    }

    Process {
        id: copy

        property string pane: ""
        property string payload: ""
        command: ["@wlCopy@", "--type", "text/plain;charset=utf-8"]
        onStarted: {
            write(payload);
            stdinEnabled = false;
            payload = "";
        }
        onExited: code => {
            if (!review.visible)
                return;
            if (code === 0) {
                root.copiedPane = pane;
                copyFeedback.restart();
            } else {
                root.message = "Could not write to the clipboard.";
            }
        }
    }

    IpcHandler {
        target: "clipboardDiff"

        function open(): void {
            if (!review.visible && !capture.running)
                capture.running = true;
        }
    }
}
