pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// CtrlService — клиент встроенного D-Bus сервиса `ctrl` внутри `bin/qsua daemon`.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Paths.qsuaBin
    property bool active: false
    readonly property bool daemonRunning: DaemonService.running
    property bool snapshotLoaded: false
    property int _nextReqId: 1
    property var _callbacks: ({})

    // ---------------- Wi-Fi state ----------------
    property bool wifiAvailable: false
    property bool wifiHasAdapter: false
    property bool wifiOn: false
    property string wifiDevice: ""
    property string wifiActiveSsid: ""
    property string wifiConnectedSsid: ""
    property int wifiConnectedSignal: 0
    property string wifiIpAddress: ""
    property string wifiConnectionType: ""
    property var wifiSavedNames: []
    property var wifiNetworks: []

    // ---------------- Bluetooth state ----------------
    property bool btAvailable: false
    property bool btHasAdapter: false
    property string btAdapterName: ""
    property bool btEnabled: false
    property bool btBlocked: false
    property bool btDiscovering: false
    property bool btDiscoverable: false
    property var btDevices: []
    property var _btLowBatteryNotified: ({})

    function _normBtMac(raw) {
        return String(raw || "").replace(/[^0-9a-fA-F]/g, "").toLowerCase()
    }

    // Returns 0..100 integer if battery is known (BlueZ Battery1 + UPower), or -1 otherwise.
    function btBatteryPercentFor(dev) {
        if (!dev)
            return -1
        var targetMac = root._normBtMac(dev.address || dev.mac || "")
        var targetName = String(dev.name || dev.alias || dev.deviceName || "").trim().toLowerCase()
        var list = root.btDevices || []
        for (var i = 0; i < list.length; ++i) {
            var c = list[i]
            if (!c)
                continue
            var cMac = root._normBtMac(c.address || c.mac || "")
            var cName = String(c.name || c.alias || "").trim().toLowerCase()
            var matched = (targetMac.length === 12 && cMac === targetMac)
                || (targetMac.length === 0 && targetName.length > 0 && cName === targetName)
            if (matched) {
                if (c.batteryPercent !== undefined && c.batteryPercent !== null)
                    return Math.max(0, Math.min(100, Math.round(Number(c.batteryPercent))))
                if (c.batteryAvailable && c.battery !== undefined && c.battery !== null)
                    return Math.max(0, Math.min(100, Math.round(Number(c.battery) * 100)))
                break
            }
        }
        if (dev.batteryPercent !== undefined && dev.batteryPercent !== null)
            return Math.max(0, Math.min(100, Math.round(Number(dev.batteryPercent))))
        if (dev.batteryAvailable && dev.battery !== undefined && dev.battery !== null)
            return Math.max(0, Math.min(100, Math.round(Number(dev.battery) * 100)))
        return -1
    }

    function _checkBtLowBattery(devices) {
        var map = root._btLowBatteryNotified || ({})
        var present = ({})
        for (var i = 0; i < devices.length; ++i) {
            var d = devices[i]
            if (!d)
                continue
            var key = root._normBtMac(d.address || d.mac || "") || String(d.path || d.name || "")
            if (!key)
                continue
            present[key] = true
            if (!d.connected) {
                delete map[key]
                continue
            }
            if (d.batteryPercent === undefined || d.batteryPercent === null)
                continue
            var pct = Math.round(Number(d.batteryPercent))
            if (pct > 20) {
                delete map[key]
            } else if (pct < 15 && !map[key]) {
                map[key] = true
                var devName = String(d.name || d.alias || d.mac || "Bluetooth")
                Quickshell.execDetached([
                    "notify-send", "-a", "QuickShellUA", "-u", "normal", "-i", "battery-low",
                    I18n.t("bluetooth_battery.low_title"),
                    I18n.t("bluetooth_battery.low_body", { name: devName, percent: pct })
                ])
            }
        }
        for (var k in map) {
            if (!present[k])
                delete map[k]
        }
        root._btLowBatteryNotified = map
    }

    // ---------------- Power Profiles state ----------------
    property bool powerAvailable: false
    property bool hasPowerProfiles: false
    property string powerProfile: ""
    property var powerProfiles: []

    // ---------------- Hardware capability convenience flags ----------------
    readonly property bool hasBacklight: root.brightnessAvailable
    readonly property bool hasBluetooth: root.btHasAdapter

    // ---------------- Brightness state ----------------
    property bool brightnessAvailable: false
    property string brightnessDevice: ""
    property var brightnessDevices: []
    property int brightnessRaw: 0
    property int brightnessMax: 1
    property real brightnessValue: 0.0
    property int brightnessPercent: 0
    property var externalDisplays: []
    property string ddcStatus: "no_displays"
    property string ddcPermissionHint: ""
    property int _lastMonitorCount: -1

    property Timer _ddcMonitorDebounce: Timer {
        interval: 450
        repeat: false
        onTriggered: {
            if (root.active)
                root.refreshDdc()
        }
    }

    property Connections _hyprMonConn: Connections {
        target: CompositorService
        function onMonitorsUpdated() {
            var cnt = Array.isArray(CompositorService.monitors) ? CompositorService.monitors.length : 0
            if (root._lastMonitorCount >= 0 && cnt !== root._lastMonitorCount) {
                root._ddcMonitorDebounce.restart()
            }
            root._lastMonitorCount = cnt
        }
    }

    // ---------------- Night Light (CTM) state ----------------
    property bool nightLightAvailable: false
    property bool nightLightBlocked: false
    property bool nightLightEnabled: false
    property int nightLightTemperature: 4500
    property real nightLightGamma: 1.0
    property bool nightLightScheduleEnabled: false
    property bool nightLightPausedByFullscreen: false
    property bool nightLightActiveNow: false

    signal snapshotReceived()
    signal wifiUpdated()
    signal bluetoothUpdated()
    signal powerUpdated()
    signal brightnessUpdated()
    signal nightLightUpdated()
    signal btPairRequest(var req)
    signal btPairCancel(string requestId)
    signal prepareForSleep(bool sleeping)

    function _applyWifi(w) {
        if (!w || typeof w !== "object")
            return
        root.wifiAvailable = w.available === true
        root.wifiHasAdapter = w.hasAdapter === true
        root.wifiOn = w.wifiOn === true
        root.wifiDevice = String(w.device || "")
        root.wifiActiveSsid = String(w.activeSsid || "")
        root.wifiConnectedSsid = String(w.connectedSsid || "")
        root.wifiConnectedSignal = Number(w.connectedSignal || 0)
        root.wifiIpAddress = String(w.ipAddress || "")
        root.wifiConnectionType = String(w.connectionType || "")
        root.wifiSavedNames = Array.isArray(w.savedNames) ? w.savedNames : []
        root.wifiNetworks = Array.isArray(w.networks) ? w.networks : []
        root.wifiUpdated()
    }

    function _applyBluetooth(b) {
        if (!b || typeof b !== "object")
            return
        root.btAvailable = b.available === true
        root.btHasAdapter = b.hasAdapter === true
        root.btAdapterName = String(b.adapterName || "")
        root.btEnabled = b.enabled === true
        root.btBlocked = b.blocked === true
        root.btDiscovering = b.discovering === true
        root.btDiscoverable = b.discoverable === true
        root.btDevices = Array.isArray(b.devices) ? b.devices : []
        root._checkBtLowBattery(root.btDevices)
        root.bluetoothUpdated()
    }

    function _applyPower(p) {
        if (!p || typeof p !== "object")
            return
        root.powerAvailable = p.available === true
        root.hasPowerProfiles = (p.hasPowerProfiles === true) || (p.available === true)
        root.powerProfile = String(p.activeProfile || "")
        root.powerProfiles = Array.isArray(p.profiles) ? p.profiles : []
        root.powerUpdated()
    }

    function _applyBrightness(br) {
        if (!br || typeof br !== "object")
            return
        root.brightnessAvailable = br.available === true
        root.brightnessDevice = String(br.device || "")
        root.brightnessDevices = Array.isArray(br.devices) ? br.devices : []
        root.brightnessRaw = Number(br.raw || 0)
        root.brightnessMax = Math.max(1, Number(br.max || 1))
        root.brightnessValue = Number(br.value || 0)
        root.brightnessPercent = Number(br.percent || 0)
        root.brightnessUpdated()
    }

    function _applyNightLight(nl) {
        if (!nl || typeof nl !== "object")
            return
        root.nightLightAvailable = nl.available === true
        root.nightLightBlocked = nl.blocked === true
        root.nightLightEnabled = nl.enabled === true
        root.nightLightTemperature = Number(nl.temperature || 4500)
        root.nightLightGamma = Number(nl.gamma || 1.0)
        root.nightLightScheduleEnabled = nl.scheduleEnabled === true
        root.nightLightPausedByFullscreen = nl.pausedByFullscreen === true
        root.nightLightActiveNow = nl.activeNow === true
        root.nightLightUpdated()
    }

    function _syncNightLightFromConfig() {
        var cfg = Config.settings && Config.settings.NightLight ? Config.settings.NightLight : null
        if (!cfg)
            return
        root.nightLightSet({
            enabled: cfg.enabled === true,
            temperature: Number(cfg.temperature || 4500),
            gamma: Number(cfg.gamma || 1.0),
            scheduleEnabled: cfg.scheduleEnabled === true,
            startHour: Number(cfg.startHour !== undefined ? cfg.startHour : 21),
            startMinute: Number(cfg.startMinute || 0),
            endHour: Number(cfg.endHour !== undefined ? cfg.endHour : 7),
            endMinute: Number(cfg.endMinute || 0),
            pauseOnFullscreen: cfg.pauseOnFullscreen !== false
        })
    }

    function _handleMessage(msg) {
        if (!msg || typeof msg !== "object")
            return

        if (msg.type === "snapshot") {
            root._applyWifi(msg.wifi)
            root._applyBluetooth(msg.bluetooth)
            root._applyPower(msg.power)
            root._applyBrightness(msg.brightness)
            if (msg.nightLight)
                root._applyNightLight(msg.nightLight)
            root.snapshotLoaded = true
            root.active = true
            root.snapshotReceived()
            root._syncNightLightFromConfig()
        } else if (msg.type === "wifi") {
            root._applyWifi(msg.data)
        } else if (msg.type === "bluetooth") {
            root._applyBluetooth(msg.data)
        } else if (msg.type === "power") {
            root._applyPower(msg.data)
        } else if (msg.type === "brightness") {
            root._applyBrightness(msg.data)
        } else if (msg.type === "externalDisplays") {
            root.externalDisplays = Array.isArray(msg.displays) ? msg.displays : []
            root.ddcStatus = String(msg.status || (root.externalDisplays.length > 0 ? "ok" : "no_displays"))
            root.ddcPermissionHint = String(msg.permissionHint || "")
            root.brightnessUpdated()
        } else if (msg.type === "nightLight") {
            root._applyNightLight(msg.data)
        } else if (msg.type === "bt.pair_request") {
            root.btPairRequest(msg)
        } else if (msg.type === "bt.pair_cancel") {
            root.btPairCancel(String(msg.requestId || ""))
        } else if (msg.type === "system" && msg.event === "prepareForSleep") {
            root.prepareForSleep(msg.sleeping === true)
        } else if (msg.type === "reply") {
            var key = String(msg.id)
            var cb = root._callbacks[key]
            if (cb) {
                delete root._callbacks[key]
                try {
                    cb(msg.ok === true, String(msg.error || ""), msg.data)
                } catch (err) {
                    console.warn("CtrlService: reply callback error:", err)
                }
            }
        }
    }

    function _failAllPending(reason) {
        var map = root._callbacks
        root._callbacks = ({})
        for (var k in map) {
            if (typeof map[k] === "function") {
                try { map[k](false, reason) } catch (e) {}
            }
        }
    }

    function sendCommand(cmd, args, callback) {
        if (!root.active || !DaemonService.running) {
            if (typeof callback === "function")
                callback(false, "ctrl-d unavailable")
            return false
        }
        var reqId = root._nextReqId++
        if (typeof callback === "function")
            root._callbacks[String(reqId)] = callback
        return DaemonService.send("ctrl", {
            id: reqId,
            cmd: String(cmd || ""),
            args: args && typeof args === "object" ? args : ({})
        })
    }

    // ---------------- Convenience helpers ----------------
    function requestSnapshot(cb) { return root.sendCommand("snapshot", {}, cb) }

    function wifiToggle(enabled, cb) {
        var a = (enabled === undefined || enabled === null) ? ({}) : ({ enabled: enabled === true })
        return root.sendCommand("wifi.toggle", a, cb)
    }
    function wifiScan(cb) { return root.sendCommand("wifi.scan", {}, cb) }
    function wifiConnect(ssid, password, cb) {
        var a = { ssid: String(ssid || "") }
        if (password && String(password).length > 0)
            a.password = String(password)
        return root.sendCommand("wifi.connect", a, cb)
    }
    function wifiDisconnect(cb) { return root.sendCommand("wifi.disconnect", {}, cb) }
    function wifiForget(ssid, cb) { return root.sendCommand("wifi.forget", { ssid: String(ssid || "") }, cb) }

    function btToggle(enabled, cb) {
        var a = (enabled === undefined || enabled === null) ? ({}) : ({ enabled: enabled === true })
        return root.sendCommand("bt.toggle", a, cb)
    }
    function btScan(enabled, cb) {
        var a = (enabled === undefined || enabled === null) ? ({}) : ({ enabled: enabled === true })
        return root.sendCommand("bt.scan", a, cb)
    }
    function btConnect(mac, cb) { return root.sendCommand("bt.connect", { mac: String(mac || "") }, cb) }
    function btDisconnect(mac, cb) { return root.sendCommand("bt.disconnect", { mac: String(mac || "") }, cb) }
    function btPair(mac, cb) { return root.sendCommand("bt.pair", { mac: String(mac || "") }, cb) }
    function btRemove(mac, cb) { return root.sendCommand("bt.remove", { mac: String(mac || "") }, cb) }

    function powerSet(profile, cb) {
        if (!root.hasPowerProfiles) {
            if (typeof cb === "function")
                cb(false, "power profiles unavailable")
            return false
        }
        return root.sendCommand("power.set", { profile: String(profile || "") }, cb)
    }
    function setPowerProfile(profile, cb) { return root.powerSet(profile, cb) }
    function brightnessSet(args, cb) { return root.sendCommand("brightness.set", args || ({}), cb) }
    function brightnessList(cb) {
        return root.sendCommand("brightness.list", {}, function(ok, err, data) {
            if (ok && data && typeof data === "object") {
                if (Array.isArray(data.external))
                    root.externalDisplays = data.external
                root.ddcPermissionHint = String(data.permissionHint || "")
            }
            if (typeof cb === "function")
                cb(ok, err, data)
        })
    }
    function setExternalBrightness(bus, percent, cb) {
        return root.sendCommand("brightness.set", {
            bus: Number(bus),
            percent: Math.round(Math.max(0, Math.min(100, Number(percent))))
        }, cb)
    }
    function refreshDdc(cb) {
        return root.sendCommand("brightness.refresh_ddc", {}, cb)
    }
    function nightLightGet(cb) { return root.sendCommand("nightlight.get", {}, cb) }
    function nightLightSet(patch, cb) { return root.sendCommand("nightlight.set", patch || ({}), cb) }
    function dpmsStatus(cb) { return root.sendCommand("dpms.status", {}, cb) }
    function dpmsSet(on, output, cb) {
        var a = { on: on === true }
        if (output && String(output).length > 0)
            a.output = String(output)
        return root.sendCommand("dpms.set", a, cb)
    }
    function btPairReply(requestId, accept, pin, passkey, cb) {
        var a = { requestId: String(requestId || ""), accept: accept === true }
        if (pin !== undefined && pin !== null && String(pin).length > 0)
            a.pin = String(pin)
        if (passkey !== undefined && passkey !== null && !isNaN(Number(passkey)))
            a.passkey = Number(passkey)
        return root.sendCommand("bt.pair_reply", a, cb)
    }
    function systemPower(action, cb) { return root.sendCommand("system.power", { action: String(action || "") }, cb) }
    function sendNotification(summary, body, icon, timeoutMs, cb) {
        return root.sendCommand("notify.send", {
            appName: "QuickShellUA",
            summary: String(summary || ""),
            body: String(body || ""),
            icon: String(icon || ""),
            timeoutMs: timeoutMs !== undefined ? Number(timeoutMs) : 5000
        }, cb)
    }

    property Connections _fsConn: Connections {
        target: CompositorService
        function onFullscreenChanged() {
            if (root.active && root.nightLightEnabled) {
                root.nightLightSet({ fullscreenActive: CompositorService.fullscreen === true })
            }
        }
    }

    Component.onCompleted: {
        DaemonService.registerService(
            "ctrl",
            function(msg) { root._handleMessage(msg) },
            function(code) {
                root.active = false
                root._failAllPending("qsua daemon exited (" + code + ")")
            }
        )
    }
}
