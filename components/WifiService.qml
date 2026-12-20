pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// Event-driven Wi-Fi state for the bar and Dashboard. The full network list is
// still owned by WifiMenu while it is open; this service only tracks radio and
// active connection and reacts to `nmcli monitor` events.
QtObject {
    id: root

    property bool wifiOn: false
    property bool hasAdapter: false
    property bool backendAvailable: true
    property bool backendChecked: false
    property bool scanning: false
    property string wifiDevice: ""
    property string activeSsid: ""
    property string connectedSsid: ""
    property int connectedSignal: 0
    readonly property bool connected: connectedSsid.length > 0
    property string errorKey: ""
    property string errorRaw: ""
    readonly property string errorText: root.errorKey !== ""
        ? I18n.t(root.errorKey) : root.errorRaw

    property bool _monitorRunning: false
    property int _reconnectAttempts: 0
    property bool _dirty: false

    function refreshSummary() {
        if (!radioGet.running) radioGet.running = true
        if (!deviceGet.running) deviceGet.running = true
        if (!activeGet.running) activeGet.running = true
    }

    property Timer debounce: Timer {
        interval: 300
        repeat: false
        onTriggered: root.refreshSummary()
    }

    function scheduleRefresh() {
        root._dirty = true
        root.debounce.restart()
    }

    function setWifi(on) {
        if (radioSet.running) return
        root.errorKey = ""
        root.errorRaw = ""
        radioSet.command = ["nmcli", "radio", "wifi", on ? "on" : "off"]
        radioSet.running = true
    }

    function toggleWifi() {
        root.setWifi(!root.wifiOn)
    }

    property Process radioGet: Process {
        command: ["nmcli", "radio", "wifi"]
        stdout: StdioCollector {
            onStreamFinished: {
                var on = text.trim() === "enabled"
                if (root.wifiOn !== on) root.wifiOn = on
                root.backendChecked = true
                root.backendAvailable = true
            }
        }
        onExited: function(code) {
            root.backendChecked = true
            root.backendAvailable = code === 0
        }
    }

    property Process radioSet: Process {
        stderr: StdioCollector { id: radioSetErr }
        onExited: function(code) {
            if (code !== 0) {
                var err = radioSetErr.text.trim()
                if (err.length > 0) {
                    root.errorKey = ""
                    root.errorRaw = err
                } else {
                    root.errorKey = "wifimenu.failed_to_switch_wi_fi"
                    root.errorRaw = ""
                }
            }
            root.refreshSummary()
        }
    }

    property Process deviceGet: Process {
        command: ["nmcli", "-t", "-f", "DEVICE,TYPE", "device"]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n")
                var dev = ""
                for (var i = 0; i < lines.length; ++i) {
                    var parts = lines[i].split(":")
                    if (parts.length >= 2 && parts[1] === "wifi") { dev = parts[0]; break }
                }
                root.wifiDevice = dev
                root.hasAdapter = dev.length > 0
            }
        }
        onExited: function(code) {
            root.backendChecked = true
            root.backendAvailable = code === 0
            if (code !== 0) root.hasAdapter = false
        }
    }

    property Process activeGet: Process {
        command: ["sh", "-c",
            "nmcli -t -f IN-USE,SSID,SIGNAL device wifi list --rescan no 2>/dev/null | grep '^\\*' | head -n1"]
        stdout: StdioCollector {
            onStreamFinished: {
                var line = text.trim()
                var ssid = "", sig = 0
                if (line.length > 0) {
                    var parts = line.split(":")
                    if (parts.length >= 3) {
                        ssid = parts[1]
                        sig = parseInt(parts[2], 10) || 0
                    }
                }
                root.connectedSsid = ssid
                root.activeSsid = ssid
                root.connectedSignal = sig
            }
        }
    }

    // Event source. Any line means NetworkManager changed something; parsing
    // the localized text is unnecessary and brittle, so just debounce a refresh.
    property Process monitorProc: Process {
        command: ["nmcli", "monitor"]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root.scheduleRefresh() }
        }
        onStarted: {
            root._monitorRunning = true
            root._reconnectAttempts = 0
            root.refreshSummary()
        }
        onExited: function(code) {
            root._monitorRunning = false
            if (code === 127 || code === 5) {
                root.backendAvailable = false
                root.backendChecked = true
            }
            root._reconnectAttempts = Math.min(root._reconnectAttempts + 1, 6)
            reconnectTimer.interval = Math.min(30000, 1000 * Math.pow(2, root._reconnectAttempts - 1))
            reconnectTimer.restart()
        }
    }

    property Timer reconnectTimer: Timer {
        interval: 2000
        repeat: false
        onTriggered: if (!root._monitorRunning) root.monitorProc.running = true
    }

    // Low-frequency fallback used only when `nmcli monitor` is unavailable.
    property Timer fallbackTimer: Timer {
        interval: 60000
        repeat: true
        running: !root._monitorRunning
        onTriggered: root.refreshSummary()
    }

    Component.onCompleted: {
        root.refreshSummary()
        root.monitorProc.running = true
    }
}
