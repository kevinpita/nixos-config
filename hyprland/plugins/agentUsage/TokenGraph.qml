pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.DCommon.Widgets
import "Usage.js" as Usage

Rectangle {
    id: graph
    required property var history
    required property bool loading
    required property var providers
    property int hovered: -1
    readonly property var days: history.days ?? []
    readonly property var series: providers.filter(p => days.some(day => day[p.key] > 0))
    readonly property var totals: days.map(day => series.reduce((sum, p) => sum + (day[p.key] ?? 0), 0))
    readonly property real peak: Math.max(0, ...totals)
    readonly property int focusIndex: hovered >= 0 ? hovered : days.length - 1
    readonly property var focusDay: days[focusIndex]
    readonly property string status: {
        if (loading && !days.length) return "Loading…";
        if (!days.length || history.missing.length === 2) return "History unavailable";
        if (history.missing.length) return history.missing[0] + " unavailable";
        return peak ? "" : "No token usage";
    }

    implicitHeight: peak ? 216 : 48
    radius: Theme.cornerRadius
    color: Theme.surfaceContainerHigh
    onSeriesChanged: plot.requestPaint()
    onTotalsChanged: plot.requestPaint()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.spacingM
        spacing: Theme.spacingS
        RowLayout {
            Layout.fillWidth: true
            StyledText {
                text: "Tokens · 30 days"
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Font.DemiBold
            }
            Item { Layout.fillWidth: true }
            StyledText {
                text: graph.status
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
            }
            StyledText {
                visible: graph.peak > 0
                text: Usage.compact(graph.totals.reduce((a, b) => a + b, 0)) + " total"
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeMedium
            }
        }
        Canvas {
            id: plot
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: graph.peak > 0
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                if (!graph.peak) return;
                const days = graph.days;
                const x = i => 1 + i * (width - 2) / (days.length - 1);
                const y = value => height - 1 - value / graph.peak * (height - 5);
                let lower = days.map(() => 0);
                for (let s = graph.series.length - 1; s >= 0; s--) {
                    const provider = graph.series[s];
                    const upper = days.map((day, i) => lower[i] + (day[provider.key] ?? 0));
                    ctx.beginPath();
                    ctx.moveTo(x(0), y(upper[0]));
                    for (let i = 1; i < days.length; i++) {
                        const mid = (x(i - 1) + x(i)) / 2;
                        ctx.bezierCurveTo(mid, y(upper[i - 1]), mid, y(upper[i]), x(i), y(upper[i]));
                    }
                    ctx.lineTo(x(days.length - 1), y(lower[days.length - 1]));
                    for (let i = days.length - 2; i >= 0; i--) {
                        const mid = (x(i + 1) + x(i)) / 2;
                        ctx.bezierCurveTo(mid, y(lower[i + 1]), mid, y(lower[i]), x(i), y(lower[i]));
                    }
                    ctx.closePath();
                    ctx.fillStyle = provider.color;
                    ctx.fill();
                    lower = upper;
                }
            }
            Rectangle {
                visible: graph.hovered >= 0
                x: 1 + graph.hovered * (plot.width - 2) / (graph.days.length - 1)
                width: 1; height: parent.height
                color: Qt.alpha(Theme.surfaceText, 0.6)
            }
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onPositionChanged: mouse => graph.hovered = Math.round(mouse.x / width * (graph.days.length - 1))
                onExited: graph.hovered = -1
            }
        }
        RowLayout {
            visible: graph.peak > 0
            Layout.fillWidth: true
            spacing: Theme.spacingM
            Column {
                StyledText {
                    text: graph.hovered < 0 ? "Today" : (graph.focusDay?.date ?? "")
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                }
                StyledText {
                    text: Usage.compact(graph.totals[graph.focusIndex] ?? 0)
                    font.pixelSize: Theme.fontSizeLarge
                    font.weight: Font.Bold
                    color: Theme.surfaceText
                }
            }
            Item { Layout.fillWidth: true }
            Repeater {
                model: graph.series
                delegate: RowLayout {
                    id: entry
                    required property var modelData
                    spacing: Theme.spacingXS
                    Rectangle { implicitWidth: 8; implicitHeight: 8; radius: 4; color: entry.modelData.color }
                    StyledText {
                        text: entry.modelData.name
                        color: Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeSmall
                    }
                    StyledText {
                        text: Usage.compact(graph.focusDay?.[entry.modelData.key] ?? 0)
                        color: Theme.surfaceText
                        font.weight: Font.DemiBold
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
            }
        }
    }
}
