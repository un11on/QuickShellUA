pragma Singleton
import QtQuick
import Quickshell
import "."

// Backlight state and actions via native CtrlService (sysfs + inotify + login1 D-Bus).
QtObject {
    id: root

    property string device: ""
    property real value: 0
    property real maxValue: 1
    property real pending: -1
    readonly property bool available: device.length > 0

    function _syncFromCtrl() {
        if (!CtrlService.active)
            return
        if (CtrlService.brightnessAvailable && CtrlService.brightnessDevice.length > 0) {
            root.device = CtrlService.brightnessDevice
            root.maxValue = Math.max(1, CtrlService.brightnessMax)
            if (root.pending < 0)
                root.value = Math.max(0, Math.min(1, CtrlService.brightnessValue))
        } else {
            root.device = ""
        }
    }

    property Connections ctrlConn: Connections {
        target: CtrlService
        function onSnapshotReceived() { root._syncFromCtrl() }
        function onBrightnessUpdated() { root._syncFromCtrl() }
        function onActiveChanged() {
            if (CtrlService.active)
                root._syncFromCtrl()
        }
    }

    function findDevice() {
        root._syncFromCtrl()
    }

    function refresh() {
        root._syncFromCtrl()
    }

    property Timer _applyTimer: Timer {
        interval: 35
        repeat: false
        onTriggered: root.applyBrightness()
    }

    function setPending(value) {
        var v = Number(value)
        if (isNaN(v)) return
        root.pending = Math.max(0.01, Math.min(1, v))
        if (!_applyTimer.running)
            _applyTimer.start()
    }

    function applyBrightness() {
        _applyTimer.stop()
        if (root.pending < 0 || root.device.length === 0) return
        var pct = Math.max(1, Math.min(100, Math.round(root.pending * 100)))
        var targetVal = Math.max(0.01, Math.min(1, pct / 100))
        root.pending = -1
        root.value = targetVal
        CtrlService.brightnessSet({ device: root.device, percent: pct, all: true })
    }

    function setInternalPercent(percent) {
        var pct = Math.max(1, Math.min(100, Math.round(Number(percent))))
        if (isNaN(pct) || root.device.length === 0) return false
        root.pending = -1
        root.value = pct / 100
        CtrlService.brightnessSet({ device: root.device, percent: pct, all: false })
        return true
    }

    function setExternalPercent(bus, percent) {
        var pct = Math.max(0, Math.min(100, Math.round(Number(percent))))
        if (isNaN(pct)) return false
        CtrlService.brightnessSet({ bus: Number(bus), percent: pct })
        return true
    }

    function setBrightnessPercent(percent) {
        var v = Number(percent)
        if (isNaN(v) || !root.available) return false
        root.pending = Math.max(0.01, Math.min(1, v / 100))
        root.applyBrightness()
        return true
    }

    function adjustBrightness(delta) {
        if (!root.available) return false
        var base = root.pending >= 0 ? root.pending : root.value
        return root.setBrightnessPercent((base + Number(delta)) * 100)
    }

    Component.onCompleted: {
        if (CtrlService.active)
            root._syncFromCtrl()
    }
}
