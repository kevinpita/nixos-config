import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.DCommon.Widgets
import qs.Widgets

DFloatingWindow {
    id: root

    property alias leftText: leftPane.text
    property alias rightText: rightPane.text
    property var result: null
    property string message: ""
    property string copiedPane: ""
    signal edited
    signal copyRequested(string pane, string text)
    signal dismissed

    title: "Clipboard Diff"
    visible: false
    implicitWidth: Math.min(1120, Math.round((screen?.width ?? 1280) * 0.86))
    implicitHeight: Math.min(680, Math.round((screen?.height ?? 800) * 0.78))
    minimumSize: Qt.size(590, 360)
    onClosed: dismiss()

    function showTexts(left: string, right: string): void {
        leftText = left;
        rightText = right;
        visible = true;
        Qt.callLater(() => rightPane.focusEditor());
    }

    function dismiss(): void {
        visible = false;
        leftText = "";
        rightText = "";
        dismissed();
    }

    FloatingWindowControls {
        id: controls

        targetWindow: root
    }

    DDialog {
        id: dialog

        anchors.fill: parent
        title: root.title
        windowControls: controls
        acceptEnabled: false
        onRejected: root.dismiss()

        RowLayout {
            width: parent.width
            height: Math.max(0, dialog.availableContentHeight - footer.implicitHeight - dialog.contentSpacing)
            spacing: Theme.spacingM

            DiffPane {
                id: leftPane

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                label: "Clipboard"
                emptyHint: "Paste the first text here"
                tint: Theme.error
                ranges: root.result?.left ?? []
                copied: root.copiedPane === "left"
                onEdited: root.edited()
                onCopyRequested: root.copyRequested("left", text)
            }

            DiffPane {
                id: rightPane

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                label: "Selection"
                emptyHint: "Paste the second text here"
                tint: Theme.success
                ranges: root.result?.right ?? []
                copied: root.copiedPane === "right"
                onEdited: root.edited()
                onCopyRequested: root.copyRequested("right", text)
            }
        }

        RowLayout {
            id: footer

            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                Layout.fillWidth: true
                text: {
                    if (root.message)
                        return root.message;
                    if (!root.leftText && !root.rightText)
                        return "Copy or paste text to compare";
                    if (root.result && root.result.removed === 0 && root.result.added === 0)
                        return "No differences";
                    return root.result ? "Live diff" : "Comparing…";
                }
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
            }

            StyledText {
                visible: root.result?.removed > 0
                text: "−" + (root.result?.removed ?? 0) + " removed"
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceText
            }

            StyledText {
                visible: root.result?.added > 0
                text: "+" + (root.result?.added ?? 0) + " added"
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceText
            }
        }
    }
}
