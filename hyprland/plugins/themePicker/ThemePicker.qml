import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Modals.Common
import qs.Modules.Plugins
import qs.Widgets

PluginComponent {
    id: root

    readonly property var themes: @themes@
    property int themeIndex: 0
    property int wallpaperIndex: 0
    property string currentId: ""
    readonly property var selected: themes[themeIndex]
    readonly property var scheme: selected.theme

    function show(current: string): void {
        currentId = current;
        themeIndex = Math.max(0, themes.findIndex(theme => theme.id === current));
        wallpaperIndex = Math.max(0, selected.wallpapers.findIndex(wallpaper => wallpaper.path === SessionData.wallpaperPath));
        picker.open();
    }

    function moveTheme(step: int): void {
        themeIndex = (themeIndex + step + themes.length) % themes.length;
        wallpaperIndex = 0;
    }

    function moveWallpaper(step: int): void {
        const count = selected.wallpapers.length;
        wallpaperIndex = (wallpaperIndex + step + count) % count;
    }

    function apply(): void {
        Quickshell.execDetached(["@themeSet@", selected.id, selected.wallpapers[wallpaperIndex].path]);
        picker.close();
    }

    // Opens the picker on the theme that theme-set selected last.
    Process {
        id: current

        command: ["@readlink@", "@currentTheme@"]
        stdout: StdioCollector {
            id: currentPath
        }
        onExited: root.show(currentPath.text.trim().split("/").pop())
    }

    IpcHandler {
        target: "themePicker"

        function toggle(): void {
            if (picker.shouldBeVisible)
                picker.close();
            else if (!current.running)
                current.running = true;
        }
    }

    DModal {
        id: picker

        layerNamespace: "dms:theme-picker"
        modalWidth: Math.min(1180, screenWidth - Theme.spacingXL * 2)
        modalHeight: Math.min(700, screenHeight - Theme.spacingXL * 2)
        keepContentLoaded: true
        enableShadow: true
        onBackgroundClicked: close()
        onShouldHaveFocusChanged: {
            if (shouldHaveFocus)
                Qt.callLater(() => modalFocusScope.forceActiveFocus());
        }

        modalFocusScope.Keys.onPressed: event => {
            switch (event.key) {
            case Qt.Key_J:
            case Qt.Key_Down:
                root.moveTheme(1);
                break;
            case Qt.Key_K:
            case Qt.Key_Up:
                root.moveTheme(-1);
                break;
            case Qt.Key_L:
            case Qt.Key_Right:
            case Qt.Key_Tab:
                root.moveWallpaper(1);
                break;
            case Qt.Key_H:
            case Qt.Key_Left:
            case Qt.Key_Backtab:
                root.moveWallpaper(-1);
                break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
                root.apply();
                break;
            default:
                return;
            }
            event.accepted = true;
        }

        content: Component {
            Item {
                anchors.fill: parent

                Row {
                    anchors.fill: parent
                    anchors.margins: Theme.spacingL
                    spacing: Theme.spacingL

                    // Theme list.
                    ListView {
                        id: list

                        width: 260
                        height: parent.height
                        clip: true
                        spacing: Theme.spacingXS
                        model: root.themes
                        currentIndex: root.themeIndex
                        boundsBehavior: Flickable.StopAtBounds

                        delegate: Rectangle {
                            id: row

                            required property int index
                            required property var modelData

                            width: list.width
                            height: 58
                            radius: Theme.cornerRadius
                            color: index === root.themeIndex ? Theme.primaryHoverLight : (hover.containsMouse ? Theme.surfaceContainerHigh : "transparent")
                            border.width: index === root.themeIndex ? Theme.outlineWidthFocused : 0
                            border.color: Theme.focusRingColor

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: Theme.spacingM
                                spacing: 6

                                Row {
                                    spacing: Theme.spacingS

                                    StyledText {
                                        text: row.modelData.name
                                        font.pixelSize: Theme.fontSizeMedium
                                        font.weight: Theme.fontWeightMedium
                                        color: Theme.surfaceText
                                    }

                                    StyledText {
                                        visible: row.modelData.id === root.currentId
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "current"
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: Theme.primary
                                    }
                                }

                                Row {
                                    spacing: 2

                                    Repeater {
                                        model: row.modelData.colors.slice(0, 8)

                                        Rectangle {
                                            required property var modelData

                                            width: 16
                                            height: 8
                                            radius: 2
                                            color: modelData
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: hover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.themeIndex = row.index;
                                    root.wallpaperIndex = 0;
                                }
                                onDoubleClicked: root.apply()
                            }
                        }
                    }

                    Column {
                        width: parent.width - list.width - parent.spacing
                        height: parent.height
                        spacing: Theme.spacingM

                        // Desktop preview: the wallpaper with a bar and windows in the palette.
                        Rectangle {
                            id: preview

                            readonly property real unit: width / 100
                            readonly property var p: root.scheme

                            width: parent.width
                            height: Math.min(width * 9 / 16, parent.height - strip.height - hints.height - parent.spacing * 2)
                            radius: Theme.cornerRadius
                            clip: true
                            color: p.darker_background

                            Image {
                                anchors.fill: parent
                                source: root.selected.wallpapers[root.wallpaperIndex].preview
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                            }

                            Rectangle {
                                width: parent.width
                                height: preview.unit * 3.4
                                color: Qt.alpha(preview.p.background, 0.85)

                                Row {
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: preview.unit * 1.2
                                    spacing: preview.unit * 0.5

                                    Repeater {
                                        model: 5

                                        Rectangle {
                                            required property int index

                                            anchors.verticalCenter: parent.verticalCenter
                                            width: index === 1 ? preview.unit * 2.6 : preview.unit * 0.9
                                            height: preview.unit * 0.9
                                            radius: height / 2
                                            color: index === 1 ? preview.p.accent : preview.p.muted
                                        }
                                    }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: Qt.formatDateTime(new Date(), "ddd d MMM · HH:mm")
                                    font.family: Theme.monoFontFamily
                                    font.pixelSize: preview.unit * 1.2
                                    font.bold: true
                                    color: preview.p.foreground
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.right: parent.right
                                    anchors.rightMargin: preview.unit * 1.2
                                    text: root.selected.id
                                    font.family: Theme.monoFontFamily
                                    font.pixelSize: preview.unit * 1.2
                                    color: preview.p.green
                                }
                            }

                            // Terminal, with the active border.
                            Rectangle {
                                x: preview.unit * 1.4
                                y: preview.unit * 4.8
                                width: preview.unit * 47
                                height: parent.height - y - preview.unit * 1.4
                                radius: preview.unit * 0.7
                                color: Qt.alpha(preview.p.background, 0.93)
                                border.width: Math.max(2, preview.unit * 0.2)
                                border.color: preview.p.accent

                                Text {
                                    anchors.fill: parent
                                    anchors.margins: preview.unit * 1.4
                                    textFormat: Text.StyledText
                                    font.family: Theme.monoFontFamily
                                    font.pixelSize: preview.unit * 1.15
                                    lineHeight: 1.3
                                    color: preview.p.foreground
                                    text: {
                                        const p = preview.p;
                                        const c = (color, text) => `<font color="${color}">${text}</font>`;
                                        const prompt = `${c(p.blue, "~/nixos-config")} ${c(p.magenta, "main")} ${c(p.green, "❯")} `;
                                        return [
                                            prompt + "theme-set " + root.selected.id,
                                            prompt + "git status -sb",
                                            c(p.green, "## main") + "..." + c(p.red, "origin/main"),
                                            " " + c(p.red, "M") + " modules/hyprland/themes.nix",
                                            prompt + "ls",
                                            ["agents", "docs", "hosts", "modules", "themes"].map(name => c(p.blue, `<b>${name}</b>`)).join("  ") + "  " + c(p.yellow, "flake.nix"),
                                            prompt + "nix flake check",
                                            c(p.green, "✓") + " checks.x86_64-linux.treefmt",
                                            c(p.red, "✗") + " checks.x86_64-linux.hermes " + c(p.muted, "(1 warning)"),
                                            c(p.yellow, "warning:") + " input 'nixpkgs' has an override",
                                            prompt + c(p.foreground, "█")
                                        ].join("<br>");
                                    }
                                }
                            }

                            // Editor.
                            Rectangle {
                                x: preview.unit * 49.8
                                y: preview.unit * 4.8
                                width: parent.width - x - preview.unit * 1.4
                                height: preview.unit * 31
                                radius: preview.unit * 0.7
                                clip: true
                                color: Qt.alpha(preview.p.background, 0.93)
                                border.width: Math.max(1, preview.unit * 0.15)
                                border.color: preview.p.selection

                                Text {
                                    anchors.fill: parent
                                    anchors.margins: preview.unit * 1.2
                                    textFormat: Text.StyledText
                                    font.family: Theme.monoFontFamily
                                    font.pixelSize: preview.unit * 1.15
                                    lineHeight: 1.3
                                    color: preview.p.foreground
                                    text: {
                                        const p = preview.p;
                                        const c = (color, text) => `<font color="${color}">${text}</font>`;
                                        const n = number => c(p.muted, String(number).padStart(2, " ") + "  ");
                                        return [
                                            n(1) + c(p.muted, "# The desktop theme from a base16 scheme."),
                                            n(2) + c(p.magenta, "let"),
                                            n(3) + "  " + c(p.blue, "scheme") + " = " + c(p.cyan, "fromTOML") + " " + c(p.green, "./theme.toml") + ";",
                                            n(4) + c(p.magenta, "in") + " {",
                                            n(5) + "  " + c(p.blue, "gaps_out") + " = " + c(p.orange, "12") + ";",
                                            n(6) + "  " + c(p.blue, "active_border") + " = " + c(p.green, "\"${accent}\"") + ";",
                                            n(7) + "  " + c(p.blue, "rounding") + " = " + c(p.orange, "8") + ";",
                                            n(8) + "}"
                                        ].join("<br>");
                                    }
                                }

                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: parent.border.width
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: parent.width - parent.border.width * 2
                                    height: preview.unit * 2.1
                                    color: preview.p.lighter_background

                                    Rectangle {
                                        id: mode

                                        height: parent.height
                                        width: modeText.width + preview.unit * 2
                                        color: preview.p.accent

                                        Text {
                                            id: modeText

                                            anchors.centerIn: parent
                                            text: "NORMAL"
                                            font.family: Theme.monoFontFamily
                                            font.pixelSize: preview.unit * 1.05
                                            font.bold: true
                                            color: preview.p.background
                                        }
                                    }

                                    Text {
                                        anchors.left: mode.right
                                        anchors.leftMargin: preview.unit
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "themes.nix"
                                        font.family: Theme.monoFontFamily
                                        font.pixelSize: preview.unit * 1.05
                                        color: preview.p.foreground
                                    }
                                }
                            }

                            // Terminal colors 0-15.
                            Rectangle {
                                x: preview.unit * 49.8
                                y: preview.unit * 37.2
                                width: parent.width - x - preview.unit * 1.4
                                height: parent.height - y - preview.unit * 1.4
                                radius: preview.unit * 0.7
                                color: Qt.alpha(preview.p.background, 0.93)
                                border.width: Math.max(1, preview.unit * 0.15)
                                border.color: preview.p.selection

                                Grid {
                                    anchors.centerIn: parent
                                    columns: 8
                                    spacing: preview.unit * 0.4

                                    Repeater {
                                        model: root.selected.colors

                                        Rectangle {
                                            required property var modelData

                                            width: preview.unit * 4.6
                                            height: preview.unit * 3.2
                                            radius: preview.unit * 0.4
                                            color: modelData
                                        }
                                    }
                                }
                            }
                        }

                        // Wallpapers of the selected theme.
                        ListView {
                            id: strip

                            width: parent.width
                            height: 72
                            orientation: ListView.Horizontal
                            spacing: Theme.spacingS
                            clip: true
                            model: root.selected.wallpapers
                            currentIndex: root.wallpaperIndex
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: Rectangle {
                                id: thumb

                                required property int index
                                required property var modelData

                                width: 128
                                height: 72
                                radius: Theme.cornerRadius / 2
                                color: Theme.surfaceContainerHigh
                                border.width: index === root.wallpaperIndex ? 3 : 0
                                border.color: Theme.primary

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: thumb.border.width
                                    source: thumb.modelData.preview
                                    sourceSize: Qt.size(256, 144)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.wallpaperIndex = thumb.index
                                    onDoubleClicked: root.apply()
                                }
                            }
                        }

                        StyledText {
                            id: hints

                            width: parent.width
                            text: `${root.selected.name} · wallpaper ${root.wallpaperIndex + 1} of ${root.selected.wallpapers.length}    j/k theme · h/l wallpaper · Enter apply · Esc close`
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }
}
