pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// HttpClient — unified HTTP transport over `DaemonService` Unix socket RPC
// (`http.request` -> native Rust `ureq` inside `qsua daemon`, 0 Process).
// ============================================================================
QtObject {
    id: root

    function _appendQuery(url, queryObj) {
        if (!queryObj || typeof queryObj !== "object")
            return url
        var pairs = []
        for (var k in queryObj) {
            if (queryObj[k] !== undefined && queryObj[k] !== null)
                pairs.push(encodeURIComponent(k) + "=" + encodeURIComponent(String(queryObj[k])))
        }
        if (pairs.length === 0)
            return url
        return url + (url.indexOf("?") >= 0 ? "&" : "?") + pairs.join("&")
    }

    function request(opts, callback) {
        var o = opts && typeof opts === "object" ? opts : ({})
        var aborted = false
        var finalUrl = root._appendQuery(String(o.url || ""), o.query)
        var timeoutSec = o.timeout !== undefined ? Math.max(1, Math.round(Number(o.timeout))) : 15
        var args = {
            method: String(o.method || "GET").toUpperCase(),
            url: finalUrl,
            headers: o.headers && typeof o.headers === "object" ? o.headers : ({}),
            timeoutSec: timeoutSec
        }
        if (o.body !== undefined && o.body !== null)
            args.body = String(o.body)
        if (o.outFile !== undefined && o.outFile !== null && String(o.outFile).length > 0)
            args.outFile = String(o.outFile)

        DaemonService.request("http", "request", args, function(ok, data, err) {
            if (aborted || typeof callback !== "function")
                return
            var parsed = {
                ok: ok && data && Number(data.status || 0) >= 200 && Number(data.status || 0) < 300,
                status: data ? Number(data.status || 0) : 0,
                timeout: String(err || "").toLowerCase().indexOf("timeout") >= 0,
                body: data && data.body !== undefined ? String(data.body) : "",
                outFile: data && data.outFile ? String(data.outFile) : "",
                error: ok ? "" : String(err || "http error")
            }
            try {
                callback(parsed)
            } catch (e) {
                console.warn("HttpClient: callback error:", e)
            }
        }, (timeoutSec + 5) * 1000)

        return {
            abort: function() {
                aborted = true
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
