pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// DaemonService — unified single-process NDJSON transport for `bin/qsua daemon`.
//
// Multiplexes all 5 background services (`hypr`, `ctrl`, `media`, `sysmon`,
// `clip`) over a single Process stdin/stdout pipe so QuickShellUA runs as
// strictly 2 OS processes: `quickshell` + `bin/qsua daemon` (0.0% idle CPU).
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
    property bool running: false
    property bool ready: false
    property bool unavailable: false
    property int daemonPid: 0
    property int _restartAttempts: 0
    property var servicesStatus: ({})
    property var _handlers: ({})
    property var _earlyEvents: ({})

    signal daemonReady()
    signal daemonExited(int code)
    signal serviceRestarted(string target, int restarts, string reason)
    signal statusUpdated()

    function registerService(name, onEvent, onDisconnected) {
        var key = String(name || "")
        if (key === "")
            return
        root._handlers[key] = {
            onEvent: typeof onEvent === "function" ? onEvent : null,
            onDisconnected: typeof onDisconnected === "function" ? onDisconnected : null
        }
        // Replay any buffered initial event that arrived before this singleton completed init.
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

    function send(svc, payload) {
        if (root.unavailable || !daemonProc.running)
            return false
        try {
            var line = JSON.stringify({
                svc: String(svc || ""),
                payload: payload
            })
            daemonProc.write(line + "\n")
            return true
        } catch (e) {
            return false
        }
    }

    function requestStatus() {
        return root.send("daemon", { cmd: "status" })
    }

    function statusSnapshot() {
        return {
            running: root.running,
            ready: root.ready,
            unavailable: root.unavailable,
            pid: root.daemonPid,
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
        var svc = String(msg.svc || "")
        if (svc === "")
            return

        if (svc === "daemon") {
            if (msg.type === "ready") {
                root.ready = true
                root.daemonPid = Number(msg.pid || 0)
                root._restartAttempts = 0
                root.requestStatus()
                root.daemonReady()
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
            // Buffer up to 8 early events per service before singleton registration completes.
            if (!root._earlyEvents[svc])
                root._earlyEvents[svc] = []
            if (root._earlyEvents[svc].length < 8)
                root._earlyEvents[svc].push(msg)
        }
    }

    property Process daemonProc: Process {
        stdinEnabled: true
        command: [root.binaryPath, "daemon"]
        running: true
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root._handleLine(line) }
        }
        onStarted: {
            root.running = true
        }
        onExited: function(code, status) {
            root.running = false
            root.ready = false
            root.daemonPid = 0
            for (var k in root._handlers) {
                var h = root._handlers[k]
                if (h && h.onDisconnected) {
                    try { h.onDisconnected(code) } catch (e) {}
                }
            }
            root.daemonExited(code)
            if (code === 127 || code === 126) {
                root.unavailable = true
                return
            }
            if (root._restartAttempts < 6) {
                root._restartAttempts++
                restartTimer.interval = Math.min(15000, 1000 * Math.pow(2, root._restartAttempts - 1))
                restartTimer.restart()
            }
        }
    }

    property Timer restartTimer: Timer {
        interval: 1000
        repeat: false
        onTriggered: {
            if (!root.unavailable && !daemonProc.running)
                daemonProc.running = true
        }
    }
}
