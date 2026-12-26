pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// DaemonService — unified Unix-socket NDJSON client for `bin/qsua daemon`.
//
// Connects via `Quickshell.Io.Socket` to `$XDG_RUNTIME_DIR/qsua/daemon.sock`
// (spawning detached `qsua daemon --socket <path> --idle-exit 20` if needed)
// so the daemon survives QML reloads without duplicating OS processes.
//
// Provides:
//   - `apiVersion` & `capabilities` from `hello`
//   - `request(svc, cmd, args, cb, timeoutMs)` correlated by `id`
//   - `requestStream(svc, cmd, args, onChunk, onDone)` + `cancelStream(id)` (SSE)
//   - `subscribe(target, intervalMs)` / `unsubscribe(token)` (lease refcount)
//   - `wakeReady` Wake Gate (2.5s cooldown after PrepareForSleep(false))
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
    readonly property string socketPath: {
        var rt = Quickshell.env("XDG_RUNTIME_DIR")
        if (!rt || String(rt).trim() === "")
            rt = "/run/user/1000"
        return String(rt).replace(/\/+$/, "") + "/qsua/daemon.sock"
    }

    property bool running: false
    property bool ready: false
    property bool unavailable: false
    property int apiVersion: 0
    property var capabilities: []
    property int daemonPid: 0
    property int _restartAttempts: 0
    property bool _spawnedOnce: false
    property var servicesStatus: ({})
    property var _handlers: ({})
    property var _earlyEvents: ({})

    // Correlated RPC requests & SSE streams
    property int _nextRpcId: 1
    property var _pendingRpc: ({})
    property var _activeStreams: ({})
    property var _leases: ({})
    property int _nextLeaseToken: 1
    property var _pendingQueue: []

    // Wake Gate: delays heavy shader/loader bursts for 2.5s after resume from sleep
    property bool wakeReady: true

    signal daemonReady()
    signal reconnected()
    signal daemonExited(int code)
    signal serviceRestarted(string target, int restarts, string reason)
    signal statusUpdated()

    function triggerWakeGate() {
        root.wakeReady = false
        wakeGateTimer.restart()
    }

    function registerService(name, onEvent, onDisconnected) {
        var key = String(name || "")
        if (key === "")
            return
        root._handlers[key] = {
            onEvent: typeof onEvent === "function" ? onEvent : null,
            onDisconnected: typeof onDisconnected === "function" ? onDisconnected : null
        }
        var queued = root._earlyEvents[key]
        if (Array.isArray(queued) && queued.length > 0) {
            delete root._earlyEvents[key]
            if (typeof onEvent === "function") {
                for (var i = 0; i < queued.length; ++i) {
                    try { onEvent(queued[i]) } catch (e) {}
                }
            }
        }
    }

    function _writeRaw(obj) {
        if (root.unavailable)
            return false
        var line = ""
        try {
            line = JSON.stringify(obj)
        } catch (e) {
            return false
        }
        if (!daemonSock.connected) {
            if (root._pendingQueue.length < 64)
                root._pendingQueue.push(line)
            return true
        }
        try {
            daemonSock.write(line + "\n")
            daemonSock.flush()
            return true
        } catch (e) {
            return false
        }
    }

    function _flushPendingQueue() {
        if (!daemonSock.connected || root._pendingQueue.length === 0)
            return
        var q = root._pendingQueue
        root._pendingQueue = []
        for (var i = 0; i < q.length; ++i) {
            try {
                daemonSock.write(q[i] + "\n")
            } catch (e) {
                break
            }
        }
        try { daemonSock.flush() } catch (e) {}
    }

    function send(svc, payload) {
        return root._writeRaw({
            svc: String(svc || ""),
            payload: payload
        })
    }

    function request(svc, cmd, args, cb, timeoutMs) {
        var reqId = root._nextRpcId++
        var key = String(reqId)
        if (!daemonSock.connected) {
            if (typeof cb === "function")
                cb(false, null, "daemon socket not connected")
            return -1
        }
        if (typeof cb === "function") {
            root._pendingRpc[key] = {
                cb: cb,
                deadline: Date.now() + (timeoutMs > 0 ? timeoutMs : 15000)
            }
            if (!rpcTimeoutTimer.running)
                rpcTimeoutTimer.start()
        }
        var ok = root._writeRaw({
            svc: String(svc || ""),
            cmd: String(cmd || ""),
            id: reqId,
            args: args && typeof args === "object" ? args : ({})
        })
        if (!ok && typeof cb === "function") {
            delete root._pendingRpc[key]
            cb(false, null, "socket write failed")
            return -1
        }
        return reqId
    }

    function requestStream(svc, cmd, args, onChunk, onDone) {
        var reqId = root._nextRpcId++
        var key = String(reqId)
        if (!daemonSock.connected) {
            if (typeof onDone === "function")
                onDone(false, 0, "daemon socket not connected")
            return -1
        }
        root._activeStreams[key] = {
            onChunk: typeof onChunk === "function" ? onChunk : null,
            onDone: typeof onDone === "function" ? onDone : null
        }
        var ok = root._writeRaw({
            svc: String(svc || ""),
            cmd: String(cmd || ""),
            id: reqId,
            args: args && typeof args === "object" ? args : ({})
        })
        if (!ok) {
            delete root._activeStreams[key]
            if (typeof onDone === "function")
                onDone(false, 0, "socket write failed")
            return -1
        }
        return reqId
    }

    function cancelStream(reqId) {
        var key = String(reqId)
        delete root._activeStreams[key]
        return root._writeRaw({
            svc: "http",
            cmd: "cancel",
            args: { targetId: reqId }
        })
    }

    function subscribe(target, intervalMs) {
        var token = root._nextLeaseToken++
        var tgt = String(target || "")
        if (tgt === "")
            return -1
        root._leases[String(token)] = {
            target: tgt,
            intervalMs: Number(intervalMs || 1000)
        }
        if (daemonSock.connected) {
            root._writeRaw({
                svc: "daemon",
                cmd: "subscribe",
                target: tgt,
                intervalMs: Number(intervalMs || 1000)
            })
        }
        return token
    }

    function unsubscribe(token) {
        var key = String(token)
        var entry = root._leases[key]
        if (!entry)
            return false
        delete root._leases[key]
        // Only send daemon unsubscribe if no other local token holds the same target
        var stillHeld = false
        for (var k in root._leases) {
            if (root._leases[k] && root._leases[k].target === entry.target) {
                stillHeld = true
                break
            }
        }
        if (!stillHeld && daemonSock.connected) {
            root._writeRaw({
                svc: "daemon",
                cmd: "unsubscribe",
                target: entry.target
            })
        }
        return true
    }

    function _reapplyLeases() {
        var seen = ({})
        for (var k in root._leases) {
            var e = root._leases[k]
            if (!e) continue
            var prev = seen[e.target]
            if (prev === undefined || e.intervalMs < prev)
                seen[e.target] = e.intervalMs
        }
        for (var tgt in seen) {
            root._writeRaw({
                svc: "daemon",
                cmd: "subscribe",
                target: tgt,
                intervalMs: seen[tgt]
            })
        }
    }

    function requestStatus() {
        return root._writeRaw({ svc: "daemon", cmd: "status" })
    }

    function statusSnapshot() {
        return {
            running: root.running,
            ready: root.ready,
            unavailable: root.unavailable,
            apiVersion: root.apiVersion,
            capabilities: root.capabilities,
            socketPath: root.socketPath,
            pid: root.daemonPid,
            wakeReady: root.wakeReady,
            restartAttempts: root._restartAttempts,
            services: root.servicesStatus || ({}),
            clients: {
                hypr: HyprService.active,
                ctrl: CtrlService.active,
                media: MediaAudioService.active,
                clip: ClipboardService.ready,
                clipProtocol: ClipboardService.protocol
            }
        }
    }

    function _failAllPending(reason) {
        var p = root._pendingRpc
        root._pendingRpc = ({})
        for (var k in p) {
            if (p[k] && typeof p[k].cb === "function") {
                try { p[k].cb(false, null, reason) } catch (e) {}
            }
        }
        var st = root._activeStreams
        root._activeStreams = ({})
        for (var sk in st) {
            if (st[sk] && typeof st[sk].onDone === "function") {
                try { st[sk].onDone(false, 0, reason) } catch (e) {}
            }
        }
    }

    function _ensureDaemonAndReconnect() {
        if (root.unavailable)
            return
        if (!root._spawnedOnce || root._restartAttempts % 2 === 1) {
            root._spawnedOnce = true
            try {
                Quickshell.execDetached([
                    "env",
                    "MALLOC_ARENA_MAX=2",
                    root.binaryPath,
                    "daemon",
                    "--socket", root.socketPath,
                    "--idle-exit", "20"
                ])
            } catch (e) {
                console.warn("DaemonService: failed to spawn qsua daemon:", e)
            }
        }
        if (root._restartAttempts < 12) {
            root._restartAttempts++
            reconnectTimer.interval = Math.min(5000, 180 * Math.pow(1.6, Math.min(root._restartAttempts - 1, 6)))
            reconnectTimer.restart()
        }
    }

    function _handleLine(raw) {
        var text = String(raw || "").trim()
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

        // Handle correlated RPC replies & SSE chunks first
        if (msg.id !== undefined && msg.id !== null) {
            var idKey = String(msg.id)
            if (msg.type === "chunk" && root._activeStreams[idKey]) {
                var sh = root._activeStreams[idKey]
                if (sh.onChunk) {
                    try { sh.onChunk(String(msg.line || ""), Number(msg.status || 200)) } catch (e) {}
                }
                return
            }
            if (msg.type === "done" && root._activeStreams[idKey]) {
                var sd = root._activeStreams[idKey]
                delete root._activeStreams[idKey]
                if (sd.onDone) {
                    try { sd.onDone(msg.ok === true, Number(msg.status || 0), String(msg.error || "")) } catch (e) {}
                }
                return
            }
            if (msg.type === "reply" && root._pendingRpc[idKey]) {
                var pr = root._pendingRpc[idKey]
                delete root._pendingRpc[idKey]
                try {
                    pr.cb(msg.ok === true, msg.data !== undefined ? msg.data : null, String(msg.error || ""))
                } catch (e) {
                    console.warn("DaemonService: rpc callback error:", e)
                }
                return
            }
        }

        var svc = String(msg.svc || "")
        if (svc === "")
            return

        if (svc === "daemon") {
            if (msg.type === "hello" || msg.type === "ready") {
                root.running = true
                root.ready = true
                root.apiVersion = Number(msg.apiVersion || 2)
                root.capabilities = Array.isArray(msg.capabilities) ? msg.capabilities : []
                root.daemonPid = Number(msg.pid || 0)
                root._restartAttempts = 0
                root._flushPendingQueue()
                root._reapplyLeases()
                root.requestStatus()
                root.daemonReady()
                root.reconnected()
            } else if (msg.type === "status") {
                root.daemonPid = Number(msg.pid || root.daemonPid)
                if (msg.services && typeof msg.services === "object")
                    root.servicesStatus = msg.services
                root.statusUpdated()
            } else if (msg.type === "service_restarted") {
                var tgt = String(msg.target || "")
                var restarts = Number(msg.restarts || 0)
                var reason = String(msg.reason || "")
                root.requestStatus()
                root.serviceRestarted(tgt, restarts, reason)
            }
            return
        }

        var handler = root._handlers[svc]
        if (handler && handler.onEvent) {
            try {
                handler.onEvent(msg)
            } catch (err) {
                console.warn("DaemonService: handler error for", svc, err)
            }
        } else {
            if (!root._earlyEvents[svc])
                root._earlyEvents[svc] = []
            if (root._earlyEvents[svc].length < 8)
                root._earlyEvents[svc].push(msg)
        }
    }

    property Socket daemonSock: Socket {
        path: root.socketPath
        connected: true

        parser: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root._handleLine(line) }
        }

        onConnectedChanged: {
            if (connected) {
                root.running = true
                reconnectTimer.stop()
                root._flushPendingQueue()
            } else {
                var wasReady = root.ready
                root.running = false
                root.ready = false
                root._failAllPending("daemon socket disconnected")
                if (wasReady) {
                    for (var k in root._handlers) {
                        var h = root._handlers[k]
                        if (h && h.onDisconnected) {
                            try { h.onDisconnected(0) } catch (e) {}
                        }
                    }
                    root.daemonExited(0)
                }
                root._ensureDaemonAndReconnect()
            }
        }

        onError: function(err) {
            if (!connected)
                root._ensureDaemonAndReconnect()
        }
    }

    property Timer reconnectTimer: Timer {
        interval: 220
        repeat: false
        onTriggered: {
            if (!root.unavailable && !daemonSock.connected) {
                daemonSock.connected = false
                daemonSock.connected = true
            }
        }
    }

    property Timer rpcTimeoutTimer: Timer {
        interval: 1000
        repeat: true
        running: false
        onTriggered: {
            var now = Date.now()
            var anyLeft = false
            for (var k in root._pendingRpc) {
                var entry = root._pendingRpc[k]
                if (!entry) continue
                if (now >= entry.deadline) {
                    delete root._pendingRpc[k]
                    try { entry.cb(false, null, "rpc timeout") } catch (e) {}
                } else {
                    anyLeft = true
                }
            }
            if (!anyLeft)
                stop()
        }
    }

    property Timer wakeGateTimer: Timer {
        interval: 2500
        repeat: false
        onTriggered: root.wakeReady = true
    }

    property Connections sleepConn: Connections {
        target: CtrlService
        function onPrepareForSleep(sleeping) {
            if (!sleeping)
                root.triggerWakeGate()
        }
    }
}
