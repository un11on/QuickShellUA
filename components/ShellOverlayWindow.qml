import QtQuick
import Quickshell
import Quickshell.Wayland

// ============================================================================
// ShellOverlayWindow — єдина база для модальних і висувних оверлей-вікон
// QuickShellUA на базі PanelWindow + нативного HyprlandFocusGrab:
//   - єдина політика WlrLayershell (layer, exclusionMode, keyboardFocus);
//   - нативне захоплення фокусу через HyprlandFocusGrab (без retry-таймерів);
//   - повага до Config.screenshotMode при втраті фокусу;
//   - єдиний Escape-шорткат і опційний Region/mask виріз під TopBar.
// ============================================================================
PanelWindow {
    id: overlayWin

    property bool overlayOpen: false
    property bool exclusiveFocus: true
    property bool excludeTopBar: false
    readonly property string barEdge: PanelController.barEdge
    readonly property int barOccupiedThickness: PanelController.barOccupiedThickness
    property int topBarClearance: PanelController.barOccupiedThickness
    property Item focusTarget: null
    property bool escapeEnabled: true
    // Дозволяє нащадку (напр., WorkspaceOverview) керувати моментом зняття
    // keyboardFocus незалежно від overlayOpen.
    property bool keyboardFocusActive: overlayOpen
    // Пропускати події вказівника крізь вікно (напр., під час Wayland Drag-and-Drop
    // з CommandPalette на робочий стіл, щоб не обривати wl_data_device.start_drag).
    property bool passThroughInput: false

    signal requestClose()

    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: (!overlayWin.keyboardFocusActive || overlayWin.passThroughInput)
        ? WlrKeyboardFocus.None
        : (overlayWin.exclusiveFocus ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand)

    mask: overlayWin.passThroughInput
        ? emptyPassThroughRegion
        : (overlayWin.excludeTopBar ? topBarCutoutRegion : null)

    Region { id: emptyPassThroughRegion }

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

    FocusGrabAdapter {
        id: nativeFocusGrab
        active: overlayWin.overlayOpen && overlayWin.exclusiveFocus && overlayWin.keyboardFocusActive && !overlayWin.passThroughInput
        windows: [overlayWin]
        screen: overlayWin.screen
        onCleared: {
            if (overlayWin.overlayOpen && !overlayWin.passThroughInput && !Config.screenshotMode)
                overlayWin.requestClose()
        }
    }

    function grabOverlayFocus() {
        if (!overlayWin.overlayOpen || !overlayWin.focusTarget)
            return
        overlayWin.focusTarget.forceActiveFocus()
    }

    onOverlayOpenChanged: {
        if (overlayWin.overlayOpen)
            Qt.callLater(overlayWin.grabOverlayFocus)
    }

    Shortcut {
        sequence: "Escape"
        enabled: overlayWin.overlayOpen && overlayWin.escapeEnabled
        onActivated: overlayWin.requestClose()
    }
}
