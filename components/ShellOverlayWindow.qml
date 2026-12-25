import QtQuick
import Quickshell
import Quickshell.Wayland

// ============================================================================
// ShellOverlayWindow — єдина база для модальних і висувних оверлей-вікон
// QuickShellUA на базі PanelWindow:
//   - єдина політика WlrLayershell (layer, exclusionMode, keyboardFocus);
//   - надійне захоплення фокусу на focusTarget (до 4 повторних спроб × 50 мс);
//   - єдиний Escape-шорткат із можливістю вимкнення для вкладених діалогів;
//   - опційний Region/mask виріз під TopBar (excludeTopBar: true).
// ============================================================================
PanelWindow {
    id: overlayWin

    property bool overlayOpen: false
    property bool exclusiveFocus: true
    property bool excludeTopBar: false
    property int topBarClearance: PanelController.isHorizontal
        ? (Config.panelHeight + Config.panelMarginTop) : 0
    property Item focusTarget: null
    property bool escapeEnabled: true
    property int focusRetryInterval: 50
    property int focusMaxRetries: 4
    // Дозволяє нащадку (напр., WorkspaceOverview) керувати моментом зняття
    // keyboardFocus незалежно від overlayOpen.
    property bool keyboardFocusActive: overlayOpen

    signal requestClose()

    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: !overlayWin.keyboardFocusActive
        ? WlrKeyboardFocus.None
        : (overlayWin.exclusiveFocus ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand)

    mask: overlayWin.excludeTopBar ? topBarCutoutRegion : null

    Region {
        id: topBarCutoutRegion
        x: (PanelController.panelPosition === "left") ? overlayWin.topBarClearance : 0
        y: (PanelController.panelPosition === "top") ? overlayWin.topBarClearance : 0
        width: (PanelController.panelPosition === "left" || PanelController.panelPosition === "right")
            ? Math.max(0, overlayWin.width - overlayWin.topBarClearance)
            : overlayWin.width
        height: (PanelController.panelPosition === "top" || PanelController.panelPosition === "bottom")
            ? Math.max(0, overlayWin.height - overlayWin.topBarClearance)
            : overlayWin.height
    }

    property int _focusAttempts: 0

    function grabOverlayFocus() {
        overlayWin._focusAttempts = 0
        focusRetryTimer.stop()
        if (!overlayWin.overlayOpen || !overlayWin.focusTarget)
            return
        overlayWin.focusTarget.forceActiveFocus()
        focusRetryTimer.restart()
    }

    onOverlayOpenChanged: {
        if (overlayWin.overlayOpen) {
            Qt.callLater(overlayWin.grabOverlayFocus)
        } else {
            focusRetryTimer.stop()
            overlayWin._focusAttempts = 0
        }
    }

    Timer {
        id: focusRetryTimer
        interval: overlayWin.focusRetryInterval
        repeat: true
        onTriggered: {
            if (!overlayWin.overlayOpen || !overlayWin.focusTarget) {
                stop()
                return
            }
            overlayWin._focusAttempts++
            overlayWin.focusTarget.forceActiveFocus()
            if (overlayWin.focusTarget.activeFocus
                    || overlayWin._focusAttempts >= overlayWin.focusMaxRetries)
                stop()
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: overlayWin.overlayOpen && overlayWin.escapeEnabled
        onActivated: overlayWin.requestClose()
    }
}
