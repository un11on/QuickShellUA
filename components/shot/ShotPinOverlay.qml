import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

// ============================================================================
// ShotPinOverlay — менеджер закріплених скріншотів (до 4 пінів) на двох
// статичних повноекранних хостах `ShotPinLayerHost` (`WlrLayer.Top` і `WlrLayer.Bottom`).
// ============================================================================
Item {
    id: pinMgr

    signal toastRequested(string icon, string title, string subtitle)
    signal shotSaved(var info)

    property bool suspended: false
    visible: false
    width: 0
    height: 0

    property var pins: []
    property int _nextId: 1
    readonly property int maxPins: 4

    readonly property var topPins: {
        var out = []
        for (var i = 0; i < pins.length; ++i) {
            if ((pins[i].layer || "top") === "top") out.push(pins[i])
        }
        return out
    }
    readonly property var bottomPins: {
        var out = []
        for (var i = 0; i < pins.length; ++i) {
            if (pins[i].layer === "bottom") out.push(pins[i])
        }
        return out
    }

    function _removeTempSafe(path) {
        if (!path || String(path).indexOf("qsua-pin-") === -1)
            return
        try {
            DaemonService.request("fs", "removeTemp", { path: String(path) })
        } catch (e) {}
    }

    function addPin(imagePath, logicalW, logicalH, startX, startY) {
        var path = String(imagePath || "").trim()
        if (path.length === 0)
            return
        var list = pinMgr.pins.slice()
        while (list.length >= pinMgr.maxPins) {
            var old = list.shift()
            if (old && old.isTemp)
                pinMgr._removeTempSafe(old.path)
        }
        var id = pinMgr._nextId++
        var w = Math.max(100, Math.min(900, Math.round(Number(logicalW || 360))))
        var h = Math.max(60, Math.min(680, Math.round(Number(logicalH || 240))))
        var x = (startX !== undefined && startX >= 0) ? Math.round(startX) : (120 + (id % 4) * 32)
        var y = (startY !== undefined && startY >= 0) ? Math.round(startY) : (100 + (id % 4) * 32)
        list.push({
            id: id,
            path: path,
            logicalW: w,
            logicalH: h,
            x: x,
            y: y,
            scaleFactor: 1.0,
            pinOpacity: 1.0,
            layer: "top",
            isTemp: path.indexOf("qsua-pin-") !== -1
        })
        pinMgr.pins = list
    }

    function updatePin(pinId, patch) {
        var list = pinMgr.pins.slice()
        for (var i = 0; i < list.length; ++i) {
            if (list[i].id === pinId) {
                list[i] = Object.assign({}, list[i], patch)
                pinMgr.pins = list
                return
            }
        }
    }

    function togglePinLayer(pinId) {
        for (var i = 0; i < pinMgr.pins.length; ++i) {
            if (pinMgr.pins[i].id === pinId) {
                var nextLayer = (pinMgr.pins[i].layer === "bottom") ? "top" : "bottom"
                pinMgr.updatePin(pinId, { layer: nextLayer })
                pinMgr.toastRequested(
                    nextLayer === "top" ? "󰐃" : "󰍹",
                    nextLayer === "top" ? I18n.t("shot.pin_layer_top") : I18n.t("shot.pin_layer_bottom"),
                    ""
                )
                return
            }
        }
    }

    function savePin(pin) {
        if (!pin || !pin.path)
            return
        DaemonService.request("shot", "save_file", { sourcePath: pin.path }, function(ok, data, err) {
            if (ok && data && data.savedPath) {
                pinMgr.shotSaved({
                    action: "save",
                    savedPath: String(data.savedPath),
                    thumbPath: String(data.savedPath),
                    pinPath: pin.path,
                    logicalW: pin.logicalW,
                    logicalH: pin.logicalH
                })
            } else {
                pinMgr.toastRequested("󰅚", I18n.t("shot.toast_error_save"), String(err || "save failed"))
            }
        }, 5000)
    }

    function closePin(pinId) {
        var removedPath = ""
        var removedTemp = false
        var list = []
        for (var i = 0; i < pinMgr.pins.length; ++i) {
            var p = pinMgr.pins[i]
            if (p.id === pinId) {
                removedPath = p.path
                removedTemp = p.isTemp === true
            } else {
                list.push(p)
            }
        }
        pinMgr.pins = list
        if (removedTemp && removedPath.length > 0)
            pinMgr._removeTempSafe(removedPath)
    }

    function removePin(id) { closePin(id) }

    function clearPins() {
        var old = pinMgr.pins.slice()
        pinMgr.pins = []
        for (var i = 0; i < old.length; ++i) {
            if (old[i] && old[i].isTemp)
                pinMgr._removeTempSafe(old[i].path)
        }
    }

    Component.onDestruction: pinMgr.clearPins()

    Loader {
        id: topHostLoader
        active: pinMgr.topPins.length > 0
        sourceComponent: Component {
            ShotPinLayerHost {
                pinMgr: pinMgr
                suspended: pinMgr.suspended
                layerPins: pinMgr.topPins
                wlrLayer: WlrLayer.Top
                layerNs: "qsua-shot-pin-top"
            }
        }
    }

    Loader {
        id: bottomHostLoader
        active: pinMgr.bottomPins.length > 0
        sourceComponent: Component {
            ShotPinLayerHost {
                pinMgr: pinMgr
                suspended: pinMgr.suspended
                layerPins: pinMgr.bottomPins
                wlrLayer: WlrLayer.Bottom
                layerNs: "qsua-shot-pin-bottom"
            }
        }
    }
}
