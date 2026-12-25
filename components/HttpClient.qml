pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// HttpClient — native Rust HTTP transport (`bin/qsua http request`) for QML.
// Replaces XMLHttpRequest and curl spawns across QuickShellUA, eliminating
// Qt6Network HTTP/2 ABI crashes while keeping headers/secrets out of argv/ps.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"

    property Component _reqComponent: Component {
        Process {
            id: reqProc
            property var callback: null
            property string payload: ""
            property string outBuf: ""
            property bool aborted: false
            stdinEnabled: true
            command: [root.binaryPath, "http", "request"]

            onStarted: {
                if (reqProc.aborted) {
                    reqProc.running = false
                    return
                }
                reqProc.write(reqProc.payload + "\n")
                reqProc.stdinEnabled = false
            }

            stdout: SplitParser {
                splitMarker: "\n"
                onRead: function(line) {
                    reqProc.outBuf += String(line || "")
                }
            }

            onExited: function(code, status) {
                var cb = reqProc.callback
                var raw = reqProc.outBuf.trim()
                var wasAborted = reqProc.aborted
                reqProc.callback = null
                reqProc.outBuf = ""
                if (!wasAborted && typeof cb === "function") {
                    var parsed = null
                    try {
                        if (raw.length > 0)
                            parsed = JSON.parse(raw)
                    } catch (e) {}
                    if (!parsed || typeof parsed !== "object") {
                        parsed = {
                            ok: false,
                            status: 0,
                            timeout: code === 28,
                            body: "",
                            error: "http transport error (" + code + ")"
                        }
                    }
                    try {
                        cb(parsed)
                    } catch (err) {
                        console.warn("HttpClient: callback error:", err)
                    }
                }
                reqProc.destroy()
            }
        }
    }

    function request(opts, callback) {
        var o = opts && typeof opts === "object" ? opts : ({})
        var spec = {
            method: String(o.method || "GET").toUpperCase(),
            url: String(o.url || ""),
            headers: o.headers && typeof o.headers === "object" ? o.headers : ({}),
            query: o.query && typeof o.query === "object" ? o.query : ({}),
            timeout: o.timeout !== undefined ? Math.max(1, Math.round(Number(o.timeout))) : 15,
            connectTimeout: o.connectTimeout !== undefined ? Math.max(1, Math.round(Number(o.connectTimeout))) : 10
        }
        if (o.body !== undefined && o.body !== null)
            spec.body = String(o.body)

        var proc = root._reqComponent.createObject(root, {
            callback: callback,
            payload: JSON.stringify(spec)
        })
        if (!proc) {
            if (typeof callback === "function")
                callback({ ok: false, status: 0, timeout: false, body: "", error: "failed to create process" })
            return { abort: function() {} }
        }
        proc.running = true
        return {
            abort: function() {
                if (proc) {
                    proc.aborted = true
                    proc.callback = null
                    if (proc.running)
                        proc.running = false
                }
            }
        }
    }

    function get(url, opts, callback) {
        if (typeof opts === "function") {
            callback = opts
            opts = ({})
        }
        var o = Object.assign({}, opts || ({}), { method: "GET", url: url })
        return root.request(o, callback)
    }
}
