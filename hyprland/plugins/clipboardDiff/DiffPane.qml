import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Common
import qs.DCommon.Widgets
import qs.Widgets

ColumnLayout {
    id: root

    required property string label
    required property string emptyHint
    required property color tint
    property var ranges: []
    property bool copied: false
    property alias text: editor.text
    readonly property string jsonInput: editor.selectedText || editor.text
    readonly property bool canFormatJson: {
        if (!jsonInput)
            return false;
        try {
            JSON.parse(jsonInput);
            return true;
        } catch (error) {
            return false;
        }
    }
    signal edited
    signal copyRequested

    spacing: Theme.spacingS
    onRangesChanged: highlights.requestPaint()
    onTintChanged: highlights.requestPaint()

    function focusEditor(): void {
        editor.forceActiveFocus(Qt.OtherFocusReason);
    }

    function formatJson(): void {
        const source = jsonInput;
        // Keep numbers, duplicate keys, and string escapes exactly as written.
        const tokens = source.match(/"(?:[^"\\]|\\.)*"|[{}\[\],:]|[^ \t\r\n{}\[\],:]+/g);
        const parts = [];
        let depth = 0;
        let previous = "";
        for (const token of tokens) {
            const closes = token === "}" || token === "]";
            const afterOpen = previous === "{" || previous === "[";
            if (closes)
                --depth;
            if ((closes && !afterOpen) || previous === "," || (afterOpen && !closes))
                parts.push("\n", "  ".repeat(depth));
            else if (previous === ":")
                parts.push(" ");
            parts.push(token);
            if (token === "{" || token === "[")
                ++depth;
            previous = token;
        }
        if (source.endsWith("\n"))
            parts.push("\n");
        const formatted = parts.join("");
        if (formatted === source)
            return;
        if (!editor.selectedText)
            editor.selectAll();
        editor.cursorSelection.text = formatted;
        root.edited();
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spacingS

        StyledText {
            Layout.fillWidth: true
            text: root.label
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Font.DemiBold
            color: Theme.surfaceText
            elide: Text.ElideRight
        }

        DButton {
            text: "Format JSON"
            variant: "text"
            visible: root.canFormatJson
            tooltipText: editor.selectedText ? "Format selected JSON" : "Format JSON in this pane"
            onClicked: root.formatJson()
        }

        DButton {
            text: root.copied ? "Copied" : "Copy"
            iconName: root.copied ? "check" : "content_copy"
            variant: "tonal"
            tooltipText: "Copy " + root.label.toLowerCase() + " text"
            enabled: editor.length > 0
            onClicked: root.copyRequested()
        }
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        color: Theme.surface
        radius: Theme.cornerRadius
        border.width: 1
        border.color: editor.activeFocus ? Theme.withAlpha(Theme.primary, 0.55) : Theme.withAlpha(Theme.surfaceText, 0.13)

        Canvas {
            id: highlights

            anchors.fill: viewport
            onAvailableChanged: if (available) requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                for (const [start, end, inline] of root.ranges) {
                    const first = editor.positionToRectangle(start);
                    const last = editor.positionToRectangle(end);
                    const y = first.y - viewport.contentY;
                    const bottom = last.y + last.height - viewport.contentY;
                    if (bottom <= 0 || y >= height)
                        continue;
                    ctx.fillStyle = Theme.withAlpha(root.tint, inline ? 0.29 : 0.12);
                    if (inline) {
                        const x = Math.min(first.x, last.x) - viewport.contentX;
                        ctx.fillRect(x, y, Math.max(2, Math.abs(last.x - first.x)), first.height);
                    } else {
                        ctx.fillRect(0, y, width, bottom - y);
                    }
                }
            }
        }

        Flickable {
            id: viewport

            anchors.fill: parent
            anchors.margins: 2
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            onContentXChanged: highlights.requestPaint()
            onContentYChanged: highlights.requestPaint()

            TextArea.flickable: TextArea {
                id: editor

                padding: Theme.spacingM
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.NoWrap
                selectByMouse: true
                persistentSelection: true
                background: null
                font.family: Theme.monoFontFamily
                font.pixelSize: Theme.fontSizeMedium
                color: Theme.surfaceText
                selectionColor: Theme.withAlpha(Theme.primary, 0.42)
                selectedTextColor: Theme.surfaceText
                placeholderText: root.emptyHint
                placeholderTextColor: Theme.surfaceVariantText
                Accessible.name: root.label
                onTextEdited: root.edited()
            }

            ScrollBar.vertical: ScrollBar {}
            ScrollBar.horizontal: ScrollBar {}
        }
    }
}
