pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// HyprService — клиент встроенного сервиса `hypr` внутри `bin/qsua daemon`.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
    property bool active: false
    readonly property bool daemonRunning: DaemonService.running
    property bool available: false
    property int _nextReqId: 1
    property var _callbacks: ({})

    // ---------------- Live Hyprland state ----------------
    property var monitors: []
    property var workspaces: []
    property var activeWorkspace: null
    property var activeWindow: ({ address: "", class: "", title: "", workspaceId: 0, fullscreen: false, fullscreenMode: 0 })
    property var layout: ({ keyboard: "", keymap: "", layoutString: "", activeIndex: 0 })
    property bool fullscreen: false
    property int fullscreenMode: 0
    readonly property bool trueFullscreen: (fullscreenMode & 2) !== 0
    property bool capsLock: false
    property bool numLock: false
    property var sharing: ({ active: false, type: "", name: "" })

    signal snapshotReceived()
    signal monitorsUpdated()
    signal workspacesUpdated()
    signal activeWindowUpdated()
    signal layoutUpdated()
    signal fullscreenUpdated(bool active)
    signal ledsUpdated(bool capsLock, bool numLock)
    signal sharingUpdated(var sharing)
    signal edgeEvent(string event, var data)

    function _handleMessage(msg) {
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
            root.fullscreenMode = msg.fullscreenMode !== undefined
                ? Number(msg.fullscreenMode)
                : ((msg.activeWindow && msg.activeWindow.fullscreenMode !== undefined)
                    ? Number(msg.activeWindow.fullscreenMode)
                    : (root.fullscreen ? 2 : 0))
            if (msg.leds) {
                root.capsLock = msg.leds.capsLock === true
                root.numLock = msg.leds.numLock === true
            }
            if (msg.sharing) {
                root.sharing = msg.sharing
            }
            root.active = true
            root.snapshotReceived()
        } else if (msg.type === "workspaces") {
            root.workspaces = Array.isArray(msg.workspaces) ? msg.workspaces : []
            root.activeWorkspace = msg.activeWorkspace || null
            root.workspacesUpdated()
        } else if (msg.type === "activewindow") {
            if (msg.data) {
                root.activeWindow = msg.data
                if (msg.data.fullscreenMode !== undefined)
                    root.fullscreenMode = Number(msg.data.fullscreenMode)
            }
            root.activeWindowUpdated()
        } else if (msg.type === "layout") {
            if (msg.data) root.layout = msg.data
            root.layoutUpdated()
        } else if (msg.type === "monitors") {
            root.monitors = Array.isArray(msg.data) ? msg.data : []
            root.monitorsUpdated()
        } else if (msg.type === "fullscreen") {
            root.fullscreen = msg.active === true
            root.fullscreenMode = msg.mode !== undefined
                ? Number(msg.mode)
                : (root.fullscreen ? 2 : 0)
            root.fullscreenUpdated(root.fullscreen)
        } else if (msg.type === "leds") {
            if (msg.data) {
                root.capsLock = msg.data.capsLock === true
                root.numLock = msg.data.numLock === true
                root.ledsUpdated(root.capsLock, root.numLock)
            }
        } else if (msg.type === "sharing") {
            if (msg.data) {
                root.sharing = msg.data
                root.sharingUpdated(root.sharing)
            }
        } else if (msg.type === "edge") {
            root.edgeEvent(String(msg.event || ""), msg.data || ({}))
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
        if (!root.active || !DaemonService.running) {
            if (typeof callback === "function")
                callback(false, null, "hypr-d unavailable")
            return false
        }
        var reqId = root._nextReqId++
        if (typeof callback === "function")
            root._callbacks[String(reqId)] = callback
        return DaemonService.send("hypr", {
            id: reqId,
            cmd: String(cmd || ""),
            args: args && typeof args === "object" ? args : ({})
        })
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
    function evalDispatch(expr, cb) {
        return root.sendCommand("hypr.eval_dispatch", { expr: String(expr || "") }, cb)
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

    function setVideoShowcase(enabled, cb) {
        var flag = enabled === true ? "true" : "false"
        return root.evalLua("if _G.qsua_set_video_showcase then _G.qsua_set_video_showcase(" + flag + ") end", cb)
    }

    property Connections _showcaseConfigConn: Connections {
        target: Config
        function onVideoShowcaseModeChanged() {
            if (root.active)
                root.setVideoShowcase(Config.videoShowcaseMode)
        }
    }

    property Connections _showcaseSelfConn: Connections {
        target: root
        function onSnapshotReceived() {
            root.setVideoShowcase(Config.videoShowcaseMode)
        }
        function onHyprEvent(name, data) {
            if (name === "configreloaded")
                root.setVideoShowcase(Config.videoShowcaseMode)
        }
    }

    Component.onCompleted: {
        DaemonService.registerService(
            "hypr",
            function(msg) { root._handleMessage(msg) },
            function(code) {
                root.active = false
                root._failAllPending("qsua daemon exited (" + code + ")")
            }
        )
    }
}
