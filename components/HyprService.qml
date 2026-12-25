pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// HyprService — единый клиент нативного Rust-демона `bin/hypr-d`.
//
// Подключается напрямую к UNIX-сокетам Hyprland (`.socket.sock` /
// `.socket2.sock`) и системным LED-индикаторам CapsLock/NumLock без спавна
// `hyprctl` (0% CPU в простое).
//
// Если `bin/hypr-d` отсутствует или упал, `active === false`, и потребители
// (`OsdService`, `EffectGovernor`, `MonitorManager`) автоматически используют
// встроенный fallback.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
    property bool active: false
    property bool daemonRunning: false
    property bool available: false
    property int _restartAttempts: 0
    property int _nextReqId: 1
    property var _callbacks: ({})

    // ---------------- Live Hyprland state ----------------
    property var monitors: []
    property var workspaces: []
    property var activeWorkspace: null
    property var activeWindow: ({ address: "", class: "", title: "", workspaceId: 0, fullscreen: false })
    property var layout: ({ keyboard: "", keymap: "", layoutString: "", activeIndex: 0 })
    property bool fullscreen: false
    property bool capsLock: false
    property bool numLock: false

    signal snapshotReceived()
    signal monitorsUpdated()
    signal workspacesUpdated()
    signal activeWindowUpdated()
    signal layoutUpdated()
    signal fullscreenUpdated(bool active)
    signal ledsUpdated(bool capsLock, bool numLock)

    function _handleLine(line) {
        var text = String(line || "").trim()
        if (text.length === 0 || text.charAt(0) !== "{")
            return
        var msg
        try {
            msg = JSON.parse(text)
        } catch (e) {
            return
        }
        if (!msg || typeof msg !== "object")
            return

        if (msg.type === "snapshot") {
            root.available = msg.available === true
            root.monitors = Array.isArray(msg.monitors) ? msg.monitors : []
            root.workspaces = Array.isArray(msg.workspaces) ? msg.workspaces : []
            root.activeWorkspace = msg.activeWorkspace || null
            if (msg.activeWindow) root.activeWindow = msg.activeWindow
            if (msg.layout) root.layout = msg.layout
            root.fullscreen = msg.fullscreen === true
            if (msg.leds) {
                root.capsLock = msg.leds.capsLock === true
                root.numLock = msg.leds.numLock === true
            }
            root.active = true
            root._restartAttempts = 0
            root.snapshotReceived()
        } else if (msg.type === "workspaces") {
            root.workspaces = Array.isArray(msg.workspaces) ? msg.workspaces : []
            root.activeWorkspace = msg.activeWorkspace || null
            root.workspacesUpdated()
        } else if (msg.type === "activewindow") {
            if (msg.data) root.activeWindow = msg.data
            root.activeWindowUpdated()
        } else if (msg.type === "layout") {
            if (msg.data) root.layout = msg.data
            root.layoutUpdated()
        } else if (msg.type === "monitors") {
            root.monitors = Array.isArray(msg.data) ? msg.data : []
            root.monitorsUpdated()
        } else if (msg.type === "fullscreen") {
            root.fullscreen = msg.active === true
            root.fullscreenUpdated(root.fullscreen)
        } else if (msg.type === "leds") {
            if (msg.data) {
                root.capsLock = msg.data.capsLock === true
                root.numLock = msg.data.numLock === true
                root.ledsUpdated(root.capsLock, root.numLock)
            }
        } else if (msg.type === "reply") {
            var key = String(msg.id)
            var cb = root._callbacks[key]
            if (cb) {
                delete root._callbacks[key]
                try {
                    cb(msg.ok === true, msg.data !== undefined ? msg.data : null, String(msg.error || ""))
                } catch (err) {
                    console.warn("HyprService: reply callback error:", err)
                }
            }
        }
    }

    function _failAllPending(reason) {
        var map = root._callbacks
        root._callbacks = ({})
        for (var k in map) {
            if (typeof map[k] === "function") {
                try { map[k](false, null, reason) } catch (e) {}
            }
        }
    }

    function sendCommand(cmd, args, callback) {
        if (!root.active || !daemonProc.running) {
            if (typeof callback === "function")
                callback(false, null, "hypr-d unavailable")
            return false
        }
        var reqId = root._nextReqId++
        if (typeof callback === "function")
            root._callbacks[String(reqId)] = callback
        var payload = JSON.stringify({
            id: reqId,
            cmd: String(cmd || ""),
            args: args && typeof args === "object" ? args : ({})
        })
        daemonProc.write(payload + "\n")
        return true
    }

    function pollLeds(cb) { return root.sendCommand("leds.poll", {}, cb) }
    function query(q, cb) { return root.sendCommand("query", { query: String(q || "") }, cb) }
    function dispatch(dispatcher, arg, cb) {
        return root.sendCommand("dispatch", {
            dispatcher: String(dispatcher || ""),
            arg: String(arg || "")
        }, cb)
    }
    function evalLua(code, cb) {
        return root.sendCommand("eval", { code: String(code || "") }, cb)
    }
    function keyword(key, value, cb) {
        return root.sendCommand("keyword", {
            key: String(key || ""),
            value: String(value !== undefined && value !== null ? value : "")
        }, cb)
    }
    function batch(commands, cb) {
        return root.sendCommand("batch", {
            commands: Array.isArray(commands) ? commands : []
        }, cb)
    }
    function setCursor(theme, size, cb) {
        return root.sendCommand("setcursor", {
            theme: String(theme || ""),
            size: Number(size || 24)
        }, cb)
    }
    function switchXkbLayout(device, cmd, cb) {
        return root.sendCommand("switchxkblayout", {
            device: String(device || "current"),
            cmd: String(cmd || "next")
        }, cb)
    }
    function applyMonitors(rules, cb) {
        return root.sendCommand("hypr.monitors.apply", { rules: Array.isArray(rules) ? rules : [] }, cb)
    }

    property Process daemonProc: Process {
        stdinEnabled: true
        command: ["sh", "-c", "[ -x \"$1\" ] && exec \"$1\" hypr || exit 127", "sh", root.binaryPath]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root._handleLine(line) }
        }
        onStarted: root.daemonRunning = true
        onExited: function(code) {
            root.daemonRunning = false
            root.active = false
            root._failAllPending("hypr-d exited (" + code + ")")
            if (code === 127)
                return
            if (root._restartAttempts < 5) {
                root._restartAttempts++
                restartTimer.interval = Math.min(30000, 1000 * Math.pow(2, root._restartAttempts - 1))
                restartTimer.restart()
            }
        }
    }

    property Timer restartTimer: Timer {
        interval: 2000
        repeat: false
        onTriggered: {
            if (!daemonProc.running)
                daemonProc.running = true
        }
    }

    Component.onCompleted: {
        daemonProc.running = true
    }
}
