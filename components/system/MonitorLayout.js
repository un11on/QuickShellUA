.pragma library
.import "../translations/I18nCore.js" as I18nCore

// Pure model helpers for Display Manager 2.0. Coordinates are always
// Hyprland logical coordinates (pixels after scale and rotation).

function clone(v) {
    return JSON.parse(JSON.stringify(v))
}

function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v))
}

function logicalSize(m) {
    var w = Number(m && m.width ? m.width : 0)
    var h = Number(m && m.height ? m.height : 0)
    var s = Number(m && m.scale ? m.scale : 1)
    if (!(s > 0)) s = 1
    var lw = w / s
    var lh = h / s
    var tr = Number(m && m.transform !== undefined ? m.transform : 0)
    if (tr === 1 || tr === 3) return { width: lh, height: lw }
    return { width: lw, height: lh }
}

function monitorRect(m) {
    var sz = logicalSize(m)
    var x = Number(m && m.x !== undefined ? m.x : 0)
    var y = Number(m && m.y !== undefined ? m.y : 0)
    return { x: x, y: y, width: sz.width, height: sz.height }
}

function overlaps(a, b) {
    return a.x < b.x + b.width - 0.5 && a.x + a.width > b.x + 0.5
        && a.y < b.y + b.height - 0.5 && a.y + a.height > b.y + 0.5
}

function edgesTouch(a, b) {
    var eps = 0.5
    var overlapY = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y)
    var overlapX = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x)
    if (Math.abs((a.x + a.width) - b.x) <= eps && overlapY > eps) return true
    if (Math.abs((b.x + b.width) - a.x) <= eps && overlapY > eps) return true
    if (Math.abs((a.y + a.height) - b.y) <= eps && overlapX > eps) return true
    if (Math.abs((b.y + b.height) - a.y) <= eps && overlapX > eps) return true
    return false
}

function validate(monitors, primaryName) {
    var list = monitors || []
    var active = []
    for (var i = 0; i < list.length; ++i) {
        var m = list[i]
        if (!m || !m.name) return { ok: false, errorKey: "system.monitorlayout.invalid_display_entry", errorParams: ({}) }
        if (m.disabled) continue
        active.push(m)
        if (!(Number(m.width) > 0 && Number(m.height) > 0))
            return { ok: false, errorKey: "system.monitorlayout.for_no_resolution", errorParams: { name: m.name } }
        if (!(Number(m.scale) > 0))
            return { ok: false, errorKey: "system.monitorlayout.invalid_scale_for_value", errorParams: { name: m.name } }
        if ((m.transform !== undefined) && (Number(m.transform) < 0 || Number(m.transform) > 7))
            return { ok: false, errorKey: "system.monitorlayout.invalid_orientation_for_value", errorParams: { name: m.name } }
        if (Math.abs(Number(m.x)) > 100000 || Math.abs(Number(m.y)) > 100000)
            return { ok: false, errorKey: "system.monitorlayout.coordinates_out_of_bounds", errorParams: { name: m.name } }
        // The selected mode must exist in the monitor's supported modes.
        var modes = m.availableModes || []
        if (modes.length > 0) {
            var found = false
            for (var mi = 0; mi < modes.length; ++mi) {
                var mode = modes[mi]
                if (Number(mode.width) === Number(m.width)
                        && Number(mode.height) === Number(m.height)
                        && Math.abs(Number(mode.refreshRate) - Number(m.refreshRate)) < 0.15) {
                    found = true
                    break
                }
            }
            if (!found)
                return { ok: false, errorKey: "system.monitorlayout.mode_not_supported", errorParams: {
                    name: m.name, width: m.width, height: m.height, refreshRate: m.refreshRate
                } }
        }
    }
    if (active.length === 0)
        return { ok: false, errorKey: "system.monitorlayout.at_least_one_display_must_remain_enabled", errorParams: ({}) }
    for (var a = 0; a < active.length; ++a) {
        for (var b = a + 1; b < active.length; ++b) {
            if (overlaps(monitorRect(active[a]), monitorRect(active[b])))
                return { ok: false, errorKey: "system.monitorlayout.displays_overlap", errorParams: {
                    first: active[a].name, second: active[b].name
                } }
        }
    }
    // Every enabled display must be reachable through a shared edge; gaps
    // between logical rectangles make the pointer stop at the screen edge.
    var seen = {}
    var queue = [0]
    seen[0] = true
    while (queue.length > 0) {
        var cur = queue.shift()
        var rcur = monitorRect(active[cur])
        for (var n = 0; n < active.length; ++n) {
            if (seen[n]) continue
            if (edgesTouch(rcur, monitorRect(active[n]))) {
                seen[n] = true
                queue.push(n)
            }
        }
    }
    for (var chk = 0; chk < active.length; ++chk) {
        if (!seen[chk])
            return { ok: false, errorKey: "system.monitorlayout.display_no_shared_edge", errorParams: { name: active[chk].name } }
    }
    if (primaryName && primaryName.length > 0) {
        var pfound = false
        for (var p = 0; p < active.length; ++p)
            if (active[p].name === primaryName) pfound = true
        if (!pfound)
            return { ok: false, errorKey: "system.monitorlayout.primary_display_disabled", errorParams: { name: primaryName } }
    }
    return { ok: true, errorKey: "", errorParams: ({}) }
}

// Place the primary monitor at (0,0), keep monitors previously on its left
// to the left and the rest to the right. No overlaps, shared vertical center.
function autoArrange(monitors, primaryName) {
    var list = clone(monitors || [])
    var enabled = []
    for (var i = 0; i < list.length; ++i) {
        if (!list[i].disabled) enabled.push(list[i])
    }
    if (enabled.length === 0) return list
    var primary = null
    for (var p = 0; p < enabled.length; ++p)
        if (enabled[p].name === primaryName) primary = enabled[p]
    if (!primary) {
        // Prefer the currently focused monitor, otherwise left-most.
        for (var f = 0; f < enabled.length; ++f)
            if (enabled[f].focused) primary = enabled[f]
    }
    if (!primary) {
        enabled.sort(function(a, b) {
            return (Number(a.x) - Number(b.x)) || String(a.name).localeCompare(String(b.name))
        })
        primary = enabled[0]
    }

    var pRect = monitorRect(primary)
    var pCenterY = pRect.y + pRect.height / 2

    var left = [], right = []
    for (var e = 0; e < enabled.length; ++e) {
        var m = enabled[e]
        if (m.name === primary.name) continue
        if (Number(m.x) < Number(primary.x)) left.push(m)
        else right.push(m)
    }
    left.sort(function(a, b) {
        return (Number(b.x) - Number(a.x)) || String(a.name).localeCompare(String(b.name))
    })
    right.sort(function(a, b) {
        return (Number(a.x) - Number(b.x)) || String(a.name).localeCompare(String(b.name))
    })

    primary.x = 0
    primary.y = 0
    // Pack left monitors flush against the primary's left edge (x = 0).
    var cursorLeft = 0
    for (var ll = 0; ll < left.length; ++ll) {
        var lmon = left[ll]
        var lsz = monitorRect(lmon)
        cursorLeft -= lsz.width
        lmon.x = Math.round(cursorLeft)
        lmon.y = Math.round((pRect.height - lsz.height) / 2)
    }
    var cursorRight = pRect.width
    for (var r = 0; r < right.length; ++r) {
        var rm = right[r]
        var rsz = monitorRect(rm)
        rm.x = Math.round(cursorRight)
        rm.y = Math.round((pRect.height - rsz.height) / 2)
        cursorRight += rsz.width
    }

    // Merge updated positions back into the cloned list.
    var map = {}
    for (var k = 0; k < enabled.length; ++k) map[enabled[k].name] = enabled[k]
    for (var j = 0; j < list.length; ++j)
        if (map[list[j].name]) list[j] = map[list[j].name]
    return list
}

function resolutions(monitor) {
    var modes = monitor && monitor.availableModes ? monitor.availableModes : []
    var map = {}
    for (var i = 0; i < modes.length; ++i) {
        var m = modes[i]
        if (!m || !(m.width > 0) || !(m.height > 0)) continue
        var key = m.width + "x" + m.height
        if (!map[key]) map[key] = { width: m.width, height: m.height, key: key }
    }
    // Include the current mode only if the driver did not list it.
    if (monitor && monitor.width > 0 && monitor.height > 0) {
        var ck = monitor.width + "x" + monitor.height
        if (!map[ck]) map[ck] = { width: monitor.width, height: monitor.height, key: ck }
    }
    var out = []
    for (var k in map) out.push(map[k])
    out.sort(function(a, b) { return (b.width * b.height) - (a.width * a.height) })
    return out
}

function refreshRates(monitor, width, height) {
    var modes = monitor && monitor.availableModes ? monitor.availableModes : []
    var out = []
    var seen = {}
    for (var i = 0; i < modes.length; ++i) {
        var m = modes[i]
        if (!m || Number(m.width) !== Number(width) || Number(m.height) !== Number(height)) continue
        var rr = Number(m.refreshRate)
        if (!(rr > 0)) continue
        var key = String(Math.round(rr * 100) / 100)
        if (!seen[key]) { seen[key] = true; out.push(rr) }
    }
    if (out.length === 0 && monitor && Number(monitor.width) === Number(width)
            && Number(monitor.height) === Number(height) && Number(monitor.refreshRate) > 0)
        out.push(Number(monitor.refreshRate))
    out.sort(function(a, b) { return b - a })
    return out
}

function scaleOptions(current) {
    var opts = [1, 1.25, 1.5, 1.75, 2]
    var c = Number(current)
    if (c > 0) {
        var exists = false
        for (var i = 0; i < opts.length; ++i)
            if (Math.abs(opts[i] - c) < 0.001) exists = true
        if (!exists) opts.push(c)
    }
    opts.sort(function(a, b) { return a - b })
    return opts
}

function orientationLabel(t) {
    var n = Number(t) || 0
    if (n === 1) return "90°"
    if (n === 2) return "180°"
    if (n === 3) return "270°"
    if (n === 4) return I18nCore.t("system.monitorlayout.90_mirrored")
    if (n === 5) return I18nCore.t("system.monitorlayout.270_mirrored")
    if (n === 6) return I18nCore.t("system.monitorlayout.90_mirrored")
    if (n === 7) return I18nCore.t("system.monitorlayout.270_mirrored")
    return "0°"
}

function bounds(monitors) {
    var minX = 0, minY = 0, maxX = 0, maxY = 0, any = false
    for (var i = 0; i < (monitors || []).length; ++i) {
        var m = monitors[i]
        if (!m || m.disabled) continue
        var r = monitorRect(m)
        if (!any) {
            minX = r.x; minY = r.y; maxX = r.x + r.width; maxY = r.y + r.height; any = true
        } else {
            minX = Math.min(minX, r.x); minY = Math.min(minY, r.y)
            maxX = Math.max(maxX, r.x + r.width); maxY = Math.max(maxY, r.y + r.height)
        }
    }
    if (!any) return { minX: 0, minY: 0, maxX: 1, maxY: 1, width: 1, height: 1 }
    return { minX: minX, minY: minY, maxX: maxX, maxY: maxY,
             width: Math.max(1, maxX - minX), height: Math.max(1, maxY - minY) }
}
