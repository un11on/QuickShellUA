import QtQuick
import Quickshell.Io
import "WifiQrUtil.js" as WifiQrUtil

// WifiQrFetcher — event-driven loader for the currently active Wi-Fi
// connection name + PSK. Runs only on explicit fetch() (no timers, 0 idle CPU).
// SECURITY: the PSK is never logged, never written to disk and only kept in
// memory until the owner calls reset().
Item {
    id: root

    visible: false
    width: 0
    height: 0

    property string ssid: ""
    property string password: ""
    property bool busy: false
    property string errorKey: ""
    property bool openNetwork: false

    property string _connectionName: ""
    property int _generation: 0

    signal finished()

    function fetch() {
        if (root.busy)
            return
        root._generation++
        root.ssid = ""
        root.password = ""
        root.errorKey = ""
        root.openNetwork = false
        root._connectionName = ""
        root.busy = true
        activeProc.generation = root._generation
        activeProc.running = true
    }

    function reset() {
        root._generation++
        if (activeProc.running)
            activeProc.running = false
        if (pskProc.running)
            pskProc.running = false
        root.ssid = ""
        root.password = ""
        root.errorKey = ""
        root.openNetwork = false
        root._connectionName = ""
        root.busy = false
    }

    Process {
        id: activeProc
        property int generation: 0
        command: ["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show", "--active"]
        stdout: StdioCollector { id: activeOut; waitForEnd: true }
        onExited: function(code) {
            if (activeProc.generation !== root._generation)
                return
            if (code !== 0) {
                root.busy = false
                root.errorKey = "wifi_qr.err_no_wifi"
                root.finished()
                return
            }
            var conn = WifiQrUtil.parseActiveWifiConnection(String(activeOut.text || ""))
            if (conn.length === 0) {
                root.busy = false
                root.errorKey = "wifi_qr.err_no_wifi"
                root.finished()
                return
            }
            root._connectionName = conn
            root.ssid = conn
            pskProc.generation = root._generation
            pskProc.running = true
        }
    }

    Process {
        id: pskProc
        property int generation: 0
        command: ["nmcli", "-s", "-g", "802-11-wireless-security.psk", "connection", "show", root._connectionName]
        stdout: StdioCollector { id: pskOut; waitForEnd: true }
        onExited: function(code) {
            if (pskProc.generation !== root._generation)
                return
            root.busy = false
            if (code !== 0) {
                root.errorKey = "wifi_qr.err_password_unavailable"
                root.password = ""
                root.finished()
                return
            }
            // Keep the PSK in memory only; strip nmcli's trailing newline.
            var raw = String(pskOut.text || "").replace(/\r?\n$/, "")
            root.password = raw
            root.openNetwork = raw.length === 0
            root.finished()
        }
    }
}
