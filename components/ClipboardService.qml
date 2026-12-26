pragma Singleton
import QtQuick

// Native Wayland clipboard client routed through unified `DaemonService` (`bin/qsua daemon`).
// Listens to Wayland ext_data_control_v1 (with zwlr_data_control_v1 fallback) +
// $XDG_RUNTIME_DIR/qsua-clip.sock inside the shared daemon at 0.0% idle CPU.
QtObject {
    id: root

    property bool ready: false
    property string protocol: ""
    property string socketPath: ""
    property int totalCount: 0
    property var items: []
    property int revision: 0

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
        return _sendCmd({
            cmd: "set_image",
            path: p,
            mime: mime ? String(mime) : "image/png"
        })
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

    function _handleMessage(ev) {
        if (!ev || typeof ev !== "object")
            return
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
