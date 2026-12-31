pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// ============================================================================
// CompositorService — compositor-agnostic Wayland state & semantic action
// singleton backed by `qsua daemon` (`comp.*` RPC + live compositor stream).
//
// Preserves full Hyprland 0.57+ (lua) and 0.45–0.56 (classic) fidelity while
// exposing normalized `backend`, `version`, `capabilities`, and semantic
// methods (`focusWindow`, `focusWorkspace`, `cursorZoom`, `applyMonitors`, ...)
// so future Niri/Sway/Generic backends plug in without touching UI widgets.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Paths.qsuaBin
    property bool active: false
    readonly property bool daemonRunning: DaemonService.running
    property bool available: false

    // Backend metadata & capability flags
    property string backend: "hyprland"
    property string version: ""
    // Hyprland control API detected once by hypr-d: "lua" (0.57+ Lua config) or
    // "classic" (0.45–0.56 / hyprland.conf), or "none" on non-Hyprland backends.
    property string configMode: "lua"
    readonly property string hyprVersion: version
    readonly property bool usingLua: backend === "hyprland" && configMode === "lua"
    property var capabilities: ({
        workspaces: false,
        specialWorkspaces: false,
        windowGeometry: false,
        fullscreenState: false,
        screencastEvent: false,
        runtimeKeyword: false,
        monitorApply: false,
        cursorZoom: false,
        animSync: false,
        windowThumbnails: false,
        globalShortcuts: false
    })

    property bool _capsFetched: false
    property int _nextReqId: 1
    property var _callbacks: ({})

    // Reactive bridges isolating `Quickshell.Hyprland` inside CompositorService
    readonly property var nativeMonitors: backend === "hyprland" ? Hyprland.monitors : null
    readonly property var nativeWorkspaces: backend === "hyprland" ? Hyprland.workspaces : null
    readonly property var nativeToplevels: backend === "hyprland" ? Hyprland.toplevels : null
    readonly property var focusedMonitorObj: backend === "hyprland" ? Hyprland.focusedMonitor : null
    readonly property var focusedWorkspaceObj: backend === "hyprland" ? Hyprland.focusedWorkspace : root.activeWorkspace
    readonly property var activeToplevelObj: backend === "hyprland" ? Hyprland.activeToplevel : null
    readonly property string focusedMonitorName: {
        if (backend === "hyprland" && Hyprland.focusedMonitor && Hyprland.focusedMonitor.name)
            return String(Hyprland.focusedMonitor.name)
        if (Array.isArray(root.monitors)) {
            for (var i = 0; i < root.monitors.length; ++i) {
                var m = root.monitors[i]
                if (m && m.focused && m.name)
                    return String(m.name)
            }
            if (root.monitors.length > 0 && root.monitors[0] && root.monitors[0].name)
                return String(root.monitors[0].name)
        }
        return ""
    }

    function focusedScreen(fallbackScreen) {
        var name = root.focusedMonitorName
        if (name !== "" && Quickshell.screens) {
            for (var i = 0; i < Quickshell.screens.length; ++i) {
                var s = Quickshell.screens[i]
                if (s && String(s.name || "") === name)
                    return s
            }
        }
        if (fallbackScreen)
            return fallbackScreen
        return (Quickshell.screens && Quickshell.screens.length > 0) ? Quickshell.screens[0] : null
    }

    function monitorForScreen(scr) {
        if (!scr)
            return null
        if (root.backend === "hyprland" && typeof Hyprland.monitorFor === "function")
            return Hyprland.monitorFor(scr)
        var sName = String(scr.name || "")
        if (sName !== "" && Array.isArray(root.monitors)) {
            for (var i = 0; i < root.monitors.length; ++i) {
                if (root.monitors[i] && String(root.monitors[i].name || "") === sName)
                    return root.monitors[i]
            }
        }
        return null
    }

    function refreshNativeMonitors() {
        if (root.backend === "hyprland" && Hyprland.monitors && typeof Hyprland.refreshMonitors === "function")
            Hyprland.refreshMonitors()
    }
    function refreshNativeWorkspaces() {
        if (root.backend === "hyprland" && Hyprland.workspaces && typeof Hyprland.refreshWorkspaces === "function")
            Hyprland.refreshWorkspaces()
    }
    function refreshNativeToplevels() {
        if (root.backend === "hyprland" && Hyprland.toplevels && typeof Hyprland.refreshToplevels === "function")
            Hyprland.refreshToplevels()
    }
    function refreshNativeState() {
        root.refreshNativeMonitors()
        root.refreshNativeWorkspaces()
        root.refreshNativeToplevels()
    }

    // ---------------- Live compositor state ----------------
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
    signal capabilitiesUpdated()
    signal rawEvent(var event)

    function hasCapability(name) {
        return Boolean(root.capabilities && root.capabilities[String(name || "")] === true)
    }

    function refreshCapabilities(cb) {
        if (!DaemonService.ready) {
            if (typeof cb === "function")
                cb(false, root.capabilities)
            return false
        }
        return DaemonService.request("comp", "capabilities", {}, function(ok, data) {
            if (ok && data && typeof data === "object") {
                if (data.backend)
                    root.backend = String(data.backend)
                if (data.capabilities && typeof data.capabilities === "object")
                    root.capabilities = data.capabilities
                root._capsFetched = true
                root.capabilitiesUpdated()
            }
            if (typeof cb === "function") {
                try { cb(ok, root.capabilities) } catch (e) {}
            }
        })
    }

    property Timer _clientsDebounceTimer: Timer {
        interval: 45
        repeat: false
        onTriggered: root.refreshClients()
    }

    property Connections _daemonReadyConn: Connections {
        target: DaemonService
        function onDaemonReady() {
            root.refreshCapabilities()
        }
        function onReconnected() {
            root.refreshCapabilities()
        }
    }

    property Connections _hyprRawRelayConn: Connections {
        target: Hyprland
        enabled: root.backend === "hyprland"
        function onRawEvent(event) {
            root.rawEvent(event)
        }
    }

    property Connections _hyprRawEventsConn: Connections {
        target: Hyprland
        enabled: root.active && root.backend === "hyprland" && root._clientsWatchers > 0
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
        if (!root.active || root.backend !== "hyprland") {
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
        if (!root.active || root.backend !== "hyprland") {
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
            if (msg.backend) {
                root.backend = String(msg.backend)
            } else if (msg.available === true) {
                root.backend = "hyprland"
            } else if (!root._capsFetched) {
                root.backend = "generic"
            }
            if (msg.capabilities && typeof msg.capabilities === "object") {
                root.capabilities = msg.capabilities
                root._capsFetched = true
                root.capabilitiesUpdated()
            }
            if (msg.configMode === "lua" || msg.configMode === "classic" || msg.configMode === "kdl" || msg.configMode === "sway" || msg.configMode === "none")
                root.configMode = msg.configMode
            if (msg.hyprVersion !== undefined)
                root.version = String(msg.hyprVersion || "")
            root.monitors = Array.isArray(msg.monitors) ? msg.monitors : []
            root.workspaces = Array.isArray(msg.workspaces) ? msg.workspaces : []
            if (Array.isArray(msg.clients))
                root.clients = msg.clients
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
            if (!root._capsFetched && DaemonService.ready)
                root.refreshCapabilities()
            root.snapshotReceived()
            root.scheduleClientsRefresh()
        } else if (msg.type === "workspaces") {
            root.workspaces = Array.isArray(msg.workspaces) ? msg.workspaces : []
            root.activeWorkspace = msg.activeWorkspace || null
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
        } else if (msg.type === "clients") {
            root.clients = Array.isArray(msg.data) ? msg.data : []
            root.clientsUpdated()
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
                    console.warn("CompositorService: reply callback error:", err)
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

    // ---------------- Low-level Hyprland bridge ----------------
    function sendCommand(cmd, args, callback) {
        if (!root.active || !DaemonService.running) {
            if (typeof callback === "function")
                callback(false, null, "compositor daemon unavailable")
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
        if (root.backend !== "hyprland") {
            if (typeof cb === "function") cb(false, null, "unsupported on " + root.backend)
            return false
        }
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
        if (root.backend !== "hyprland") {
            if (typeof cb === "function") cb(false, null, "unsupported on " + root.backend)
            return false
        }
        return root.sendCommand("eval", { code: String(code || "") }, cb)
    }

    function evalDispatch(expr, cb) {
        if (root.backend !== "hyprland") {
            if (typeof cb === "function") cb(false, null, "unsupported on " + root.backend)
            return false
        }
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
        if (root.backend !== "hyprland") {
            if (typeof cb === "function") cb(false, null, "unsupported on " + root.backend)
            return false
        }
        var k = String(key || "").trim()
        var v = value !== undefined && value !== null ? String(value) : ""
        if (!k) {
            if (typeof cb === "function") cb(false, null, "empty keyword")
            return false
        }
        if (root.configMode === "classic")
            return root.sendCommand("dispatch", { command: "keyword " + k + " " + v }, cb)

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
        if (root.backend !== "hyprland") {
            if (typeof cb === "function") cb(false, null, "unsupported on " + root.backend)
            return false
        }
        return root.sendCommand("batch", {
            commands: Array.isArray(commands) ? commands : []
        }, cb)
    }

    function switchXkbLayout(device, cmd, cb) {
        return root.sendCommand("switchxkblayout", {
            device: String(device || "current"),
            cmd: String(cmd || "next")
        }, cb)
    }

    function setVideoShowcase(enabled, cb) {
        if (root.backend !== "hyprland") {
            if (typeof cb === "function") cb(false, null, "unsupported on " + root.backend)
            return false
        }
        var flag = enabled === true ? "true" : "false"
        return root.evalLua("if _G.qsua_set_video_showcase then _G.qsua_set_video_showcase(" + flag + ") end", cb)
    }

    // ---------------- Semantic compositor-agnostic actions ----------------
    function _sendCompAction(payload, cb) {
        if (!DaemonService.ready) {
            if (typeof cb === "function") cb(false, null, "daemon not ready")
            return false
        }
        return DaemonService.request("comp", "action", payload, cb) >= 0
    }

    function focusWindow(id, cb) {
        var winId = String(id || "")
        if (root.backend === "hyprland") {
            var addr = winId.indexOf("address:") === 0 ? winId
                : (winId.indexOf("0x") === 0 ? ("address:" + winId) : ("address:0x" + winId))
            return root.dispatch("focuswindow", addr, cb)
        }
        return root._sendCompAction({ kind: "focusWindow", id: winId }, cb)
    }

    function closeWindow(id, cb) {
        var winId = String(id || "")
        if (root.backend === "hyprland") {
            var addr = winId.indexOf("address:") === 0 ? winId
                : (winId.indexOf("0x") === 0 ? ("address:" + winId) : ("address:0x" + winId))
            return root.dispatch("closewindow", addr, cb)
        }
        return root._sendCompAction({ kind: "closeWindow", id: winId }, cb)
    }

    function focusWorkspace(id, cb) {
        var wsId = String(id !== undefined && id !== null ? id : "")
        if (root.backend === "hyprland") {
            if (wsId.indexOf("special:") === 0)
                return root.dispatch("togglespecialworkspace", wsId.slice(8), cb)
            return root.dispatch("workspace", wsId, cb)
        }
        return root._sendCompAction({ kind: "focusWorkspace", id: wsId }, cb)
    }

    function moveWindowToWorkspace(id, ws, cb) {
        var winId = String(id || "")
        var wsId = String(ws !== undefined && ws !== null ? ws : "")
        if (root.backend === "hyprland") {
            if (winId === "")
                return root.dispatch("movetoworkspace", wsId, cb)
            var addr = winId.indexOf("address:") === 0 ? winId
                : (winId.indexOf("0x") === 0 ? ("address:" + winId) : ("address:0x" + winId))
            return root.dispatch("movetoworkspace", wsId + "," + addr, cb)
        }
        return root._sendCompAction({ kind: "moveWindowToWorkspace", id: winId, ws: wsId }, cb)
    }

    function toggleFullscreen(mode, cb) {
        var fn = typeof mode === "function" ? mode : cb
        var m = typeof mode === "number" ? mode : 0
        if (root.backend === "hyprland")
            return root.dispatch("fullscreen", String(m), fn)
        return root._sendCompAction({ kind: "toggleFullscreen", mode: m }, fn)
    }

    function toggleFloating(id, cb) {
        var fn = typeof id === "function" ? id : cb
        var winId = typeof id === "string" ? id : ""
        if (root.backend === "hyprland") {
            var arg = winId === "" ? "" : (winId.indexOf("address:") === 0 ? winId
                : (winId.indexOf("0x") === 0 ? ("address:" + winId) : ("address:0x" + winId)))
            return root.dispatch("togglefloating", arg, fn)
        }
        return root._sendCompAction({ kind: "toggleFloating", id: winId === "" ? null : winId }, fn)
    }

    function nextLayout(cb) {
        if (root.backend === "hyprland")
            return root.switchXkbLayout("all", "next", cb)
        return root._sendCompAction({ kind: "nextLayout" }, cb)
    }

    function setLayout(idx, cb) {
        var index = Number(idx || 0)
        if (root.backend === "hyprland")
            return root.switchXkbLayout("all", String(index), cb)
        return root._sendCompAction({ kind: "setLayout", index: index }, cb)
    }

    function applyMonitors(rules, cb) {
        var arr = Array.isArray(rules) ? rules : []
        if (root.backend === "hyprland")
            return root.sendCommand("hypr.monitors.apply", { rules: arr }, cb)
        return root._sendCompAction({ kind: "applyMonitors", rules: arr }, cb)
    }

    function setCursor(theme, size, cb) {
        var t = String(theme || "")
        var s = Number(size || 24)
        if (root.backend === "hyprland")
            return root.sendCommand("setcursor", { theme: t, size: s }, cb)
        return root._sendCompAction({ kind: "setCursor", theme: t, size: s }, cb)
    }

    function cursorZoom(factor, cb) {
        var f = Number(factor)
        if (!isFinite(f) || f < 1.0)
            f = 1.0
        if (root.backend === "hyprland")
            return root.keyword("cursor:zoom_factor", f.toFixed(3), cb)
        return root._sendCompAction({ kind: "cursorZoom", factor: f }, cb)
    }

    function moveWindowToWorkspaceSilent(id, ws, cb) {
        var winId = String(id || "")
        var wsId = String(ws !== undefined && ws !== null ? ws : "")
        if (root.backend === "hyprland") {
            var addr = winId.indexOf("address:") === 0 ? winId
                : (winId.indexOf("0x") === 0 ? ("address:" + winId) : ("address:0x" + winId))
            if (root.configMode === "lua") {
                return root.evalLua(
                    "hl.dispatch(hl.dsp.move_window_to_workspace({workspace = "
                    + root._luaEscape(wsId) + ", window = " + root._luaEscape(addr)
                    + ", silent = true}))",
                    cb
                )
            }
            return root.dispatch("movetoworkspacesilent", wsId + "," + addr, cb)
        }
        return root.moveWindowToWorkspace(winId, wsId, cb)
    }

    function execOnWorkspace(wsKey, cmd, silent, cb) {
        var c = String(cmd || "").trim()
        if (c === "") {
            if (typeof cb === "function") cb(false, null, "empty command")
            return false
        }
        var ws = String(wsKey !== undefined && wsKey !== null ? wsKey : "").trim()
        if (root.backend === "hyprland" && ws !== "") {
            var sfx = silent ? " silent" : ""
            return root.dispatch("exec", "[workspace " + ws + sfx + "] " + c, cb)
        }
        return root.exec(c, cb)
    }

    function exec(cmd, cb) {
        var c = String(cmd || "")
        if (root.backend === "hyprland")
            return root.dispatch("exec", c, cb)
        return root._sendCompAction({ kind: "exec", cmd: c }, cb)
    }

    property Connections _showcaseConfigConn: Connections {
        target: Config
        function onVideoShowcaseModeChanged() {
            if (root.active && root.backend === "hyprland")
                root.setVideoShowcase(Config.videoShowcaseMode)
        }
    }

    property Connections _showcaseSelfConn: Connections {
        target: root
        function onSnapshotReceived() {
            if (root.backend === "hyprland")
                root.setVideoShowcase(Config.videoShowcaseMode)
        }
    }

    property Connections _showcaseReloadConn: Connections {
        target: Hyprland
        enabled: root.active && root.backend === "hyprland"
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
        if (DaemonService.ready)
            root.refreshCapabilities()
    }
}
