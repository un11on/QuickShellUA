pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// CtrlService — клиент встроенного D-Bus сервиса `ctrl` внутри `bin/qsua daemon`.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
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

    // ---------------- Power Profiles state ----------------
    property bool powerAvailable: false
    property string powerProfile: ""
    property var powerProfiles: []

    // ---------------- Brightness state ----------------
    property bool brightnessAvailable: false
    property string brightnessDevice: ""
    property var brightnessDevices: []
    property int brightnessRaw: 0
    property int brightnessMax: 1
    property real brightnessValue: 0.0
    property int brightnessPercent: 0

    signal snapshotReceived()
    signal wifiUpdated()
    signal bluetoothUpdated()
    signal powerUpdated()
    signal brightnessUpdated()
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
        root.bluetoothUpdated()
    }

    function _applyPower(p) {
        if (!p || typeof p !== "object")
            return
        root.powerAvailable = p.available === true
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

    function _handleMessage(msg) {
        if (!msg || typeof msg !== "object")
            return

        if (msg.type === "snapshot") {
            root._applyWifi(msg.wifi)
            root._applyBluetooth(msg.bluetooth)
            root._applyPower(msg.power)
            root._applyBrightness(msg.brightness)
            root.snapshotLoaded = true
            root.active = true
            root.snapshotReceived()
        } else if (msg.type === "wifi") {
            root._applyWifi(msg.data)
        } else if (msg.type === "bluetooth") {
            root._applyBluetooth(msg.data)
        } else if (msg.type === "power") {
            root._applyPower(msg.data)
        } else if (msg.type === "brightness") {
            root._applyBrightness(msg.data)
        } else if (msg.type === "system" && msg.event === "prepareForSleep") {
            root.prepareForSleep(msg.sleeping === true)
        } else if (msg.type === "reply") {
            var key = String(msg.id)
            var cb = root._callbacks[key]
            if (cb) {
                delete root._callbacks[key]
                try {
                    cb(msg.ok === true, String(msg.error || ""))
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

    function powerSet(profile, cb) { return root.sendCommand("power.set", { profile: String(profile || "") }, cb) }
    function brightnessSet(args, cb) { return root.sendCommand("brightness.set", args || ({}), cb) }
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
