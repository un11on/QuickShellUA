import QtQuick
import ".."

// ============================================================================
// BarVisualizer — TopBar LEGO module for GPU audio spectrum visualization.
// Supports Bars / Mirror / Wave, horizontal & vertical bars, click to open
// MediaPlayerPanel, middle-click Play/Pause, and strict 0.0% idle GPU/CPU.
// ============================================================================
Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property bool hideWhenIdle: Config.barVisualizerHideWhenIdle
    readonly property bool hideInFullscreen: Config.barVisualizerHideInFullscreen
    readonly property bool isPlaying: MediaService.playing

    // Declarative hidden flag consumed by BarZone.qml (prevents empty-pill deadlock)
    readonly property bool moduleHidden:
        (root.hideInFullscreen && CompositorService.trueFullscreen)
        || (root.hideWhenIdle && !root.isPlaying)

    readonly property int targetWidth: Math.max(60, Math.min(220, Config.barVisualizerWidth))
    readonly property int barH: Math.max(20, Config.panelHeight - (Config.panelBarStyle === "solid" ? 10 : 8))
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)

    implicitWidth: root.moduleHidden ? 0 : (root.isVertical ? Math.min(34, root.vMaxW) : root.targetWidth)
    implicitHeight: root.moduleHidden ? 0 : (root.isVertical ? Math.min(64, Math.max(28, Math.round(root.targetWidth * 0.45))) : root.barH)

    readonly property bool vizActive: !root.moduleHidden
        && root.visible
        && root.isPlaying
        && !CompositorService.trueFullscreen
        && !EffectGovernor.paused

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusSm
        color: ma.containsMouse
            ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
            : "transparent"

        Behavior on color {
            enabled: Theme.animEnabled
            ColorAnimation { duration: Theme.animFast }
        }

        // Lazy GPU AudioVisualizer: 0% GPU/CPU & 0 spectrum subscriptions when paused/hidden
        Loader {
            anchors.fill: parent
            anchors.leftMargin: 4
            anchors.rightMargin: 4
            anchors.topMargin: 3
            anchors.bottomMargin: 3
            active: root.vizActive
            sourceComponent: Component {
                AudioVisualizer {
                    barCount: root.isVertical ? 16 : Math.max(16, Math.min(32, Math.round(root.targetWidth / 4)))
                    running: true
                    styleOverride: Config.barVisualizerStyle
                    primaryColor: Theme.accent
                    secondaryColor: Theme.accentSecondary
                }
            }
        }

        // Static subtle hairline when visible & paused (hideWhenIdle === false)
        Rectangle {
            visible: !root.vizActive && !root.moduleHidden
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            height: 2
            radius: 1
            color: Theme.accent
            opacity: 0.30
        }

        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
                if (mouse.button === Qt.MiddleButton) {
                    var p = MediaService.player
                    if (p) {
                        if (MediaService.playing && p.canPause) p.pause()
                        else if (!MediaService.playing && p.canPlay) p.play()
                        else if (p.canTogglePlaying) p.togglePlaying()
                    }
                    return
                }
                if (root.barWindow && typeof root.barWindow.togglePopup === "function") {
                    root.barWindow.togglePopup("media", root)
                }
            }
        }
    }
}
