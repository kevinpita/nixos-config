pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import qs.Common
import qs.DCommon.Widgets
import "Usage.js" as Usage

Rectangle {
    id: tile

    required property var modelData
    required property double now
    readonly property var plan: modelData.plan
    readonly property color brand: modelData.color
    readonly property color innerTone: modelData.icon === "codex" ? Theme.surfaceVariantText : Qt.tint(brand, Qt.alpha(Theme.surfaceText, 0.55))
    readonly property var headline: Usage.percent(plan?.outer)

    implicitHeight: content.implicitHeight + 2 * Theme.spacingM
    radius: Theme.cornerRadius
    color: Theme.surfaceContainerHigh

    function tone(left) {
        return left === null ? Theme.surfaceVariantText : left <= 10 ? Theme.error : left <= 30 ? Theme.warning : Theme.surfaceText;
    }

    Rectangle {
        anchors.fill: parent
        radius: tile.radius
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.alpha(tile.brand, tile.modelData.icon === "codex" ? 0.08 : 0.2) }
            GradientStop { position: 0.55; color: Qt.alpha(tile.brand, 0) }
        }
    }

    component Arc: Item {
        id: arc
        required property var quota
        required property real radius
        required property real thickness
        required property color tone
        property real sweep: (Usage.percent(quota) ?? 0) * 3.6
        readonly property var pace: Usage.pace(quota, tile.now)
        anchors.fill: parent
        Behavior on sweep { NumberAnimation { duration: Theme.currentAnimationBaseDuration; easing.type: Easing.OutCubic } }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(Theme.surfaceText, 0.1)
                strokeWidth: arc.thickness
                PathAngleArc {
                    centerX: arc.width / 2; centerY: arc.height / 2
                    radiusX: arc.radius; radiusY: arc.radius
                    startAngle: 0; sweepAngle: 360
                }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: arc.sweep > 0 ? arc.tone : "transparent"
                strokeWidth: arc.thickness
                capStyle: arc.sweep >= 359.5 ? ShapePath.FlatCap : ShapePath.RoundCap
                PathAngleArc {
                    centerX: arc.width / 2; centerY: arc.height / 2
                    radiusX: arc.radius; radiusY: arc.radius
                    startAngle: -90; sweepAngle: Math.max(0.01, arc.sweep)
                }
            }
        }
        Item {
            visible: arc.pace !== null
            anchors.fill: parent
            rotation: 360 * (arc.pace ?? 0)
            Rectangle {
                width: 3; height: arc.thickness + 5; radius: 1.5
                x: arc.width / 2 - width / 2
                y: arc.height / 2 - arc.radius - height / 2
                color: Theme.error
            }
        }
    }

    component KeyRow: RowLayout {
        id: key
        required property var quota
        required property color tone
        required property real thickness
        readonly property var remaining: Usage.percent(quota)
        Layout.fillWidth: true
        spacing: Theme.spacingXS
        visible: !!quota

        Rectangle {
            implicitWidth: 13; implicitHeight: key.thickness
            radius: height / 2
            color: key.tone
            visible: key.thickness > 0
        }
        StyledText {
            Layout.fillWidth: true
            text: ["Weekly", "7d"].includes(key.quota?.label) ? "Week" : (key.quota?.label ?? "")
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }
        StyledText {
            text: key.remaining !== null ? key.remaining + "%" : String(key.quota?.remaining ?? "—")
            color: tile.tone(key.remaining)
            isMonospace: true
            font.pixelSize: Theme.fontSizeSmall
            font.weight: Font.DemiBold
        }
        StyledText {
            Layout.preferredWidth: 52
            horizontalAlignment: Text.AlignRight
            text: Usage.resetIn(key.quota, tile.now)
            color: Theme.surfaceVariantText
            isMonospace: true
            font.pixelSize: Theme.fontSizeSmall
        }
    }

    ColumnLayout {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Theme.spacingM
        spacing: Theme.spacingXS

        Item {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 112
            implicitHeight: 112
            Arc {
                quota: tile.plan?.outer
                radius: 47
                thickness: 10
                tone: tile.brand
            }
            Arc {
                visible: !!quota
                quota: tile.plan?.inner
                radius: 32
                thickness: 5
                tone: tile.innerTone
            }
            StyledText {
                anchors.centerIn: parent
                text: tile.headline === null ? "—" : tile.headline + "%"
                color: tile.tone(tile.headline)
                font.pixelSize: tile.headline === 100 ? 18 : 22
                font.weight: Font.ExtraBold
            }
        }
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: Theme.spacingXS
            ProviderIcon { providerId: tile.modelData.icon; size: 16; color: tile.brand }
            StyledText {
                text: tile.modelData.name
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Font.Bold
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Qt.alpha(Theme.surfaceText, 0.12) }
        KeyRow { quota: tile.plan?.outer; thickness: 5; tone: tile.brand }
        KeyRow { quota: tile.plan?.inner; thickness: 2.5; tone: tile.innerTone }
        Repeater {
            model: tile.plan?.extra ?? []
            delegate: KeyRow {
                required property var modelData
                quota: modelData
                thickness: 0
                tone: tile.brand
            }
        }
        StyledText {
            visible: !tile.plan
            Layout.alignment: Qt.AlignHCenter
            text: tile.modelData.loading ? "Checking quota…" : "Quota unavailable"
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }
        Repeater {
            model: tile.plan?.details ?? []
            delegate: StyledText {
                required property var modelData
                Layout.fillWidth: true
                text: modelData.label + ": " + modelData.value
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
            }
        }
    }
}
