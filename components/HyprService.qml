pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// ============================================================================
// HyprService — клиент встроенного сервиса `hypr` внутри `bin/qsua daemon`.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
    property bool active: false
    readonly property bool daemonRunning: DaemonService.running
    property bool available: false
    // Hyprland control API detected once by hypr-d: "lua" (0.57+ Lua config) or
    // "classic" (0.45–0.56 / hyprland.conf). Defaults to "lua" until the first snapshot.
    property string configMode: "lua"
    property string hyprVersion: ""
    readonly property bool usingLua: configMode === "lua"
    property int _nextReqId: 1
    property var _callbacks: ({})

    // ---------------- Live Hyprland state ----------------
    property var monitors: []
    property var workspaces: []
    property var clients: []
    property var activeWorkspace: null
    property var activeWindow: ({ address: "", class: "", title: "", workspaceId: 0, fullscreen: false, fullscreenMode: 0 })
    property var layout: ({ keyboard: "", keymap: "", layoutString: "", activeIndex: 0 })
    property bool fullscreen: false
    property int fullscreenMode: 0
    readonly property bool trueFullscreen: (fullscreenMode & 2) !== 0
    property bool capsLock: false
    property bool numLock: false
    property var sharing: ({ active: false, type: "", name: "" })

    property int _clientsWatchers: 0
    property bool _clientsRefreshing: false
    property bool _clientsPending: false
    property bool _monitorsDirty: false

    signal snapshotReceived()
    signal monitorsUpdated()
    signal workspacesUpdated()
    signal clientsUpdated()
    signal activeWindowUpdated()
    signal layoutUpdated()
    signal fullscreenUpdated(bool active)
    signal ledsUpdated(bool capsLock, bool numLock)
    signal sharingUpdated(var sharing)
    signal edgeEvent(string event, var data)

    property Timer _clientsDebounceTimer: Timer {
        interval: 45
        repeat: false
        onTriggered: root.refreshClients()
    }

    property Connections _hyprRawEventsConn: Connections {
        target: Hyprland
        enabled: root.active && root._clientsWatchers > 0
        function onRawEvent(event) {
            if (!event || !event.name)
                return
            const name = String(event.name)
            if (name === "workspace"
                    || name === "workspacev2"
                    || name === "focusedmon"
                    || name === "focusedmonv2"
                    || name === "activespecial"
                    || name === "activespecialv2"
                    || name === "monitoradded"
                    || name === "monitoraddedv2"
                    || name === "monitorremoved"
                    || name === "monitorremovedv2"
                    || name === "configreloaded") {
                root._monitorsDirty = true
                root.scheduleClientsRefresh()
            } else if (name === "openwindow"
                    || name === "closewindow"
                    || name === "movewindow"
                    || name === "movewindowv2"
                    || name === "windowtitle"
                    || name === "windowtitlev2"
                    || name === "changefloatingmode"
                    || name === "fullscreen"
                    || name === "activewindow"
                    || name === "activewindowv2"
                    || name === "pin"
                    || name === "moveintogroup"
                    || name === "moveoutofgroup") {
                root.scheduleClientsRefresh()
            }
        }
    }

    function retainClients() {
        root._clientsWatchers++
        if (root._clientsWatchers === 1 && root.active)
            root.refreshClients()
    }

    function releaseClients() {
        root._clientsWatchers = Math.max(0, root._clientsWatchers - 1)
        if (root._clientsWatchers === 0) {
            _clientsDebounceTimer.stop()
            root._clientsPending = false
        }
    }

    function scheduleClientsRefresh() {
        if (!root.active || root._clientsWatchers <= 0)
            return
        _clientsDebounceTimer.restart()
    }

    function refreshMonitors(cb) {
        if (!root.active) {
            if (typeof cb === "function")
                cb(false, root.monitors)
            return false
        }
        return root.query("j/monitors", function(ok, data) {
            if (ok) {
                let parsed = null
                try {
                    parsed = (typeof data === "string") ? JSON.parse(data) : data
                } catch (e) {
                    parsed = null
                }
                if (Array.isArray(parsed)) {
                    root.monitors = parsed
                    root.monitorsUpdated()
                }
            }
            if (typeof cb === "function") {
                try { cb(ok, root.monitors) } catch (err) {}
            }
        })
    }

    function refreshClients(cb) {
        if (!root.active) {
            if (typeof cb === "function")
                cb(false, root.clients)
            return false
        }
        if (root._clientsRefreshing) {
            root._clientsPending = true
            return true
        }
        root._clientsRefreshing = true
        root._clientsPending = false
        const needMonitors = root._monitorsDirty
        root._monitorsDirty = false
        if (needMonitors)
            root.refreshMonitors()
        return root.query("j/clients", function(ok, data) {
            if (ok) {
                let parsed = null
                try {
                    parsed = (typeof data === "string") ? JSON.parse(data) : data
                } catch (e) {
                    parsed = null
                }
                if (Array.isArray(parsed)) {
                    root.clients = parsed
                    root.clientsUpdated()
                }
            }
            root._clientsRefreshing = false
            if (typeof cb === "function") {
                try { cb(ok, root.clients) } catch (err) {}
            }
            if (root._clientsPending && root._clientsWatchers > 0) {
                root._clientsPending = false
                root.scheduleClientsRefresh()
            }
        })
    }

    function _handleMessage(msg) {
        if (!msg || typeof msg !== "object")
            return

        if (msg.type === "snapshot") {
            root.available = msg.available === true
            if (msg.configMode === "lua" || msg.configMode === "classic")
                root.configMode = msg.configMode
            if (msg.hyprVersion !== undefined)
                root.hyprVersion = String(msg.hyprVersion || "")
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
            root.scheduleClientsRefresh()
        } else if (msg.type === "workspaces") {
            root.workspaces = Array.isArray(msg.workspaces) ? msg.workspaces : []
            root.activeWorkspace = msg.activeWorkspace || null
            // Синхронно оновлюємо activeWorkspace на відповідному моніторі (0ms затримки)
            if (root.activeWorkspace && root.activeWorkspace.id !== undefined
                    && Array.isArray(root.monitors) && root.monitors.length > 0) {
                const awMon = String(root.activeWorkspace.monitor || "")
                const awMonId = root.activeWorkspace.monitorID !== undefined
                    ? Number(root.activeWorkspace.monitorID) : -1
                let patched = false
                const nextMons = []
                for (let mi = 0; mi < root.monitors.length; ++mi) {
                    const m = root.monitors[mi]
                    if (m && ((awMon !== "" && String(m.name || "") === awMon)
                              || (awMonId >= 0 && m.id !== undefined && Number(m.id) === awMonId)
                              || (awMon === "" && awMonId < 0 && root.monitors.length === 1))) {
                        const copy = Object.assign({}, m)
                        copy.activeWorkspace = {
                            id: Number(root.activeWorkspace.id),
                            name: String(root.activeWorkspace.name || root.activeWorkspace.id)
                        }
                        nextMons.push(copy)
                        patched = true
                    } else {
                        nextMons.push(m)
                    }
                }
                if (patched)
                    root.monitors = nextMons
            }
            root._monitorsDirty = true
            root.workspacesUpdated()
            root.scheduleClientsRefresh()
        } else if (msg.type === "activewindow") {
            if (msg.data) {
                root.activeWindow = msg.data
                if (msg.data.fullscreenMode !== undefined)
                    root.fullscreenMode = Number(msg.data.fullscreenMode)
            }
            root.activeWindowUpdated()
            root.scheduleClientsRefresh()
        } else if (msg.type === "layout") {
            if (msg.data) root.layout = msg.data
            root.layoutUpdated()
        } else if (msg.type === "monitors") {
            root.monitors = Array.isArray(msg.data) ? msg.data : []
            root.monitorsUpdated()
            root.scheduleClientsRefresh()
        } else if (msg.type === "fullscreen") {
            root.fullscreen = msg.active === true
            root.fullscreenMode = msg.mode !== undefined
                ? Number(msg.mode)
                : (root.fullscreen ? 2 : 0)
            root.fullscreenUpdated(root.fullscreen)
            root.scheduleClientsRefresh()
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
    // Legacy dispatchers that Hyprland 0.57+ (Lua) no longer accepts through
    // `dispatch <name> <arg>`; mapped to their `hl.dsp.*` equivalents.
    function _luaDispatchExpr(dispatcher, arg) {
        var d = String(dispatcher || "")
        var a = String(arg || "")
        if (d === "focuswindow" && a !== "")
            return "hl.dsp.focus({window = " + root._luaEscape(a) + "})"
        if (d === "workspace" && a !== "") {
            var ws = /^-?\d+$/.test(a) ? a : root._luaEscape(a)
            return "hl.dsp.focus({workspace = " + ws + "})"
        }
        return ""
    }
    function dispatch(dispatcher, arg, cb) {
        if (root.configMode === "lua") {
            var expr = root._luaDispatchExpr(dispatcher, arg)
            if (expr !== "")
                return root.evalLua("hl.dispatch(" + expr + ")", cb)
        }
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
    function _luaEscape(s) {
        return '"' + String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n") + '"'
    }
    function _luaValue(v) {
        if (typeof v === "boolean")
            return v ? "true" : "false"
        if (typeof v === "number" && isFinite(v))
            return String(v)
        var s = String(v !== undefined && v !== null ? v : "").trim()
        if (s === "true" || s === "false")
            return s
        if (/^-?\d+(\.\d+)?$/.test(s))
            return s
        return root._luaEscape(s)
    }
    function keyword(key, value, cb) {
        var k = String(key || "").trim()
        var v = value !== undefined && value !== null ? String(value) : ""
        if (!k) {
            if (typeof cb === "function") cb(false, null, "empty keyword")
            return false
        }
        // Classic Hyprland (0.45–0.56 / hyprland.conf): native `keyword <key> <value>`.
        if (root.configMode === "classic")
            return root.sendCommand("dispatch", { command: "keyword " + k + " " + v }, cb)

        // Hyprland 0.57+ Lua config: translate "section:opt" -> hl.config({section={opt=val}})
        if (k.indexOf(":") > 0) {
            var parts = k.split(":").filter(function(p) { return p.length > 0 })
            if (parts.length >= 2) {
                var expr = root._luaValue(value)
                for (var i = parts.length - 1; i >= 0; --i) {
                    var seg = parts[i].replace(/[^A-Za-z0-9_]/g, "")
                    if (!seg) { expr = ""; break }
                    expr = "{" + seg + "=" + expr + "}"
                }
                if (expr)
                    return root.evalLua("hl.config(" + expr + ")", cb)
            }
        }
        if (k === "monitor") {
            var mparts = v.split(",")
            if (mparts.length >= 2 && mparts[1].trim() === "disable")
                return root.evalLua("hl.monitor({output=" + root._luaEscape(mparts[0].trim()) + ",disabled=true})", cb)
        }
        return root.sendCommand("dispatch", { command: "keyword " + k + " " + v }, cb)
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
    }

    property Connections _showcaseReloadConn: Connections {
        target: Hyprland
        enabled: root.active
        function onRawEvent(event) {
            if (event && String(event.name || "") === "configreloaded")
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
