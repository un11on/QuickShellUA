pragma Singleton
import QtQuick
import Quickshell
import "."

// ============================================================================
// DisplayScaleService — автоматична адаптація шрифтів, рендера тексту,
// 1px-ліній та габаритів/радіусів попапів при зміні DPI або монітора.
// 0.0% idle CPU: реагує виключно подієво на Quickshell.screens,
// CompositorService.monitors та PanelController.panelScreen.
// ============================================================================
QtObject {
    id: root

    property int revision: 0

    readonly property var activeScreen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    property Connections _hyprConn: Connections {
        target: CompositorService
        function onMonitorsUpdated() { root.revision++ }
    }

    function _hyprMonitorFor(screen) {
        var _r = root.revision
        if (!screen || !screen.name)
            return null
        var mons = CompositorService.monitors || []
        for (var i = 0; i < mons.length; ++i) {
            if (mons[i] && String(mons[i].name || "") === String(screen.name))
                return mons[i]
        }
        return null
    }

    function dprFor(screen) {
        var mon = root._hyprMonitorFor(screen)
        if (mon && mon.scale !== undefined && Number(mon.scale) > 0.1)
            return Number(mon.scale)
        if (screen && screen.devicePixelRatio !== undefined && Number(screen.devicePixelRatio) > 0.1)
            return Number(screen.devicePixelRatio)
        return 1.0
    }

    function isFractional(dpr) {
        var d = Number(dpr || 1.0)
        return Math.abs(d - Math.round(d)) > 0.01
    }

    function isHighRes(screen) {
        if (!screen)
            return false
        var d = root.dprFor(screen)
        var logicalW = Number(screen.width || 0)
        var physW = logicalW * d
        return logicalW >= 2560 || physW >= 3200
    }

    function textRenderTypeFor(screen) {
        if (!Config.displayAutoAdaptDpi)
            return Text.QtRendering
        var d = root.dprFor(screen)
        return root.isFractional(d) ? Text.QtRendering : Text.NativeRendering
    }

    function hairline(dpr) {
        if (!Config.displayAutoAdaptDpi)
            return 1.0
        var d = Number(dpr || 1.0)
        if (!isFinite(d) || d <= 0.1)
            return 1.0
        // Snap to whole physical pixel so 1px borders never disappear or double on 1.25x / 1.6x / 2.0x
        var snapped = Math.max(1, Math.round(d)) / d
        return Math.round(snapped * 1000) / 1000
    }

    function uiScale(screen) {
        if (!Config.displayAutoAdaptDpi || !screen)
            return 1.0
        var logicalW = Number(screen.width || 1920)
        if (logicalW > 0 && logicalW < 1366)
            return 0.95
        if (root.isHighRes(screen))
            return logicalW >= 2560 ? 1.08 : 1.04
        return 1.0
    }

    function radiusScale(screen) {
        return Math.max(0.95, Math.min(1.15, root.uiScale(screen)))
    }

    function fontSize(basePx, screen) {
        var base = Number(basePx || 12)
        if (!Config.displayAutoAdaptDpi)
            return Math.round(base)
        var sc = root.uiScale(screen || root.activeScreen)
        return Math.max(9, Math.round(base * sc))
    }

    function clampPopupWidth(screen, preferred) {
        var scr = screen || root.activeScreen
        var pref = Math.round(Number(preferred || 360) * root.uiScale(scr))
        if (!scr || Number(scr.width || 0) <= 0)
            return pref
        var barW = PanelController.isVertical ? PanelController.barOccupiedThickness : 0
        var maxW = Math.max(260, Math.round(Number(scr.width) - barW - 24))
        return Math.min(pref, maxW)
    }

    function clampPopupHeight(screen, preferred) {
        var scr = screen || root.activeScreen
        var pref = Math.round(Number(preferred || 420) * root.uiScale(scr))
        if (!scr || Number(scr.height || 0) <= 0)
            return pref
        var barH = PanelController.isHorizontal ? PanelController.barOccupiedThickness : 0
        var maxH = Math.max(240, Math.round(Number(scr.height) - barH - 24))
        return Math.min(pref, maxH)
    }

    // Active screen reactive tokens (consumed by Theme.qml)
    readonly property real activeDpr: {
        var _r = root.revision
        return root.dprFor(root.activeScreen)
    }
    readonly property bool activeFractional: root.isFractional(root.activeDpr)
    readonly property int activeTextRenderType: root.textRenderTypeFor(root.activeScreen)
    readonly property real activeHairline: root.hairline(root.activeDpr)
    readonly property real activeUiScale: {
        var _r = root.revision
        return root.uiScale(root.activeScreen)
    }
    readonly property real activeRadiusScale: root.radiusScale(root.activeScreen)

    function diagnosticsFor(screen) {
        var s = screen || root.activeScreen
        var d = root.dprFor(s)
        var frac = root.isFractional(d)
        var rt = root.textRenderTypeFor(s)
        var rtName = (rt === Text.NativeRendering) ? "NativeRendering" : "QtRendering"
        var name = s && s.name ? String(s.name) : "Screen"
        return {
            name: name,
            logicalW: s ? Number(s.width || 0) : 0,
            logicalH: s ? Number(s.height || 0) : 0,
            dpr: Math.round(d * 100) / 100,
            isFractional: frac,
            isHighRes: root.isHighRes(s),
            renderType: rtName,
            hairline: root.hairline(d),
            uiScale: root.uiScale(s),
            summary: name + " · " + d.toFixed(2) + "× · " + rtName
        }
    }

    readonly property string activeSummary: {
        var _r = root.revision
        var _en = Config.displayAutoAdaptDpi
        return root.diagnosticsFor(root.activeScreen).summary
    }

    function diagnosticsAll() {
        var out = []
        var screens = Quickshell.screens || []
        for (var i = 0; i < screens.length; ++i) {
            if (screens[i])
                out.push(root.diagnosticsFor(screens[i]))
        }
        return out
    }
}
