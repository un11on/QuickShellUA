import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."
import "../.."

Item {
    id: root

    property string instanceId: ""
    property var settings: ({})
    property bool previewMode: false
    signal settingChanged(string key, var value)

    readonly property bool animEnabled: settings.animEnabled !== false
    readonly property int barCount: Number(settings.barCount) || 24
    readonly property bool useNative: MediaAudioService.active
    property var levels: []
    property bool cavaAvailable: true

    readonly property string cavaConfigPath: root.instanceId.trim() !== ""
        ? (Quickshell.cacheDir + "/widget-cava-" + root.instanceId.trim() + ".conf")
        : ""

    // Generate per-instance cava config only when mounted with a real instanceId and falling back to external cava
    Component.onCompleted: {
        if (!root.previewMode && !root.useNative && root.cavaConfigPath !== "")
            writeCavaConfig()
    }

    function writeCavaConfig() {
        if (root.cavaConfigPath === "")
            return
        cavaConfigFile.setText(
            "[general]\n" +
            "bars = " + root.barCount + "\n" +
            "framerate = 30\n" +
            "sensitivity = 140\n\n" +
            "[input]\n" +
            "method = pipewire\n" +
            "source = auto\n\n" +
            "[output]\n" +
            "method = raw\n" +
            "raw_target = /dev/stdout\n" +
            "data_format = ascii\n" +
            "ascii_max_range = 100\n" +
            "channels = mono\n"
        )
    }

    FileView {
        id: cavaConfigFile
        path: root.cavaConfigPath
        atomicWrites: true
        printErrors: false
    }

    function applyFrame(line) {
        var parts = String(line).split(";")
        var next = []
        for (var i = 0; i < root.barCount; ++i) {
            var raw = Number(parts[i])
            var v = isNaN(raw) ? 0 : Math.max(0, Math.min(100, raw)) / 100
            next.push(Math.min(1, v * 1.8))
        }
        levels = next
    }

    Process {
        id: cavaProc
        running: root.animEnabled && !root.previewMode && !root.useNative && root.cavaConfigPath !== ""
        command: ["cava", "-p", root.cavaConfigPath]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => root.applyFrame(data)
        }
        onExited: function(exitCode, exitStatus) {
            if (exitCode === 127 || exitCode === -1) {
                root.cavaAvailable = false
            } else if (root.animEnabled && !root.previewMode && !root.useNative && root.cavaConfigPath !== "") {
                restartTimer.restart()
            }
        }
    }

    Timer {
        id: restartTimer
        interval: 2000
        repeat: false
        onTriggered: {
            if (root.animEnabled && !root.previewMode && !root.useNative && root.cavaConfigPath !== "")
                cavaProc.running = true
        }
    }

    function barColor(level) {
        if (level > 0.8) return Theme.accentRed
        if (level > 0.5) return Theme.accentYellow
        return Theme.accent
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Text {
                text: "󰎆"
                color: Theme.accentPink
                font.family: Theme.fontMono
                font.pixelSize: 22
            }
            Text {
                text: I18n.t("widgets.widgets.audiovisualizerwidget.audio")
                color: Theme.text
                font.pixelSize: 14
                font.bold: true
                Layout.fillWidth: true
            }
            Rectangle {
                visible: !root.cavaAvailable && !root.useNative
                width: noLabel.implicitWidth + 12
                height: 20
                radius: 10
                color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.15)
                Text {
                    id: noLabel
                    anchors.centerIn: parent
                    text: I18n.t("widgets.widgets.audiovisualizerwidget.cava_unavailable")
                    color: Theme.accentRed
                    font.pixelSize: 9
                    font.bold: true
                }
            }
            WidgetButton {
                text: root.animEnabled ? "⏸" : "▶"
                implicitWidth: 34
                leftPadding: 0; rightPadding: 0
                onClicked: root.settingChanged("animEnabled", !root.animEnabled)
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Native GPU shader audio visualizer (zero cava process)
            AudioVisualizer {
                anchors.fill: parent
                anchors.bottomMargin: 4
                visible: root.useNative && root.animEnabled
                running: root.animEnabled && !root.previewMode
                barCount: root.barCount
                styleMode: Config.mediaPlayerVisualizerStyle
                primaryColor: Theme.accent
                secondaryColor: Theme.accentSecondary
            }

            // Fallback CAVA bars (only when native qsua daemon is unavailable)
            Row {
                visible: !root.useNative && root.cavaAvailable
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottomMargin: 4
                spacing: Math.max(1, (parent.width - root.barCount * barWidth) / Math.max(1, root.barCount - 1))

                readonly property real barWidth: Math.max(2, Math.min(8, (parent.width - 20) / root.barCount * 0.7))
                readonly property real maxH: parent.height - 8

                Repeater {
                    model: parent.visible ? root.barCount : 0
                    delegate: Item {
                        id: barSlot
                        required property int index
                        width: parent.barWidth
                        height: parent.maxH

                        Rectangle {
                            anchors.bottom: parent.bottom
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            radius: width / 2

                            readonly property real level:
                                (root.levels && root.levels.length > barSlot.index)
                                    ? root.levels[barSlot.index] : 0

                            height: Math.max(parent.height * 0.04, level * parent.height)
                            color: root.barColor(level)

                            Behavior on height {
                                NumberAnimation { duration: 80; easing.type: Easing.OutCubic }
                            }
                        }
                    }
                }
            }

            // Not available overlay
            ColumnLayout {
                visible: !root.cavaAvailable && !root.useNative
                anchors.centerIn: parent
                spacing: 8
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: I18n.t("widgets.widgets.audiovisualizerwidget.cava_not_found")
                    color: Theme.textMuted
                    font.pixelSize: 12
                }
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: I18n.t("widgets.widgets.audiovisualizerwidget.install_cava_for_audio_visualization")
                    color: Theme.textMuted
                    font.pixelSize: 10
                }
            }

            // Paused overlay
            Text {
                visible: !root.animEnabled && (root.useNative || root.cavaAvailable)
                anchors.centerIn: parent
                text: I18n.t("widgets.widgets.audiovisualizerwidget.paused")
                color: Theme.textMuted
                font.pixelSize: 12
            }
        }
    }
}
