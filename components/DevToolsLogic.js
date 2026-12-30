.pragma library

// ============================================================================
// DevToolsLogic.js — 100% offline pure-JS Dev/Sec toolbox engine.
// Zero external processes, zero network calls, zero timers.
// ============================================================================

var _B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function utf8Encode(str) {
    var s = String(str || "")
    var out = []
    for (var i = 0; i < s.length; ++i) {
        var cp = s.charCodeAt(i)
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < s.length) {
            var lo = s.charCodeAt(i + 1)
            if (lo >= 0xDC00 && lo <= 0xDFFF) {
                cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
                i++
            }
        }
        if (cp < 0x80) {
            out.push(cp)
        } else if (cp < 0x800) {
            out.push(0xC0 | (cp >> 6), 0x80 | (cp & 0x3F))
        } else if (cp < 0x10000) {
            out.push(0xE0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F))
        } else {
            out.push(
                0xF0 | (cp >> 18),
                0x80 | ((cp >> 12) & 0x3F),
                0x80 | ((cp >> 6) & 0x3F),
                0x80 | (cp & 0x3F)
            )
        }
    }
    return out
}

function utf8Decode(bytes) {
    var out = ""
    var i = 0
    while (i < bytes.length) {
        var b0 = bytes[i++] & 0xFF
        if (b0 < 0x80) {
            out += String.fromCharCode(b0)
        } else if ((b0 & 0xE0) === 0xC0 && i < bytes.length) {
            var b1 = bytes[i++] & 0x3F
            out += String.fromCharCode(((b0 & 0x1F) << 6) | b1)
        } else if ((b0 & 0xF0) === 0xE0 && i + 1 < bytes.length) {
            var c1 = bytes[i++] & 0x3F
            var c2 = bytes[i++] & 0x3F
            out += String.fromCharCode(((b0 & 0x0F) << 12) | (c1 << 6) | c2)
        } else if ((b0 & 0xF8) === 0xF0 && i + 2 < bytes.length) {
            var d1 = bytes[i++] & 0x3F
            var d2 = bytes[i++] & 0x3F
            var d3 = bytes[i++] & 0x3F
            var cp = ((b0 & 0x07) << 18) | (d1 << 12) | (d2 << 6) | d3
            if (cp > 0xFFFF) {
                cp -= 0x10000
                out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF))
            } else {
                out += String.fromCharCode(cp)
            }
        } else {
            out += "\uFFFD"
        }
    }
    return out
}

// ---------------- Base64 / URL / Hex / JWT ----------------

function base64Encode(str) {
    var bytes = utf8Encode(str)
    var res = ""
    for (var i = 0; i < bytes.length; i += 3) {
        var b0 = bytes[i]
        var has1 = (i + 1) < bytes.length
        var has2 = (i + 2) < bytes.length
        var b1 = has1 ? bytes[i + 1] : 0
        var b2 = has2 ? bytes[i + 2] : 0
        var tri = (b0 << 16) | (b1 << 8) | b2
        res += _B64_CHARS[(tri >> 18) & 63]
        res += _B64_CHARS[(tri >> 12) & 63]
        res += has1 ? _B64_CHARS[(tri >> 6) & 63] : "="
        res += has2 ? _B64_CHARS[tri & 63] : "="
    }
    return res
}

function base64Decode(input) {
    var clean = String(input || "").trim().replace(/\s+/g, "").replace(/-/g, "+").replace(/_/g, "/")
    if (clean.length === 0)
        return { ok: true, text: "" }
    while (clean.length % 4 !== 0)
        clean += "="
    var bytes = []
    for (var i = 0; i < clean.length; i += 4) {
        var c0 = _B64_CHARS.indexOf(clean[i])
        var c1 = _B64_CHARS.indexOf(clean[i + 1])
        var c2 = clean[i + 2] === "=" ? -2 : _B64_CHARS.indexOf(clean[i + 2])
        var c3 = clean[i + 3] === "=" ? -2 : _B64_CHARS.indexOf(clean[i + 3])
        if (c0 < 0 || c1 < 0 || c2 === -1 || c3 === -1)
            return { ok: false, text: "", error: "invalid_base64" }
        var tri = (c0 << 18) | (c1 << 12) | ((c2 >= 0 ? c2 : 0) << 6) | (c3 >= 0 ? c3 : 0)
        bytes.push((tri >> 16) & 0xFF)
        if (c2 >= 0) bytes.push((tri >> 8) & 0xFF)
        if (c3 >= 0) bytes.push(tri & 0xFF)
    }
    return { ok: true, text: utf8Decode(bytes) }
}

function urlEncode(str) {
    try {
        return { ok: true, text: encodeURIComponent(String(str || "")) }
    } catch (e) {
        return { ok: false, text: "", error: String(e) }
    }
}

function urlDecode(str) {
    try {
        return { ok: true, text: decodeURIComponent(String(str || "").replace(/\+/g, " ")) }
    } catch (e) {
        return { ok: false, text: "", error: "invalid_url" }
    }
}

function hexEncode(str) {
    var bytes = utf8Encode(str)
    var parts = []
    for (var i = 0; i < bytes.length; ++i) {
        var h = bytes[i].toString(16)
        parts.push(h.length === 1 ? ("0" + h) : h)
    }
    return parts.join(" ")
}

function hexDecode(str) {
    var clean = String(str || "").trim().replace(/0x/gi, "").replace(/[^0-9a-fA-F]/g, "")
    if (clean.length === 0)
        return { ok: true, text: "" }
    if (clean.length % 2 !== 0)
        return { ok: false, text: "", error: "invalid_hex" }
    var bytes = []
    for (var i = 0; i < clean.length; i += 2) {
        bytes.push(parseInt(clean.slice(i, i + 2), 16))
    }
    return { ok: true, text: utf8Decode(bytes) }
}

function decodeJwt(raw) {
    var token = String(raw || "").trim()
    if (token.toLowerCase().indexOf("bearer ") === 0)
        token = token.slice(7).trim()
    var parts = token.split(".")
    if (parts.length < 2 || parts.length > 3)
        return { ok: false, error: "invalid_jwt" }

    var hDec = base64Decode(parts[0])
    var pDec = base64Decode(parts[1])
    if (!hDec.ok || !pDec.ok)
        return { ok: false, error: "invalid_jwt" }

    try {
        var headerObj = JSON.parse(hDec.text)
        var payloadObj = JSON.parse(pDec.text)
        var nowSec = Math.floor(Date.now() / 1000)
        var expStatus = "none"
        var expText = ""
        if (payloadObj && payloadObj.exp !== undefined && !isNaN(Number(payloadObj.exp))) {
            var expSec = Math.floor(Number(payloadObj.exp))
            var d = new Date(expSec * 1000)
            expText = d.toISOString().replace("T", " ").slice(0, 19) + " UTC"
            expStatus = expSec > nowSec ? "valid" : "expired"
        }
        return {
            ok: true,
            headerJson: JSON.stringify(headerObj, null, 2),
            payloadJson: JSON.stringify(payloadObj, null, 2),
            alg: headerObj && headerObj.alg ? String(headerObj.alg) : "",
            expStatus: expStatus,
            expText: expText,
            hasSignature: parts.length === 3 && parts[2].length > 0
        }
    } catch (e) {
        return { ok: false, error: "invalid_jwt" }
    }
}

// ---------------- Password & UUID v4 Generator ----------------

var _rngState = (Date.now() ^ 0x5A17C3D1) >>> 0
var _rngCounter = 1

function _nextU32() {
    // Mix Math.random() + xorshift32 + monotonic counter + timestamp jitter
    var r = Math.floor(Math.random() * 0x100000000) >>> 0
    var x = (_rngState ^ r ^ ((_rngCounter++ * 2654435761) >>> 0) ^ (Date.now() & 0xFFFFFFFF)) >>> 0
    x ^= (x << 13) >>> 0
    x ^= x >>> 17
    x ^= (x << 5) >>> 0
    _rngState = x >>> 0
    return _rngState
}

function _randInt(maxExclusive) {
    if (maxExclusive <= 1) return 0
    var limit = Math.floor(0x100000000 / maxExclusive) * maxExclusive
    var v = _nextU32()
    while (v >= limit) v = _nextU32()
    return v % maxExclusive
}

function passwordPool(opts) {
    var o = opts || {}
    var pools = []
    if (o.upper !== false) pools.push("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    if (o.lower !== false) pools.push("abcdefghijklmnopqrstuvwxyz")
    if (o.digits !== false) pools.push("0123456789")
    if (o.symbols === true) pools.push("!@#$%^&*()-_=+[]{}|;:,.<>?")
    if (pools.length === 0) pools.push("abcdefghijklmnopqrstuvwxyz")
    return pools
}

function passwordEntropyBits(length, opts) {
    var len = Math.max(8, Math.min(64, Math.round(Number(length) || 16)))
    var pools = passwordPool(opts)
    var size = 0
    for (var i = 0; i < pools.length; ++i) size += pools[i].length
    return Math.round(len * (Math.log(Math.max(2, size)) / Math.LN2))
}

function generatePassword(length, opts) {
    var len = Math.max(8, Math.min(64, Math.round(Number(length) || 16)))
    var pools = passwordPool(opts)
    var all = pools.join("")
    var chars = []
    for (var i = 0; i < pools.length && chars.length < len; ++i) {
        var p = pools[i]
        chars.push(p.charAt(_randInt(p.length)))
    }
    while (chars.length < len) {
        chars.push(all.charAt(_randInt(all.length)))
    }
    // Fisher-Yates shuffle
    for (var j = chars.length - 1; j > 0; --j) {
        var k = _randInt(j + 1)
        var tmp = chars[j]
        chars[j] = chars[k]
        chars[k] = tmp
    }
    return chars.join("")
}

function generateUuidV4() {
    var hex = "0123456789abcdef"
    var bytes = []
    for (var i = 0; i < 16; ++i) bytes.push(_nextU32() & 0xFF)
    bytes[6] = (bytes[6] & 0x0F) | 0x40
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    var s = ""
    for (var b = 0; b < 16; ++b) {
        if (b === 4 || b === 6 || b === 8 || b === 10) s += "-"
        s += hex.charAt((bytes[b] >> 4) & 0xF) + hex.charAt(bytes[b] & 0xF)
    }
    return s
}

// ---------------- Regex Tester & Line Diff ----------------

function escapeHtml(s) {
    return String(s || "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/\n/g, "<br/>")
}

function testRegex(pattern, flags, text, accentHex) {
    var pat = String(pattern || "")
    var src = String(text || "")
    if (pat.length === 0)
        return { ok: true, count: 0, matches: [], html: escapeHtml(src), error: "" }
    var fl = String(flags || "").replace(/[^gim]/g, "")
    var rx
    try {
        rx = new RegExp(pat, fl)
    } catch (e) {
        return { ok: false, count: 0, matches: [], html: escapeHtml(src), error: String(e.message || e) }
    }

    var matches = []
    var html = ""
    var lastEnd = 0
    var col = accentHex || "#89b4fa"

    if (fl.indexOf("g") >= 0) {
        var m
        var safety = 0
        while ((m = rx.exec(src)) !== null && safety < 200) {
            safety++
            var start = m.index
            var len = m[0].length
            var groups = []
            for (var g = 1; g < m.length; ++g)
                groups.push(m[g] !== undefined ? String(m[g]) : "")
            matches.push({ index: start, match: m[0], groups: groups })
            if (start >= lastEnd) {
                html += escapeHtml(src.slice(lastEnd, start))
                html += "<span style='background-color:" + col + ";color:#11111b;'><b>" + escapeHtml(m[0]) + "</b></span>"
                lastEnd = start + len
            }
            if (len === 0) {
                if (rx.lastIndex >= src.length) break
                rx.lastIndex++
            }
        }
    } else {
        var single = rx.exec(src)
        if (single) {
            var grps = []
            for (var gi = 1; gi < single.length; ++gi)
                grps.push(single[gi] !== undefined ? String(single[gi]) : "")
            matches.push({ index: single.index, match: single[0], groups: grps })
            html += escapeHtml(src.slice(0, single.index))
            html += "<span style='background-color:" + col + ";color:#11111b;'><b>" + escapeHtml(single[0]) + "</b></span>"
            lastEnd = single.index + single[0].length
        }
    }
    html += escapeHtml(src.slice(lastEnd))
    return { ok: true, count: matches.length, matches: matches, html: html, error: "" }
}

function diffLines(textA, textB) {
    var a = String(textA || "").length === 0 ? [] : String(textA).split("\n")
    var b = String(textB || "").length === 0 ? [] : String(textB).split("\n")
    var m = Math.min(a.length, 300)
    var n = Math.min(b.length, 300)

    // LCS DP table
    var dp = new Array(m + 1)
    for (var i = 0; i <= m; ++i) {
        dp[i] = new Array(n + 1)
        for (var j = 0; j <= n; ++j) dp[i][j] = 0
    }
    for (var i2 = m - 1; i2 >= 0; --i2) {
        for (var j2 = n - 1; j2 >= 0; --j2) {
            if (a[i2] === b[j2])
                dp[i2][j2] = dp[i2 + 1][j2 + 1] + 1
            else
                dp[i2][j2] = dp[i2 + 1][j2] >= dp[i2][j2 + 1] ? dp[i2 + 1][j2] : dp[i2][j2 + 1]
        }
    }

    var lines = []
    var added = 0
    var removed = 0
    var same = 0
    var ia = 0
    var ib = 0
    while (ia < m && ib < n) {
        if (a[ia] === b[ib]) {
            lines.push({ kind: "same", numA: ia + 1, numB: ib + 1, text: a[ia] })
            same++; ia++; ib++
        } else if (dp[ia + 1][ib] >= dp[ia][ib + 1]) {
            lines.push({ kind: "del", numA: ia + 1, numB: 0, text: a[ia] })
            removed++; ia++
        } else {
            lines.push({ kind: "add", numA: 0, numB: ib + 1, text: b[ib] })
            added++; ib++
        }
    }
    while (ia < m) {
        lines.push({ kind: "del", numA: ia + 1, numB: 0, text: a[ia] })
        removed++; ia++
    }
    while (ib < n) {
        lines.push({ kind: "add", numA: 0, numB: ib + 1, text: b[ib] })
        added++; ib++
    }
    return { added: added, removed: removed, unchanged: same, lines: lines }
}

// ---------------- chmod Calculator ----------------

function chmodFromBits(special, u, g, o) {
    var sp = (Number(special) || 0) & 7
    var ub = (Number(u) || 0) & 7
    var gb = (Number(g) || 0) & 7
    var ob = (Number(o) || 0) & 7

    function triad(bits, specialBit, specialChar) {
        var r = (bits & 4) ? "r" : "-"
        var w = (bits & 2) ? "w" : "-"
        var x = (bits & 1) ? "x" : "-"
        if (specialBit)
            x = (bits & 1) ? specialChar : specialChar.toUpperCase()
        return r + w + x
    }

    var symbolic = triad(ub, (sp & 4) !== 0, "s")
        + triad(gb, (sp & 2) !== 0, "s")
        + triad(ob, (sp & 1) !== 0, "t")
    var octal = (sp > 0 ? String(sp) : "") + String(ub) + String(gb) + String(ob)
    return { ok: true, octal: octal, symbolic: symbolic, special: sp, u: ub, g: gb, o: ob }
}

function chmodFromOctal(raw) {
    var s = String(raw || "").trim()
    if (!/^[0-7]{3,4}$/.test(s))
        return { ok: false }
    var sp = s.length === 4 ? parseInt(s.charAt(0), 8) : 0
    var off = s.length === 4 ? 1 : 0
    return chmodFromBits(
        sp,
        parseInt(s.charAt(off), 8),
        parseInt(s.charAt(off + 1), 8),
        parseInt(s.charAt(off + 2), 8)
    )
}

function chmodFromSymbolic(raw) {
    var s = String(raw || "").trim()
    if (s.length === 10 && /^[dlcbps-]/.test(s))
        s = s.slice(1)
    if (s.length !== 9)
        return { ok: false }
    var sp = 0
    function parseTriad(str, pos, spMask, spChar) {
        var c0 = str.charAt(pos), c1 = str.charAt(pos + 1), c2 = str.charAt(pos + 2)
        if ((c0 !== "r" && c0 !== "-") || (c1 !== "w" && c1 !== "-"))
            return -1
        var bits = (c0 === "r" ? 4 : 0) | (c1 === "w" ? 2 : 0)
        if (c2 === "x") bits |= 1
        else if (c2 === spChar) { bits |= 1; sp |= spMask }
        else if (c2 === spChar.toUpperCase()) { sp |= spMask }
        else if (c2 !== "-") return -1
        return bits
    }
    var u = parseTriad(s, 0, 4, "s")
    var g = parseTriad(s, 3, 2, "s")
    var o = parseTriad(s, 6, 1, "t")
    if (u < 0 || g < 0 || o < 0)
        return { ok: false }
    return chmodFromBits(sp, u, g, o)
}

// ---------------- IPv4 CIDR Calculator ----------------

function _u32ToIp(v) {
    return ((v >>> 24) & 255) + "." + ((v >>> 16) & 255) + "." + ((v >>> 8) & 255) + "." + (v & 255)
}

function calcCidr(raw) {
    var s = String(raw || "").trim()
    var m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?:\/(\d{1,2}))?$/.exec(s)
    if (!m)
        return { ok: false, error: "invalid_cidr" }
    var a = Number(m[1]), b = Number(m[2]), c = Number(m[3]), d = Number(m[4])
    var prefix = m[5] !== undefined ? Number(m[5]) : 24
    if (a > 255 || b > 255 || c > 255 || d > 255 || prefix < 0 || prefix > 32)
        return { ok: false, error: "invalid_cidr" }

    var ip = (((a << 24) >>> 0) | (b << 16) | (c << 8) | d) >>> 0
    var mask = prefix === 0 ? 0 : ((0xFFFFFFFF << (32 - prefix)) >>> 0)
    var wildcard = (~mask) >>> 0
    var network = (ip & mask) >>> 0
    var broadcast = (network | wildcard) >>> 0
    var total = Math.pow(2, 32 - prefix)
    var usable, firstHost, lastHost
    if (prefix === 32) {
        usable = 1
        firstHost = network
        lastHost = network
    } else if (prefix === 31) {
        usable = 2
        firstHost = network
        lastHost = broadcast
    } else {
        usable = Math.max(0, total - 2)
        firstHost = (network + 1) >>> 0
        lastHost = (broadcast - 1) >>> 0
    }
    return {
        ok: true,
        cidr: _u32ToIp(network) + "/" + prefix,
        network: _u32ToIp(network),
        broadcast: _u32ToIp(broadcast),
        netmask: _u32ToIp(mask),
        wildcard: _u32ToIp(wildcard),
        firstHost: _u32ToIp(firstHost),
        lastHost: _u32ToIp(lastHost),
        totalAddresses: total,
        usableHosts: usable
    }
}
