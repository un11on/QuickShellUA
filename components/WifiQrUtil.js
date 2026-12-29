.pragma library

// ============================================================================
// WifiQrUtil.js — pure helpers for Wi-Fi QR sharing.
// Passwords are only transformed here; never log or print their values.
// ============================================================================

function escapeWifi(value) {
    var s = String(value === undefined || value === null ? "" : value)
    return s.replace(/([\\;,":])/g, "\\$1")
}

function buildWifiPayload(ssid, password, openNetwork) {
    var s = escapeWifi(ssid)
    var t = openNetwork ? "nopass" : "WPA"
    if (openNetwork)
        return "WIFI:T:" + t + ";S:" + s + ";;"
    return "WIFI:T:" + t + ";S:" + s + ";P:" + escapeWifi(password) + ";;"
}

function splitNmcliLine(line) {
    var out = []
    var cur = ""
    for (var i = 0; i < line.length; ++i) {
        var ch = line.charAt(i)
        if (ch === "\\" && i + 1 < line.length) {
            cur += line.charAt(++i)
            continue
        }
        if (ch === ":") {
            out.push(cur)
            cur = ""
            continue
        }
        cur += ch
    }
    out.push(cur)
    return out
}

function parseActiveWifiConnection(text) {
    var lines = String(text === undefined || text === null ? "" : text).split("\n")
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i].replace(/\r$/, "")
        if (line.trim() === "")
            continue
        var fields = splitNmcliLine(line)
        if (fields.length >= 2 && fields[1].trim() === "802-11-wireless")
            return fields[0].trim()
    }
    return ""
}
