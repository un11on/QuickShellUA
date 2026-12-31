import QtQuick
import QtQuick.Layouts
import ".."
import "../.."

// ============================================================================
// AudioVisualizerV2Widget — minimal GPU audio visualizer desktop widget.
// Supports 3 GLSL styles (Bars / Mirror / Wave), optional track label,
// transparent frameless mode, and strict 0.0% idle GPU/CPU when paused/hidden.
// ============================================================================
Item {
    id: root

    property string instanceId: ""
    property var settings: ({})
    property bool previewMode: false
    signal settingChanged(string key, var value)

    readonly property string vizStyle: String(settings.style || "wave")
    readonly property bool showTrackInfo: settings.showTrackInfo === true
    readonly property bool hideWhenIdle: settings.hideWhenIdle === true
    readonly property bool isPlaying: MediaService.playing
    readonly property bool vizActive: root.visible
        && !root.previewMode
        && root.isPlaying
        && !CompositorService.trueFullscreen
        && !EffectGovernor.paused

    readonly property string trackSummary: {
        var p = MediaService.player
        if (!p)
            return ""
        var t = String(p.trackTitle || "").trim()
        var a = String(p.trackArtist || "").trim()
        if (t.length > 0 && a.length > 0)
            return t + " — " + a
        return t.length > 0 ? t : a
    }

    opacity: (root.hideWhenIdle && !root.isPlaying && !root.previewMode) ? 0.0 : 1.0
    Behavior on opacity {
        enabled: Theme.animEnabled
        NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 4

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Active GPU shader visualizer (lazy Loader: unsubscribes completely at 0% idle)
            Loader {
                anchors.fill: parent
                active: root.vizActive
                sourceComponent: Component {
                    AudioVisualizer {
                        barCount: 32
                        running: true
                        styleOverride: root.vizStyle
                        primaryColor: Theme.accent
                        secondaryColor: Theme.accentSecondary
                    }
                }
            }

            // Static 0% GPU idle line (when music is paused or in catalog preview)
            Rectangle {
                visible: !root.vizActive && (!root.hideWhenIdle || root.previewMode)
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 6
                anchors.rightMargin: 6
                height: 2
                radius: 1
                color: Theme.accent
                opacity: root.previewMode ? 0.55 : 0.28
            }
        }

        // Optional minimal track info row
        Text {
            visible: root.showTrackInfo && root.trackSummary.length > 0
            Layout.fillWidth: true
            text: root.trackSummary
            color: Theme.textSub
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }
    }
}
