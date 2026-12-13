pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import qs.Common
import qs.DCommon.Widgets
import "Usage.js" as Usage

Rectangle {
    id: graph
    required property var history
    required property bool loading
    required property var providers
    property bool quota: false
    property bool includeCache: true
    property string subscription: ""
    property string computer: ""
    property int selected: -1
    readonly property var days: history.days ?? []
    readonly property var hosts: history.hosts ?? []
    readonly property var subscriptions: {
        const result = providers.slice();
        const seen = new Set(providers.map(p => p.key));
        for (const day of days) {
            for (const row of day.usage) {
                if (seen.has(row.provider)) continue;
                seen.add(row.provider);
                result.push({key: row.provider, name: row.provider, color: Qt.hsla((result.length * 0.618) % 1, 0.58, 0.58, 1)});
            }
        }
        return result;
    }
    readonly property var series: quota ? providers.filter(p => p.key === "claude" || p.key === "codex")
                                      : subscriptions.filter(p => !subscription || p.key === subscription)
    readonly property var tokens: quota ? [] : days.map(d => Usage.tokenDay(d, subscription, computer, includeCache))
    readonly property real peak: quota ? 100 : Math.max(0, ...tokens.map(d => d.total))
    readonly property real total: tokens.reduce((sum, d) => sum + d.total, 0)
    readonly property int focusIndex: pointer.hovered ? plot.indexAt(pointer.point.position.x)
                                                     : selected >= 0 ? selected : days.length - 1
    readonly property var day: days[focusIndex]
    readonly property var detail: tokens[focusIndex]
    readonly property var scope: computer ? hosts.filter(h => h.name === computer) : hosts
    readonly property bool partial: scope.some(h => incomplete(h, day))
    readonly property bool partialHistory: scope.some(h => incomplete(h, days[days.length - 1]))
    readonly property string notice: {
        if (!days.length) return loading ? "Loading history…" : "History unavailable";
        if (quota) return days.some(d => d.quotas.length) ? "" : "No quota samples";
        if (!scope.some(h => h.updated !== null) && !total) return "No synced data";
        if (partialHistory) return "Partial history";
        return peak ? "" : "No tokens in 30 days";
    }

    function incomplete(host, day) {
        return host.updated === null || host.missing.length > 0 || Qt.formatDate(new Date(host.updated * 1000), "yyyy-MM-dd") < day?.date;
    }

    function amount(value, partial) {
        return value ? Usage.compact(value) : partial ? "—" : "0";
    }

    function points(value) {
        return value > 0 && value < 0.01 ? "<0.01" : String(Math.round(value * 100) / 100);
    }
    onSubscriptionsChanged: {
        if (days.length && !subscriptions.some(p => p.key === subscription)) subscription = "";
    }
    onHostsChanged: {
        if (hosts.length && !hosts.some(h => h.name === computer)) computer = "";
    }
    implicitHeight: content.implicitHeight + 2 * Theme.spacingM
    radius: Theme.cornerRadius
    color: Theme.surfaceContainerHigh

    component Label: StyledText {
        textFormat: Text.PlainText
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
    }

    component Choice: T.AbstractButton {
        id: choice
        required property bool active
        property color brand: "transparent"
        property string note: ""
        hoverEnabled: true
        padding: Theme.spacingXS
        horizontalPadding: Theme.spacingS
        implicitWidth: implicitContentWidth + leftPadding + rightPadding
        implicitHeight: Math.max(28, implicitContentHeight + topPadding + bottomPadding)
        Accessible.name: text + (note ? ", " + note : "")
        Accessible.checked: active
        background: Rectangle {
            radius: Theme.spacingS
            color: Qt.alpha(Theme.surfaceText, choice.down ? 0.24 : choice.active ? 0.15 : choice.hovered ? 0.08 : 0)
            border.color: choice.visualFocus ? Theme.surfaceText : "transparent"
        }
        contentItem: Column {
            Row {
                spacing: Theme.spacingXS
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: choice.brand.a > 0
                    width: 9; height: 9; radius: 2
                    color: choice.brand
                }
                Label {
                    text: choice.text
                    font.weight: choice.active ? Font.Bold : Font.Medium
                    color: Theme.surfaceText
                }
            }
            Label { visible: !!text; text: choice.note }
        }
    }

    ColumnLayout {
        id: content
        x: Theme.spacingM
        y: Theme.spacingM
        width: parent.width - 2 * Theme.spacingM
        spacing: Theme.spacingS
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spacingM
            Choice { text: "Tokens"; active: !graph.quota; onClicked: graph.quota = false }
            Choice { text: "7-day quota used"; active: graph.quota; onClicked: graph.quota = true }
            Item { Layout.fillWidth: true }
            Label {
                visible: !!text
                text: graph.notice
                color: !graph.quota && graph.partialHistory ? Theme.warning : Theme.surfaceVariantText
            }
            Label {
                visible: graph.days.length > 0 && (graph.quota || graph.total > 0)
                text: graph.quota ? "Account-wide · last sample per day" : Usage.compact(graph.total) + " tokens in 30 days"
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Font.DemiBold
            }
            Choice {
                visible: !graph.quota && graph.days.length > 0
                text: graph.includeCache ? "Cache included" : "Input + output only"
                active: graph.includeCache
                onClicked: graph.includeCache = !graph.includeCache
            }
        }
        Item {
            id: plot
            visible: graph.days.length > 0
            Layout.fillWidth: true
            implicitHeight: graph.quota ? 88 : 108
            activeFocusOnTab: true
            function indexAt(x) {
                return Math.min(graph.days.length - 1, Math.floor(x / width * graph.days.length));
            }
            Keys.onLeftPressed: graph.selected = Math.max(0, graph.focusIndex - 1)
            Keys.onRightPressed: graph.selected = Math.min(graph.days.length - 1, graph.focusIndex + 1)
            Keys.onEscapePressed: graph.selected = -1
            HoverHandler { id: pointer }
            TapHandler {
                onTapped: (eventPoint, button) => {
                    const index = plot.indexAt(eventPoint.position.x);
                    graph.selected = graph.selected === index ? -1 : index;
                }
            }
            Repeater {
                model: graph.days
                delegate: Rectangle {
                    id: slot
                    required property int index
                    required property var modelData
                    readonly property real barWidth: width - 4
                    x: index * width
                    width: plot.width / graph.days.length
                    height: plot.height
                    color: graph.focusIndex === index ? Qt.alpha(Theme.surfaceText, 0.12) : "transparent"
                    border.color: plot.activeFocus && graph.focusIndex === index ? Theme.surfaceText : "transparent"
                    Rectangle {
                        anchors.bottom: parent.bottom
                        x: 2; width: slot.barWidth; height: 1
                        color: Qt.alpha(Theme.surfaceText, 0.22)
                    }
                    Column {
                        visible: !graph.quota
                        anchors.bottom: parent.bottom
                        x: 2
                        Repeater {
                            model: graph.quota ? [] : graph.series
                            delegate: Rectangle {
                                required property var modelData
                                width: slot.barWidth
                                height: graph.peak ? (graph.tokens[slot.index]?.subscriptions.get(modelData.key) ?? 0) * plot.height / graph.peak : 0
                                color: modelData.color
                            }
                        }
                    }
                    Repeater {
                        model: graph.quota ? graph.series : []
                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            readonly property var sample: slot.modelData.quotas.find(q => q.provider === modelData.key)
                            y: slot.height - height
                            x: 2 + index * (width + 1)
                            width: (slot.barWidth - 1) / 2
                            height: sample ? Math.max(1, sample.used * plot.height / 100) : 0
                            color: modelData.color
                        }
                    }
                }
            }
        }
        RowLayout {
            visible: graph.days.length > 0
            Layout.fillWidth: true
            Label { text: graph.days[0]?.date ?? "" }
            Item { Layout.fillWidth: true }
            Label {
                text: {
                    if (!graph.day || graph.quota) return graph.day?.date ?? "";
                    const total = graph.detail?.total ?? 0;
                    return graph.day.date + "   " + (!total && graph.partial ? "Incomplete data" : Usage.compact(total) + " tokens");
                }
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Font.DemiBold
                color: Theme.surfaceText
            }
            Item { Layout.fillWidth: true }
            Label { text: "Today" }
        }
        Flow {
            visible: graph.days.length > 0 && !graph.quota
            Layout.fillWidth: true
            spacing: Theme.spacingXS
            Choice { text: "All subscriptions"; active: !graph.subscription; onClicked: graph.subscription = "" }
            Repeater {
                model: graph.subscriptions
                delegate: Choice {
                    required property var modelData
                    readonly property real count: graph.detail?.subscriptions.get(modelData.key) ?? 0
                    readonly property bool hasCount: !graph.partial || count > 0
                    visible: active || hasCount
                    brand: modelData.color
                    active: graph.subscription === modelData.key
                    text: hasCount ? modelData.name + "  " + Usage.compact(count) : modelData.name
                    onClicked: graph.subscription = modelData.key
                }
            }
        }
        Flow {
            visible: graph.days.length > 0 && !graph.quota
            Layout.fillWidth: true
            spacing: Theme.spacingXS
            Choice {
                text: "All computers"
                note: "Last sync"
                active: !graph.computer
                onClicked: graph.computer = ""
            }
            Repeater {
                model: graph.hosts
                delegate: Choice {
                    required property var modelData
                    active: graph.computer === modelData.name
                    text: modelData.name + "  " + graph.amount(graph.detail?.computers.get(modelData.name), graph.incomplete(modelData, graph.day))
                    note: modelData.updated === null ? "Never synced" : Qt.formatDateTime(new Date(modelData.updated * 1000), "MMM d, HH:mm")
                    onClicked: graph.computer = modelData.name
                }
            }
        }
        Label {
            Layout.fillWidth: true
            visible: !graph.quota && !!text
            wrapMode: Text.Wrap
            text: graph.scope.filter(h => h.missing.length).map(h => h.name + ": " + h.missing.join(", ") + " unavailable").join("   ")
            color: Theme.warning
        }
        RowLayout {
            visible: graph.days.length > 0 && graph.quota
            Layout.alignment: Qt.AlignHCenter
            spacing: Theme.spacingM
            Repeater {
                model: graph.quota ? graph.series : []
                delegate: RowLayout {
                    id: entry
                    required property var modelData
                    readonly property var sample: graph.day?.quotas.find(q => q.provider === modelData.key)
                    spacing: Theme.spacingXS
                    Rectangle { implicitWidth: 9; implicitHeight: 9; radius: 2; color: entry.modelData.color }
                    Label {
                        text: entry.modelData.name + "  " + (entry.sample ? graph.points(entry.sample.used) + "% used" : "No sample")
                        color: Theme.surfaceText
                        font.weight: Font.DemiBold
                    }
                    Label {
                        visible: entry.sample?.unattributed != null
                        text: visible ? "Unattributed: +" + graph.points(entry.sample.unattributed) + " pts" : ""
                    }
                }
            }
        }
    }
}
