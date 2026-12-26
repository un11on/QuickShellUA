pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.UPower

// Native UPower battery service (0 Process, 0 sysfs polling).
QtObject {
    id: root

    property int subscriberCount: 0

    readonly property var _dev: UPower.displayDevice
    readonly property bool hasBattery: !!(_dev && _dev.ready && _dev.isLaptopBattery)
    readonly property int percentage: {
        if (!hasBattery || !_dev) return 0
        var p = Number(_dev.percentage || 0)
        if (!isFinite(p) || p < 0) return 0
        return Math.max(0, Math.min(100, Math.round(p <= 1.0 ? p * 100 : p)))
    }
    readonly property string status: {
        if (!hasBattery || !_dev) return "Unknown"
        switch (_dev.state) {
            case UPowerDeviceState.Charging: return "Charging"
            case UPowerDeviceState.Discharging: return "Discharging"
            case UPowerDeviceState.FullyCharged: return "Full"
            case UPowerDeviceState.PendingCharge: return "Not charging"
            case UPowerDeviceState.PendingDischarge: return "Discharging"
            default: return "Unknown"
        }
    }
    readonly property real powerWatts: hasBattery ? Math.abs(Number(_dev.changeRate || 0)) : 0.0
    readonly property bool acOnline: !UPower.onBattery
    readonly property real timeRemainingHours: {
        if (!hasBattery || !_dev) return 0
        if (_dev.state === UPowerDeviceState.Discharging && _dev.timeToEmpty > 0)
            return Number(_dev.timeToEmpty) / 3600.0
        if (_dev.state === UPowerDeviceState.Charging && _dev.timeToFull > 0)
            return Number(_dev.timeToFull) / 3600.0
        return 0
    }

    function acquire() {
        root.subscriberCount++
    }

    function release() {
        root.subscriberCount = Math.max(0, root.subscriberCount - 1)
    }

    function refresh() {}
}
