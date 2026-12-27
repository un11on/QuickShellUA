import QtQuick
import QtQuick.Layouts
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
                font.family: Theme.fontFamily
                font.pixelSize: 14
                font.bold: true
                Layout.fillWidth: true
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

            // Native GPU shader audio visualizer (`qsua media` spectrum)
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

            // Paused overlay
            Text {
                visible: !root.animEnabled && root.useNative
                anchors.centerIn: parent
                text: I18n.t("widgets.widgets.audiovisualizerwidget.paused")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 12
            }
        }
    }
}
