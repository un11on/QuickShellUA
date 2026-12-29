pragma Singleton
import QtQuick
import Quickshell

// Native Wayland clipboard client routed through unified `DaemonService` (`bin/qsua daemon`).
// Listens to Wayland ext_data_control_v1 (with zwlr_data_control_v1 fallback) +
// the embedded clip service inside the shared daemon (0.0% idle CPU), with
// a detached `bin/qsua clip set-image` fallback when the daemon is unavailable.
QtObject {
    id: root

    property bool ready: false
    property string protocol: ""
    property string socketPath: ""
    property int totalCount: 0
    property var items: []
    property int revision: 0
    property int _reqSeq: 1
    property var _replyCallbacks: ({})

    signal historyChanged()

    function _sendCmd(obj) {
        return DaemonService.send("clip", obj)
    }

    function refresh() {
        return _sendCmd({ cmd: "snapshot" })
    }

    function copyItem(id) {
        var s = String(id || "").trim()
        if (s.length === 0) return false
        return _sendCmd({ cmd: "copy", id: s })
    }

    function setText(text, mime) {
        var t = String(text === undefined || text === null ? "" : text)
        if (t.trim().length === 0) return false
        return _sendCmd({
            cmd: "set",
            mime: mime ? String(mime) : "text/plain;charset=utf-8",
            text: t
        })
    }

    function setImage(path, mime) {
        var p = String(path || "").trim()
        if (p.length === 0) return false
        var m = mime ? String(mime) : "image/png"
        if (DaemonService.ready && root.ready) {
            return _sendCmd({
                cmd: "set_image",
                path: p,
                mime: m
            })
        }
        // Daemon/clip service not ready: the CLI helper runs the full
        // daemon -> legacy socket -> direct Wayland -> wl-copy fallback chain.
        try {
            Quickshell.execDetached([
                Quickshell.shellDir + "/bin/qsua",
                "clip", "set-image", "--mime", m, p
            ])
            return true
        } catch (e) {
            console.warn("ClipboardService: fallback setImage failed:", e)
            return false
        }
    }

    function deleteItem(id) {
        var s = String(id || "").trim()
        if (s.length === 0) return false
        return _sendCmd({ cmd: "delete", id: s })
    }

    function togglePin(id) {
        var s = String(id || "").trim()
        if (s.length === 0) return false
        return _sendCmd({ cmd: "pin", id: s })
    }

    function clearHistory(includePinned) {
        return _sendCmd({ cmd: "clear", all: includePinned === true })
    }

    function prepareDrag(id, callback) {
        var s = String(id || "").trim()
        if (s.length === 0) {
            if (typeof callback === "function") callback(false, "")
            return false
        }
        var reqId = "drag-" + (root._reqSeq++)
        if (typeof callback === "function")
            root._replyCallbacks[reqId] = callback
        var sent = _sendCmd({ cmd: "prepare_drag", id: s, reqId: reqId })
        if (!sent && typeof callback === "function") {
            delete root._replyCallbacks[reqId]
            callback(false, "")
        }
        return sent
    }

    function _handleMessage(ev) {
        if (!ev || typeof ev !== "object")
            return
        if (ev.type === "reply" && ev.id) {
            var key = String(ev.id)
            var cb = root._replyCallbacks[key]
            if (cb) {
                delete root._replyCallbacks[key]
                try { cb(ev.ok === true, String(ev.path || "")) } catch (e) {}
            }
            return
        }
        if (ev.type === "ready" || ev.type === "changed") {
            if (ev.protocol) root.protocol = String(ev.protocol)
            if (ev.socket) root.socketPath = String(ev.socket)
            if (Array.isArray(ev.items)) root.items = ev.items
            if (ev.total !== undefined) root.totalCount = Number(ev.total) || root.items.length
            root.ready = true
            root.revision++
            root.historyChanged()
        }
    }

    property Connections _daemonConn: Connections {
        target: DaemonService
        function onReconnected() {
            root.refresh()
        }
        function onServiceRestarted(target, restarts, reason) {
            if (target === "clip")
                root.ready = false
        }
    }

    Component.onCompleted: {
        DaemonService.registerService(
            "clip",
            function(msg) { root._handleMessage(msg) },
            function(_code) { root.ready = false }
        )
        if (DaemonService.ready)
            root.refresh()
    }
}
