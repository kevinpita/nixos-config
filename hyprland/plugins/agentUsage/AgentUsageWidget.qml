pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property double lastRequest: 0
    readonly property int refreshInterval: 300000
    readonly property bool loading: ompReader.running || agyReader.running
    readonly property var providers: [
        { name: "ChatGPT", data: ompReader.snapshot.chatgpt, loading: ompReader.running },
        { name: "Claude", data: ompReader.snapshot.claude, loading: ompReader.running },
        { name: "Antigravity", data: agyReader.snapshot.antigravity, loading: agyReader.running }
    ]

    function refresh(force) {
        const now = Date.now();
        if (loading || (!force && now - lastRequest < refreshInterval))
            return;
        lastRequest = now;
        ompReader.running = true;
        agyReader.running = true;
    }

    onInteractionActiveChanged: {
        if (interactionActive)
            refresh(false);
    }

    Timer {
        interval: root.refreshInterval
        repeat: true
        running: root.interactionActive
        onTriggered: root.refresh(false)
    }

    QuotaReader {
        id: ompReader
        command: ["@ompUsage@"]
    }

    QuotaReader {
        id: agyReader
        command: ["@agyUsage@"]
    }

    horizontalBarPill: Component { UsageIcon {} }
    verticalBarPill: Component { UsageIcon {} }

    popoutWidth: 460
    popoutContent: Component {
        PopoutComponent {
            headerText: "AI usage"
            headerActions: Component {
                DRefreshButton {
                    busy: root.loading
                    buttonSize: 32
                    tooltipText: "Refresh usage"
                    onClicked: root.refresh(true)
                }
            }

            DFlickable {
                width: parent.width
                height: Math.min(cards.implicitHeight, 480)
                contentHeight: cards.implicitHeight
                clip: true

                Column {
                    id: cards
                    width: parent.width
                    spacing: Theme.spacingS

                    Repeater {
                        model: root.providers
                        delegate: ProviderCard {}
                    }
                }
            }
        }
    }

    component UsageIcon: DIcon {
        name: "monitoring"
        size: root.iconSize
        color: Theme.widgetIconColor
        Accessible.name: "AI usage"
    }

    component QuotaReader: Process {
        id: reader
        property var snapshot: ({})

        workingDirectory: "/"
        stdout: StdioCollector { id: collector }
        onExited: exitCode => {
            if (exitCode === 0) {
                try {
                    reader.snapshot = JSON.parse(collector.text);
                    return;
                } catch (error) {
                    // The view does not show raw command output.
                }
            }
            reader.snapshot = {};
        }
    }

    component ProviderCard: Rectangle {
        id: card
        required property var modelData
        readonly property var reading: modelData.data

        width: parent.width
        height: content.implicitHeight + 2 * Theme.spacingM
        radius: Theme.cornerRadius
        color: Theme.surfaceContainerHigh

        ColumnLayout {
            id: content
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Theme.spacingM
            spacing: Theme.spacingS

            StyledText {
                text: card.modelData.name
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Font.DemiBold
                color: Theme.surfaceText
            }

            StyledText {
                visible: !card.reading
                text: card.modelData.loading ? "Checking quota…" : "Quota unavailable"
                font.pixelSize: Theme.fontSizeMedium
                color: Theme.surfaceVariantText
            }

            Repeater {
                model: card.reading?.groups ?? []
                delegate: ColumnLayout {
                    id: group
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: Theme.spacingXS

                    StyledText {
                        visible: text.length > 0
                        text: group.modelData.label
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Font.Medium
                        color: Theme.surfaceVariantText
                    }

                    Repeater {
                        model: group.modelData.windows
                        delegate: QuotaRow {}
                    }
                }
            }

            Repeater {
                model: card.reading?.details ?? []
                delegate: RowLayout {
                    id: detail
                    required property var modelData
                    Layout.fillWidth: true

                    StyledText {
                        Layout.fillWidth: true
                        text: detail.modelData.label
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                    }

                    StyledText {
                        text: detail.modelData.value
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Font.Medium
                        color: Theme.surfaceText
                    }
                }
            }
        }
    }

    component QuotaRow: RowLayout {
        id: row
        required property var modelData
        readonly property bool hasPercentage: typeof modelData.used === "number"
        readonly property color meterColor: modelData.used >= 100 ? Theme.error : modelData.used >= 85 ? Theme.warning : Theme.primary

        Layout.fillWidth: true
        spacing: Theme.spacingS

        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: row.modelData.label
            elide: Text.ElideRight
            font.pixelSize: Theme.fontSizeMedium
            color: Theme.surfaceText
        }

        Rectangle {
            visible: row.hasPercentage
            Layout.preferredWidth: 54
            implicitHeight: 5
            radius: height / 2
            color: Theme.surfaceContainerHighest

            Rectangle {
                height: parent.height
                width: row.hasPercentage ? parent.width * row.modelData.used / 100 : 0
                visible: width > 0
                radius: parent.radius
                color: row.meterColor
            }
        }

        StyledText {
            Layout.preferredWidth: 76
            text: row.hasPercentage ? Math.round(row.modelData.used) + "% used" : typeof row.modelData.remaining === "number" ? row.modelData.remaining + " left" : ""
            horizontalAlignment: Text.AlignRight
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceText
        }

        StyledText {
            Layout.preferredWidth: 148
            text: row.modelData.resetAt ? "Resets " + Qt.formatDateTime(new Date(row.modelData.resetAt * 1000), "ddd d MMM, HH:mm") : ""
            horizontalAlignment: Text.AlignRight
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
        }
    }
}
