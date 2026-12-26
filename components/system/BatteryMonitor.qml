pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.UPower
import ".."

// Native UPower + `sysmon.battery` RPC battery telemetry (0 Process / 0 sh).
QtObject {
    id: root

    property int subscriberCount: 0
    property var _consumers: ({})
    property bool detected: false
    property bool busy: false
    property string errorKey: ""
    property var errorParams: ({})
    readonly property string errorText: root.errorKey.length > 0
        ? I18n.t(root.errorKey, root.errorParams)
        : ""
    property var summary: ({ detected: false, hasBattery: false, batteries: [] })
    readonly property bool hasBattery: summary.hasBattery === true
    readonly property var batteries: summary.batteries || []
    readonly property int batteryCount: summary.batteryCount || 0

    function setConsumer(id, on) {
        var key = String(id || "anonymous")
        var active = root._consumers[key] === true
        if (on === true && !active) {
            var c1 = root._consumers
            c1[key] = true
            root._consumers = c1
            root.subscriberCount++
            if (root.subscriberCount === 1) {
                root.refresh()
            }
        } else if (on !== true && active) {
            var c2 = root._consumers
            delete c2[key]
            root._consumers = c2
            root.subscriberCount = Math.max(0, root.subscriberCount - 1)
        }
    }

    function setConsumerOn(id, on) { root.setConsumer(id, on) }
    function ensureDetected() { if (!root.detected) root.refresh() }

    function _normPct(raw) {
        var n = Number(raw)
        if (!isFinite(n) || n < 0)
            return null
        if (n <= 1.0)
            return Math.max(0, Math.min(100, Math.round(n * 100)))
        return Math.max(0, Math.min(100, Math.round(n)))
    }

    function _buildSummary(ext) {
        var dev = UPower.displayDevice
        var upPresent = !!(dev && dev.ready && dev.isLaptopBattery)
        var extPresent = !!(ext && ext.present === true)
        if (!upPresent && !extPresent) {
            return { detected: true, hasBattery: false, batteryCount: 0, batteries: [], acDetected: true, acOnline: !UPower.onBattery }
        }

        var pct = upPresent ? root._normPct(dev.percentage) : null
        if ((pct === null || pct === 0) && extPresent && ext.capacity !== null && ext.capacity !== undefined) {
            pct = Math.max(0, Math.min(100, Math.round(Number(ext.capacity))))
        }
        if (pct === null)
            pct = 0

        var stateStr = extPresent && ext.status ? String(ext.status) : "Unknown"
        if (upPresent) {
            if (dev.state === UPowerDeviceState.Charging) stateStr = "Charging"
            else if (dev.state === UPowerDeviceState.Discharging) stateStr = "Discharging"
            else if (dev.state === UPowerDeviceState.FullyCharged) stateStr = "Full"
            else if (dev.state === UPowerDeviceState.PendingCharge) stateStr = "Not charging"
        }

        var eNow = (extPresent && ext.energyNowWh !== null && ext.energyNowWh !== undefined)
            ? Number(ext.energyNowWh) : (upPresent && dev.energy > 0 ? Number(dev.energy) : null)
        var eFull = (extPresent && ext.energyFullWh !== null && ext.energyFullWh !== undefined)
            ? Number(ext.energyFullWh) : (upPresent && dev.energyCapacity > 0 ? Number(dev.energyCapacity) : null)
        var eDesign = (extPresent && ext.energyFullDesignWh !== null && ext.energyFullDesignWh !== undefined)
            ? Number(ext.energyFullDesignWh) : eFull
        var healthPct = (eDesign !== null && eDesign > 0 && eFull !== null && eFull > 0)
            ? Math.min(100, Math.round((eFull / eDesign) * 100))
            : (upPresent && dev.healthPercentage > 0 ? Math.round(dev.healthPercentage) : null)
        var wearPct = healthPct !== null ? Math.max(0, 100 - healthPct) : null

        var powerW = null
        if (extPresent && ext.powerW !== null && ext.powerW !== undefined) {
            var pwExt = Math.abs(Number(ext.powerW))
            if (isFinite(pwExt) && pwExt <= 350.0)
                powerW = pwExt
        }
        if (powerW === null && upPresent) {
            var pwUp = Math.abs(Number(dev.changeRate || 0))
            if (isFinite(pwUp) && pwUp <= 350.0)
                powerW = pwUp
        }

        var voltageV = (extPresent && ext.voltageV !== null && ext.voltageV !== undefined)
            ? Number(ext.voltageV) : null
        var currentA = (extPresent && ext.currentA !== null && ext.currentA !== undefined)
            ? Number(ext.currentA)
            : ((powerW !== null && voltageV !== null && voltageV > 0.1) ? (powerW / voltageV) : null)

        var timeSec = 0
        if (upPresent) {
            if (dev.state === UPowerDeviceState.Discharging) timeSec = Number(dev.timeToEmpty || 0)
            else if (dev.state === UPowerDeviceState.Charging) timeSec = Number(dev.timeToFull || 0)
        }
        var timeHours = timeSec > 0 ? (timeSec / 3600.0) : null
        if (timeHours === null && powerW !== null && powerW > 0.2) {
            if (stateStr === "Discharging" && eNow !== null && eNow > 0) {
                timeHours = eNow / powerW
                timeSec = Math.round(timeHours * 3600)
            } else if (stateStr === "Charging" && eNow !== null && eFull !== null && eFull > eNow) {
                timeHours = (eFull - eNow) / powerW
                timeSec = Math.round(timeHours * 3600)
            }
        }

        var cycles = (extPresent && ext.cycleCount !== null && ext.cycleCount !== undefined) ? Number(ext.cycleCount) : null
        var tempC = (extPresent && ext.tempC !== null && ext.tempC !== undefined) ? Number(ext.tempC) : null
        var maker = extPresent && ext.manufacturer ? String(ext.manufacturer) : ""
        var modelName = extPresent && ext.modelName ? String(ext.modelName) : (upPresent && dev.model ? String(dev.model) : "")
        var tech = extPresent && ext.technology ? String(ext.technology) : ""

        var bat = {
            name: extPresent && ext.name ? String(ext.name) : "BAT0",
            status: stateStr,
            capacity: pct,
            percentage: pct,
            powerW: powerW,
            voltageV: voltageV,
            currentA: currentA,
            capacityNow: eNow,
            capacityFull: eFull,
            capacityDesign: eDesign,
            capacityUnit: "Wh",
            energyNowWh: eNow,
            energyFullWh: eFull,
            energyFullDesignWh: eDesign,
            healthPercent: healthPct,
            wearPercent: wearPct,
            cycles: cycles,
            cycleCount: cycles,
            temperatureC: tempC,
            tempC: tempC,
            manufacturer: maker,
            model: modelName,
            modelName: modelName,
            technology: tech,
            timeRemainingSec: timeSec,
            timeRemainingHours: timeHours
        }

        return {
            detected: true,
            hasBattery: true,
            batteryCount: 1,
            acDetected: true,
            acOnline: !UPower.onBattery,
            percentage: pct,
            totalCapacity: pct,
            status: stateStr,
            powerW: powerW,
            voltageV: voltageV,
            currentA: currentA,
            capacityNow: eNow,
            capacityFull: eFull,
            capacityDesign: eDesign,
            capacityUnit: "Wh",
            energyNowWh: eNow,
            energyFullWh: eFull,
            energyFullDesignWh: eDesign,
            healthPercent: healthPct,
            wearPercent: wearPct,
            cycles: cycles,
            cycleCount: cycles,
            temperatureC: tempC,
            tempC: tempC,
            manufacturer: maker,
            model: modelName,
            modelName: modelName,
            technology: tech,
            timeRemainingSec: timeSec,
            timeRemainingHours: timeHours,
            batteries: [bat]
        }
    }

    function refresh() {
        if (root.busy)
            return
        if (DaemonService.ready) {
            root.busy = true
            DaemonService.request("sysmon", "battery", {}, function(ok, data, err) {
                root.busy = false
                root.summary = root._buildSummary(ok ? data : null)
                root.detected = true
                root.errorKey = ""
            }, 5000)
        } else {
            root.summary = root._buildSummary(null)
            root.detected = true
            root.errorKey = ""
        }
    }

    property Timer pollTimer: Timer {
        interval: 5000
        repeat: true
        running: root.subscriberCount > 0
        onTriggered: root.refresh()
    }
}
