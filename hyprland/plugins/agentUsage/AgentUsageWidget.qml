pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "Usage.js" as Usage

PluginComponent {
    id: root

    readonly property int refreshInterval: 300000
    readonly property bool loading: ompReader.running || agyReader.running || historyReader.running
    readonly property var providers: [
        { key: "claude", name: "Claude", color: "#d97757" },
        { key: "codex", name: "Codex", color: Theme.surfaceText },
        { key: "antigravity", name: "Antigravity", color: "#3186ff" }
    ]
    readonly property var ompProviders: providers.slice(0, 2)
    readonly property var agyProviders: [
        { key: "gemini", name: "Gemini", color: providers[2].color, group: "Gemini models" },
        { key: "antigravity-claude", name: "Claude / GPT · AG", color: providers[0].color, group: "Claude / GPT models" }
    ]
    readonly property var barOptions: ompProviders.concat(agyProviders).map(p => ({ value: p.key, label: p.name }))
    property var barKeys: ompProviders.map(p => p.key)

    function loadBarKeys() {
        if (!pluginService || !pluginId)
            return;
        const saved = pluginService.loadPluginState(pluginId, "barKeys", []);
        const keys = barOptions.filter(p => Array.isArray(saved) && saved.includes(p.value)).map(p => p.value);
        barKeys = keys.length ? keys : ompProviders.map(p => p.key);
    }

    onPluginIdChanged: loadBarKeys()
    onPluginServiceChanged: loadBarKeys()
    Connections {
        target: root.pluginService
        function onPluginStateChanged(id) {
            if (id === root.pluginId)
                root.loadBarKeys();
        }
    }

    readonly property var ompPlans: ompProviders.map(provider => {
        const data = ompReader.snapshot[provider.key === "codex" ? "chatgpt" : "claude"];
        const plans = (data?.groups ?? []).map(Usage.plan);
        // An account can have saved resets but no active quota window.
        for (const detail of data?.details ?? []) {
            const parts = detail.label.split(" · ");
            const label = parts.length > 1 ? parts.shift() : "";
            let plan = plans.find(p => p.label === label);
            if (!plan) {
                plan = Usage.plan({ label, windows: [] });
                plans.push(plan);
            }
            plan.details.push({ label: parts[0], value: detail.value });
        }
        return Object.assign({}, provider, { plans, left: Usage.barPercent(plans) });
    })
    readonly property var agyPlans: agyProviders.map(provider => {
        const groups = agyReader.snapshot.antigravity?.groups ?? [];
        const plans = groups.filter(group => group.label === provider.group).map(Usage.plan);
        return Object.assign({}, provider, { plans, left: Usage.barPercent(plans) });
    })
    readonly property var barPlans: ompPlans.concat(agyPlans).filter(p => barKeys.includes(p.key))
    readonly property var tiles: {
        const result = [];
        for (const provider of ompPlans) {
            for (const plan of provider.plans.length ? provider.plans : [null]) {
                const name = provider.name + (plan?.label ? " · " + plan.label : "");
                result.push({ name, icon: provider.key, color: provider.color, plan, loading: ompReader.running });
            }
        }
        for (const provider of agyPlans) {
            for (const plan of provider.plans)
                result.push({ name: provider.name, icon: provider.key, color: provider.color, plan });
        }
        if (!agyPlans.some(p => p.plans.length))
            result.push(Object.assign({}, providers[2], { icon: "gemini", plan: null, loading: agyReader.running }));
        return result;
    }

    function refresh(force) {
        if (force || interactionActive || ompProviders.some(p => barKeys.includes(p.key)))
            ompReader.refresh(force);
        if (force || interactionActive || agyProviders.some(p => barKeys.includes(p.key)))
            agyReader.refresh(force);
        if (force || interactionActive)
            historyReader.refresh(force);
    }

    onBarKeysChanged: {
        if (surfaceLive)
            refresh(false);
    }

    onInteractionActiveChanged: {
        if (interactionActive)
            refresh(false);
    }

    Timer {
        interval: root.refreshInterval
        repeat: true
        triggeredOnStart: true
        running: root.surfaceLive || root.interactionActive
        onTriggered: root.refresh(false)
    }

    component Reader: Process {
        id: reader
        property var snapshot: ({})
        property double lastRequest: 0

        function refresh(force) {
            const now = Date.now();
            if (running || (!force && now - lastRequest < root.refreshInterval))
                return;
            lastRequest = now;
            running = true;
        }

        workingDirectory: "/"
        stdout: StdioCollector { id: collector }
        onExited: exitCode => {
            if (exitCode === 0) {
                try {
                    reader.snapshot = JSON.parse(collector.text);
                    return;
                } catch (error) {
                    // Never show raw command output.
                }
            }
            reader.snapshot = {};
        }
    }

    Reader { id: ompReader; command: ["@ompUsage@"] }
    Reader { id: agyReader; command: ["@agyUsage@"] }
    Reader { id: historyReader; command: ["@tokenHistory@"] }

    component BarPlan: Row {
        id: badge
        required property var modelData
        spacing: Theme.spacingXS
        Accessible.name: modelData.name + ": " + (modelData.left === null ? "Quota unavailable" : modelData.left + "% left")
        ProviderIcon {
            anchors.verticalCenter: parent.verticalCenter
            providerId: badge.modelData.key
            color: providerId === "codex" ? Theme.widgetIconColor : badge.modelData.color
            size: root.iconSize
        }
        StyledText {
            id: percentage
            anchors.verticalCenter: parent.verticalCenter
            width: Math.ceil(measure.advanceWidth)
            horizontalAlignment: Text.AlignRight
            text: badge.modelData.left === null ? "—" : badge.modelData.left + "%"
            color: Theme.widgetTextColor
            font.pixelSize: root.textSize
            font.weight: Font.DemiBold
            TextMetrics { id: measure; font: percentage.font; text: "100%" }
        }
        StyledText {
            anchors.verticalCenter: parent.verticalCenter
            text: "left"
            color: Theme.widgetTextColor
            opacity: 0.75
            font.pixelSize: root.textSize
        }
    }

    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingM
            Repeater { model: root.barPlans; delegate: BarPlan {} }
        }
    }
    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS
            Repeater {
                model: root.barPlans
                delegate: Column {
                    id: vertical
                    required property var modelData
                    anchors.horizontalCenter: parent.horizontalCenter
                    ProviderIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        providerId: vertical.modelData.key
                        color: vertical.modelData.color
                        size: root.iconSize
                    }
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: vertical.modelData.left === null ? "—" : vertical.modelData.left + "%"
                        color: Theme.widgetTextColor
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
            }
        }
    }

    popoutWidth: 864
    popoutContent: Component {
        PopoutComponent {
            id: panel
            property double now: Date.now()
            headerText: "AI usage · % left · resets in"
            headerActions: Component {
                Row {
                    spacing: Theme.spacingS
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3; height: 12; radius: 1.5
                        color: Theme.error
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Even pace"
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                    }
                    DRefreshButton {
                        busy: root.loading
                        buttonSize: 32
                        tooltipText: "Refresh usage"
                        onClicked: root.refresh(true)
                    }
                }
            }
            Timer {
                interval: 30000
                running: root.interactionActive
                triggeredOnStart: true
                repeat: true
                onTriggered: panel.now = Date.now()
            }
            DFlickable {
                width: parent.width
                height: Math.min(content.implicitHeight, 560)
                contentHeight: content.implicitHeight
                clip: true
                Column {
                    id: content
                    width: parent.width
                    spacing: Theme.spacingM
                    RowLayout {
                        width: parent.width
                        spacing: Theme.spacingM
                        StyledText {
                            text: "Show in bar"
                            font.pixelSize: Theme.fontSizeMedium
                            color: Theme.surfaceText
                        }
                        DFilterChips {
                            Layout.fillWidth: true
                            multiSelect: true
                            model: root.barOptions
                            selectedValues: root.barKeys
                            onSelectionToggled: (index, selected) => {
                                const key = model[index].value;
                                const keys = selected ? root.barKeys.concat(key) : root.barKeys.filter(k => k !== key);
                                if (keys.length)
                                    root.pluginService.savePluginState(root.pluginId, "barKeys", keys);
                            }
                        }
                    }
                    GridLayout {
                        width: parent.width
                        columns: Math.max(1, Math.min(root.tiles.length, Math.floor((width + columnSpacing) / 196)))
                        columnSpacing: Theme.spacingS
                        rowSpacing: Theme.spacingS
                        Repeater {
                            model: root.tiles
                            delegate: QuotaTile {
                                now: panel.now
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 1
                            }
                        }
                    }
                    TokenGraph {
                        width: parent.width
                        providers: root.providers
                        history: historyReader.snapshot
                        loading: historyReader.running
                    }
                }
            }
        }
    }
}
