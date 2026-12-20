.pragma library
.import "../translations/I18nCore.js" as I18nCore

// ============================================================================
// QuickShellUA System Monitor — pure parsers / calculators.
// No QML objects, no timers, no I/O. SystemMonitor.qml owns all FileView/Process
// instances and passes raw text into these helpers.
// ============================================================================

var HISTORY_LENGTH = 60
var SECTOR_BYTES = 512
var USER_HZ = 100

function clamp(v, lo, hi) {
    if (isNaN(v))
        return lo
    return Math.max(lo, Math.min(hi, v))
}

function pushHistory(arr, value, len) {
    var src = arr && arr.length ? arr : []
    var out = src.slice(Math.max(0, src.length - (len - 1)))
    out.push(value)
    var pad = (typeof value === "number" && value < 0) ? value : 0
    while (out.length < len)
        out.unshift(pad)
    return out
}

// Long-form history for hardware manager charts: pads missing leading samples
// with -1 so charts render gaps instead of fake zeros.
function pushHistoryGap(arr, value, len) {
    var src = arr && arr.length ? arr : []
    var out = src.slice(Math.max(0, src.length - (len - 1)))
    out.push((value === undefined || value === null || !isFinite(Number(value))) ? -1 : Number(value))
    while (out.length < len)
        out.unshift(-1)
    return out
}

function formatBytes(bytes, decimals) {
    var b = Number(bytes)
    if (!isFinite(b) || b <= 0)
        return "0 B"
    var units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]
    var i = 0
    var v = b
    while (v >= 1024 && i < units.length - 1) { v /= 1024; i++ }
    var d = (decimals === undefined) ? (v >= 100 ? 0 : (v >= 10 ? 1 : 2)) : decimals
    return v.toFixed(d) + " " + units[i]
}

function formatSpeed(bytesPerSec) {
    var b = Number(bytesPerSec)
    if (!isFinite(b) || b <= 0)
        return "0 B/s"
    if (b < 1024)
        return Math.round(b) + " B/s"
    if (b < 1048576)
        return (b / 1024).toFixed(1) + " KB/s"
    if (b < 1073741824)
        return (b / 1048576).toFixed(1) + " MB/s"
    return (b / 1073741824).toFixed(2) + " GB/s"
}

function formatGiB(bytes) {
    var b = Number(bytes) || 0
    return (b / 1073741824).toFixed(1) + " GiB"
}

function formatUptime(seconds) {
    var s = Math.floor(Number(seconds) || 0)
    if (s <= 0)
        return "—"
    var d = Math.floor(s / 86400); s -= d * 86400
    var h = Math.floor(s / 3600); s -= h * 3600
    var m = Math.floor(s / 60)
    if (d > 0)
        return I18nCore.t("monitorpage.uptime_dhm", { days: d, hours: h, minutes: m })
    if (h > 0)
        return I18nCore.t("monitorpage.uptime_hm", { hours: h, minutes: m })
    return I18nCore.t("monitorpage.uptime_m", { minutes: m })
}

function formatTemp(c) {
    if (c === null || c === undefined || !isFinite(c))
        return I18nCore.t("audiocontrolpopup.unavailable")
    return Math.round(c) + "°C"
}

// ---------------------------------------------------------------------------
// CPU / memory / load / uptime / static CPU info
// ---------------------------------------------------------------------------

function parseCpuStat(text) {
    var lines = String(text || "").split("\n")
    var result = { total: 0, idle: 0, cores: [], count: 0 }
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i]
        if (line.indexOf("cpu") !== 0)
            continue
        var parts = line.trim().split(/\s+/)
        var name = parts[0]
        var vals = []
        for (var j = 1; j < parts.length && j <= 8; ++j)
            vals.push(parseInt(parts[j], 10) || 0)
        if (vals.length < 4)
            continue
        var idle = vals[3] + (vals.length > 4 ? vals[4] : 0)
        var total = 0
        for (var k = 0; k < vals.length; ++k)
            total += vals[k]
        if (name === "cpu") {
            result.total = total
            result.idle = idle
        } else if (name.indexOf("cpu") === 0) {
            result.cores.push({
                id: parseInt(name.substring(3), 10),
                total: total,
                idle: idle
            })
        }
    }
    result.count = result.cores.length
    return result
}

// Returns usage 0..1 or -1 when a delta baseline is not available yet.
function computeCpuUsage(prev, cur) {
    if (!prev || !cur)
        return -1
    var dTotal = cur.total - prev.total
    var dIdle = cur.idle - prev.idle
    if (dTotal <= 0)
        return -1
    if (dIdle < 0) dIdle = 0
    if (dIdle > dTotal) dIdle = dTotal
    return clamp(1 - dIdle / dTotal, 0, 1)
}

function computePerCoreUsage(prevCores, curCores) {
    var out = []
    if (!prevCores || !curCores)
        return out
    if (prevCores.length > 0 && prevCores[0].id !== undefined) {
        var prevMap = {}
        for (var p = 0; p < prevCores.length; ++p)
            prevMap[prevCores[p].id] = prevCores[p]
        for (var c = 0; c < curCores.length; ++c) {
            var pc = prevMap[curCores[c].id]
            if (!pc) { out.push(-1); continue }
            out.push(_coreUsageDelta(pc, curCores[c]))
        }
        return out
    }
    var n = Math.min(prevCores.length, curCores.length)
    for (var i = 0; i < n; ++i)
        out.push(_coreUsageDelta(prevCores[i], curCores[i]))
    return out
}

function _coreUsageDelta(prev, cur) {
    var dTotal = cur.total - prev.total
    var dIdle = cur.idle - prev.idle
    if (dTotal <= 0)
        return -1
    if (dIdle < 0) dIdle = 0
    if (dIdle > dTotal) dIdle = dTotal
    return clamp(1 - dIdle / dTotal, 0, 1)
}

function computePerCoreUsageMap(prev, cur) {
    var out = {}
    if (!prev || !cur || !prev.cores || !cur.cores)
        return out
    var prevMap = {}
    for (var i = 0; i < prev.cores.length; ++i) {
        if (prev.cores[i].id !== undefined)
            prevMap[prev.cores[i].id] = prev.cores[i]
    }
    for (var j = 0; j < cur.cores.length; ++j) {
        var c = cur.cores[j]
        var id = c.id !== undefined ? c.id : j
        var p = prevMap[id]
        out[id] = p ? _coreUsageDelta(p, c) : -1
    }
    return out
}

function parseCpuInfo(text) {
    var lines = String(text || "").split("\n")
    var model = ""
    var processors = 0
    var fallbackModel = ""
    var info = {
        model: "",
        cores: 0,
        vendorId: "",
        vendor: "",
        family: "",
        modelId: "",
        stepping: "",
        microcode: "",
        architecture: "",
        implementer: "",
        part: "",
        variant: "",
        revision: "",
        hardware: "",
        flags: [],
        flagsText: "",
        perProcessor: [],
        cpuMHz: []
    }
    var cur = null
    function flush() {
        if (!cur)
            return
        if (cur.processor !== undefined)
            info.perProcessor.push(cur)
        cur = null
    }
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i]
        if (line.trim() === "") {
            flush()
            continue
        }
        var idx = line.indexOf(":")
        if (idx < 0)
            continue
        var key = line.substring(0, idx).trim().toLowerCase()
        var val = line.substring(idx + 1).trim()
        if (!cur) cur = {}
        if (key === "processor") {
            if (/^\d+$/.test(val)) {
                processors++
                cur.processor = parseInt(val, 10)
            } else if (val && !fallbackModel) {
                fallbackModel = val
                info.hardware = val
            }
        } else if (key === "model name") {
            if (!model) model = val
            cur.modelName = val
        } else if (key === "vendor_id") {
            if (!info.vendorId) info.vendorId = val
            cur.vendorId = val
        } else if (key === "cpu family") {
            if (!info.family) info.family = val
        } else if (key === "model" && /^\d+$/.test(val)) {
            if (!info.modelId) info.modelId = val
        } else if (key === "stepping") {
            if (!info.stepping) info.stepping = val
        } else if (key === "microcode") {
            if (!info.microcode) info.microcode = val
        } else if (key === "cpu mhz") {
            var mhz = parseFloat(val)
            if (!isNaN(mhz)) info.cpuMHz.push(mhz)
            cur.mhz = mhz
        } else if (key === "flags" || key === "features") {
            if (!info.flagsText) info.flagsText = val
            var fs = val.split(/\s+/)
            for (var f = 0; f < fs.length; ++f) {
                if (fs[f] && info.flags.indexOf(fs[f]) < 0)
                    info.flags.push(fs[f])
            }
            cur.flags = val
        } else if (key === "hardware") {
            if (val && !fallbackModel) fallbackModel = val
            info.hardware = val
        } else if (key === "cpu model") {
            if (val && !fallbackModel) fallbackModel = val
        } else if (key === "cpu architecture") {
            if (!info.architecture) info.architecture = val
            if (val && !/^\d+$/.test(val) && !fallbackModel) fallbackModel = val
        } else if (key === "cpu implementer") {
            if (!info.implementer) info.implementer = val
        } else if (key === "cpu part") {
            if (!info.part) info.part = val
        } else if (key === "cpu variant") {
            if (!info.variant) info.variant = val
        } else if (key === "cpu revision") {
            if (!info.revision) info.revision = val
        } else if (key === "physical id") {
            cur.physicalId = val
        } else if (key === "core id") {
            cur.coreId = val
        }
    }
    flush()
    if (!model)
        model = fallbackModel
    info.model = model
    info.cores = processors
    info.vendor = normalizeCpuVendor(info.vendorId, info.implementer)
    return info
}

function normalizeCpuVendor(vendorId, implementer) {
    var v = String(vendorId || "").trim()
    var lower = v.toLowerCase()
    if (lower.indexOf("intel") >= 0) return "Intel"
    if (lower.indexOf("amd") >= 0) return "AMD"
    if (lower.indexOf("arm") >= 0) return "ARM"
    if (lower.indexOf("qualcomm") >= 0) return "Qualcomm"
    if (lower.indexOf("apple") >= 0) return "Apple"
    if (lower.indexOf("ibm") >= 0) return "IBM"
    if (lower.indexOf("risc-v") >= 0 || lower.indexOf("riscv") >= 0) return "RISC-V"
    if (lower.indexOf("hygon") >= 0) return "Hygon"
    if (lower.indexOf("zhaoxin") >= 0) return "Zhaoxin"
    if (lower.indexOf("loongson") >= 0 || lower.indexOf("loongarch") >= 0) return "Loongson"
    if (v.length > 0) return v
    var imp = String(implementer || "").trim().toLowerCase()
    var armMap = {
        "0x41": "ARM", "0x42": "Broadcom", "0x43": "Cavium",
        "0x44": "DEC", "0x46": "Fujitsu", "0x48": "HiSilicon",
        "0x49": "Infineon", "0x4d": "Motorola/Freescale",
        "0x4e": "NVIDIA", "0x50": "APM", "0x51": "Qualcomm",
        "0x53": "Samsung", "0x56": "Marvell", "0x61": "Apple",
        "0x66": "Faraday", "0x69": "Intel", "0x6d": "Microsoft",
        "0xc0": "Ampere"
    }
    if (armMap[imp]) return armMap[imp]
    if (imp) return implementer
    return "Unknown"
}

function parseMeminfo(text) {
    var raw = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i]
        var idx = line.indexOf(":")
        if (idx < 0)
            continue
        var key = line.substring(0, idx).trim()
        var v = parseFloat(line.substring(idx + 1).trim())
        if (!isNaN(v))
            raw[key] = v
    }
    var totalKb = raw.MemTotal || 0
    var availKb = raw.MemAvailable
    if (availKb === undefined || availKb <= 0) {
        availKb = (raw.MemFree || 0) + (raw.Buffers || 0) + (raw.Cached || 0) + (raw.SReclaimable || 0)
    }
    var cacheKb = (raw.Cached || 0) + (raw.SReclaimable || 0) - (raw.Shmem || 0)
    if (cacheKb < 0) cacheKb = 0
    var swapTotalKb = raw.SwapTotal || 0
    var swapFreeKb = raw.SwapFree || 0
    var swapUsedKb = Math.max(0, swapTotalKb - swapFreeKb)
    var totalBytes = totalKb * 1024
    var usedBytes = Math.max(0, totalKb - availKb) * 1024
    var availBytes = Math.max(0, Math.min(totalKb, availKb)) * 1024
    return {
        totalBytes: totalBytes,
        availableBytes: availBytes,
        usedBytes: usedBytes,
        usage: totalKb > 0 ? clamp(usedBytes / totalBytes, 0, 1) : 0,
        totalGiB: totalBytes / 1073741824,
        usedGiB: usedBytes / 1073741824,
        availableGiB: availBytes / 1073741824,
        cacheGiB: cacheKb * 1024 / 1073741824,
        buffersGiB: (raw.Buffers || 0) * 1024 / 1073741824,
        sharedGiB: (raw.Shmem || 0) * 1024 / 1073741824,
        swapTotalGiB: swapTotalKb * 1024 / 1073741824,
        swapUsedGiB: swapUsedKb * 1024 / 1073741824,
        swapUsage: swapTotalKb > 0 ? clamp(swapUsedKb / swapTotalKb, 0, 1) : 0
    }
}

function parseLoadavg(text) {
    var parts = String(text || "").trim().split(/\s+/)
    return {
        load1: parseFloat(parts[0]) || 0,
        load5: parseFloat(parts[1]) || 0,
        load15: parseFloat(parts[2]) || 0,
        running: parseInt(parts[3], 10) || 0
    }
}

function parseUptime(text) {
    return parseFloat(String(text || "").trim().split(/\s+/)[0]) || 0
}

// ---------------------------------------------------------------------------
// Disks (/proc/diskstats + sysfs discovery)
// ---------------------------------------------------------------------------

function parseDiskstats(text) {
    var map = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; ++i) {
        var parts = lines[i].trim().split(/\s+/)
        if (parts.length < 14)
            continue
        var name = parts[2]
        map[name] = {
            reads: parseInt(parts[3], 10) || 0,
            sectorsRead: parseInt(parts[5], 10) || 0,
            msReading: parseInt(parts[6], 10) || 0,
            writes: parseInt(parts[7], 10) || 0,
            sectorsWritten: parseInt(parts[9], 10) || 0,
            msWriting: parseInt(parts[10], 10) || 0,
            ioMs: parseInt(parts[12], 10) || 0
        }
    }
    return map
}

function computeDiskRates(prev, cur, dtMs) {
    var out = {}
    if (!cur)
        return out
    var dt = Number(dtMs) / 1000
    for (var name in cur) {
        if (!Object.prototype.hasOwnProperty.call(cur, name))
            continue
        var c = cur[name]
        var r = { readBps: 0, writeBps: 0, readIops: 0, writeIops: 0, busyPct: 0 }
        var p = prev ? prev[name] : null
        if (p && dt > 0) {
            var dReads = c.reads - p.reads
            var dWrites = c.writes - p.writes
            var dSectorsRead = c.sectorsRead - p.sectorsRead
            var dSectorsWritten = c.sectorsWritten - p.sectorsWritten
            var dIoMs = c.ioMs - p.ioMs
            if (dReads >= 0 && dWrites >= 0 && dSectorsRead >= 0 && dSectorsWritten >= 0 && dIoMs >= 0) {
                r.readBps = dSectorsRead * SECTOR_BYTES / dt
                r.writeBps = dSectorsWritten * SECTOR_BYTES / dt
                r.readIops = dReads / dt
                r.writeIops = dWrites / dt
                r.busyPct = clamp(dIoMs / (dt * 1000) * 100, 0, 100)
            }
        }
        out[name] = r
    }
    return out
}

// ---------------------------------------------------------------------------
// Network
// ---------------------------------------------------------------------------

function parseNetDev(text) {
    var map = {}
    var lines = String(text || "").split("\n")
    for (var i = 2; i < lines.length; ++i) {
        var line = lines[i].trim()
        if (!line)
            continue
        var colon = line.indexOf(":")
        if (colon < 0)
            continue
        var name = line.substring(0, colon).trim()
        var p = line.substring(colon + 1).trim().split(/\s+/)
        if (p.length < 10)
            continue
        map[name] = {
            rxBytes: parseInt(p[0], 10) || 0,
            rxPackets: parseInt(p[1], 10) || 0,
            txBytes: parseInt(p[8], 10) || 0,
            txPackets: parseInt(p[9], 10) || 0
        }
    }
    return map
}

function computeNetRates(prev, cur, dtSec) {
    var out = {}
    if (!cur)
        return out
    for (var name in cur) {
        if (!Object.prototype.hasOwnProperty.call(cur, name))
            continue
        var c = cur[name]
        var r = { rxRate: 0, txRate: 0 }
        var p = prev ? prev[name] : null
        if (p && dtSec > 0) {
            var dRx = c.rxBytes - p.rxBytes
            var dTx = c.txBytes - p.txBytes
            if (dRx >= 0 && dTx >= 0) {
                r.rxRate = dRx / dtSec
                r.txRate = dTx / dtSec
            }
        }
        out[name] = r
    }
    return out
}

// One combined metadata probe for the Network domain (default route + IP).
// Runs only while monitoring is active (about every 15 s), never per interface.
function metadataScript() {
    return [
        'route=$(ip -j route get 1 2>/dev/null || ip route get 1 2>/dev/null || true)',
        'ipaddr=$(hostname -I 2>/dev/null || true)',
        'if [ -z "$ipaddr" ] && command -v ip >/dev/null 2>&1; then',
        '  ipaddr=$(ip -4 -o addr show scope global 2>/dev/null | head -n 1 | awk "{print \\$4}" | cut -d/ -f1)',
        'fi',
        'printf "%s\\n--QSUA-IP--\\n%s\\n" "$route" "$ipaddr"',
        'exit 0'
    ].join("\n")
}

function parseMetadataOutput(text) {
    var s = String(text || "")
    var marker = "\n--QSUA-IP--\n"
    var idx = s.indexOf(marker)
    var routePart = idx >= 0 ? s.substring(0, idx) : s
    var ipPart = idx >= 0 ? s.substring(idx + marker.length) : ""
    return {
        route: parseRouteOutput(routePart),
        rawRoute: routePart.trim(),
        ipAddress: parseHostnameI(ipPart)
    }
}

function parseRouteOutput(text) {
    var str = String(text || "").trim()
    if (!str)
        return ""
    try {
        var routes = JSON.parse(str)
        if (routes && routes.length > 0 && routes[0].dev)
            return String(routes[0].dev)
    } catch (e) {
        // plain text fallback below
    }
    var m = str.match(/\bdev\s+(\S+)/)
    return m ? m[1] : ""
}

function parseProcRoute(text) {
    var lines = String(text || "").split("\n")
    var best = ""
    var bestMetric = 1e9
    for (var i = 1; i < lines.length; ++i) {
        var p = lines[i].trim().split(/\s+/)
        if (p.length < 8)
            continue
        if (p[1] !== "00000000")
            continue
        var flags = parseInt(p[3], 16)
        if (!isNaN(flags) && (flags & 1) === 0)
            continue
        var metric = parseInt(p[6], 10)
        if (isNaN(metric))
            metric = 0
        if (metric < bestMetric) {
            bestMetric = metric
            best = p[0]
        }
    }
    return best
}

function parseHostnameI(text) {
    var parts = String(text || "").trim().split(/\s+/)
    for (var i = 0; i < parts.length; ++i) {
        if (parts[i] && parts[i].indexOf("127.") !== 0)
            return parts[i]
    }
    return parts.length > 0 ? parts[0] : ""
}

function classifyInterface(iface) {
    var lower = String(iface || "").toLowerCase()
    if (!lower)
        return { connectionType: "disconnected", vpnActive: false }
    if (lower.indexOf("tun") === 0 || lower.indexOf("tap") === 0
            || lower.indexOf("wg") === 0 || lower.indexOf("vpn") >= 0
            || lower.indexOf("tailscale") === 0 || lower.indexOf("zt") === 0)
        return { connectionType: "vpn", vpnActive: true }
    if (lower.indexOf("wl") === 0 || lower.indexOf("wifi") >= 0 || lower.indexOf("wlan") === 0)
        return { connectionType: "wifi", vpnActive: false }
    if (lower.indexOf("eth") === 0 || lower.indexOf("en") === 0)
        return { connectionType: "ethernet", vpnActive: false }
    return { connectionType: "other", vpnActive: false }
}

function isVirtualInterface(name) {
    var n = String(name || "").toLowerCase()
    return n.indexOf("lo") === 0 || n.indexOf("docker") === 0 || n.indexOf("veth") === 0
        || n.indexOf("br-") === 0 || n.indexOf("virbr") === 0 || n.indexOf("tun") === 0
        || n.indexOf("tap") === 0 || n.indexOf("wg") === 0 || n.indexOf("tailscale") === 0
        || n.indexOf("podman") === 0 || n.indexOf("cni") === 0 || n.indexOf("dummy") === 0
}

// ---------------------------------------------------------------------------
// Processes (/proc/<pid>/stat only, never cmdline/environ)
// ---------------------------------------------------------------------------

function parseProcStatLine(line) {
    var s = String(line || "")
    var open = s.indexOf("(")
    var close = s.lastIndexOf(")")
    if (open <= 0 || close <= open)
        return null
    var pid = parseInt(s.substring(0, open).trim(), 10)
    if (isNaN(pid) || pid <= 0)
        return null
    var name = s.substring(open + 1, close)
    var rest = s.substring(close + 1).trim().split(/\s+/)
    if (rest.length < 22)
        return null
    // rest[0] = field 3 (state); utime = field 14 -> rest[11], stime -> rest[12],
    // num_threads = field 20 -> rest[17], starttime = field 22 -> rest[19], rss = field 24 -> rest[21]
    var utime = parseInt(rest[11], 10) || 0
    var stime = parseInt(rest[12], 10) || 0
    return {
        pid: pid,
        name: name,
        state: rest[0],
        ticks: utime + stime,
        threads: parseInt(rest[17], 10) || 0,
        starttime: parseInt(rest[19], 10) || 0,
        rssPages: Math.max(0, parseInt(rest[21], 10) || 0)
    }
}

function parseProcesses(text, pageSize) {
    var ps = Number(pageSize) > 0 ? Number(pageSize) : 4096
    var lines = String(text || "").split("\n")
    var out = []
    for (var i = 0; i < lines.length; ++i) {
        var p = parseProcStatLine(lines[i])
        if (!p)
            continue
        p.rssBytes = p.rssPages * ps
        out.push(p)
    }
    return out
}

// CPU% convention: 100% = one logical CPU fully busy (top/htop style), so a
// multithreaded process can exceed 100%. prevMap is keyed by pid:starttime.
// clkTck comes from getconf CLK_TCK (USER_HZ is 100 on practically all Linux).
function computeProcessCpu(prevMap, procs, dtSec, ramTotalBytes, clkTck) {
    var hz = Number(clkTck) > 0 ? Number(clkTck) : USER_HZ
    var nextMap = {}
    var out = []
    var list = procs || []
    for (var i = 0; i < list.length; ++i) {
        var p = list[i]
        var key = p.pid + ":" + p.starttime
        nextMap[key] = p.ticks
        var cpu = 0
        var prev = prevMap ? prevMap[key] : undefined
        if (prev !== undefined && dtSec > 0) {
            var d = p.ticks - prev
            if (d > 0)
                cpu = clamp(d / hz / dtSec * 100, 0, 100 * 1024)
        }
        var ramPct = ramTotalBytes > 0 ? clamp(p.rssBytes / ramTotalBytes * 100, 0, 100) : 0
        out.push({
            pid: p.pid,
            name: p.name || ("pid " + p.pid),
            cpu: cpu,
            rssBytes: p.rssBytes,
            ramPct: ramPct,
            threads: p.threads,
            state: p.state
        })
    }
    return { processes: out, nextMap: nextMap }
}

// ---------------------------------------------------------------------------
// NVIDIA nvidia-smi CSV
// ---------------------------------------------------------------------------

function parseNvidiaField(v) {
    var s = String(v === undefined || v === null ? "" : v).trim()
    if (!s || s.indexOf("N/A") >= 0 || s.indexOf("Not Supported") >= 0 || s.indexOf("[") === 0)
        return null
    var n = parseFloat(s)
    return isNaN(n) ? null : n
}

// Legacy query order: index,name,memory.used,memory.total,utilization.gpu,temperature.gpu,power.draw,clocks.current.graphics
// New query order: index,name,uuid,pci.bus_id,driver_version,memory.used,memory.total,memory.free,
//   utilization.gpu,utilization.memory,temperature.gpu,power.draw,power.limit,
//   clocks.current.graphics,clocks.current.memory,clocks.max.graphics,clocks.max.memory,fan.speed
function parseNvidiaSmi(text) {
    var lines = String(text || "").split("\n")
    var out = []
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i].trim()
        if (!line)
            continue
        var p = line.split(",")
        if (p.length < 4)
            continue
        var index = parseInt(p[0].trim(), 10)
        if (isNaN(index))
            continue
        var isNew = /^GPU-/i.test(String(p[2] || "").trim())
                || (p.length >= 10 && /^[0-9a-fA-F]+:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-9a-fA-F]$/.test(String(p[3] || "").trim()))
        if (isNew && p.length >= 18) {
            var used = parseNvidiaField(p[5])
            var total = parseNvidiaField(p[6])
            var free = parseNvidiaField(p[7])
            if (free === null && used !== null && total !== null)
                free = Math.max(0, total - used)
            var util = parseNvidiaField(p[8])
            var utilMem = parseNvidiaField(p[9])
            out.push({
                index: index,
                name: p[1].trim(),
                uuid: String(p[2] || "").trim(),
                pciBusId: String(p[3] || "").trim(),
                driverVersion: String(p[4] || "").trim(),
                usedMiB: used,
                totalMiB: total,
                freeMiB: free,
                usage: util !== null ? clamp(util / 100, 0, 1) : null,
                utilizationMemory: utilMem !== null ? clamp(utilMem / 100, 0, 1) : null,
                tempC: parseNvidiaField(p[10]),
                powerW: parseNvidiaField(p[11]),
                powerLimitW: parseNvidiaField(p[12]),
                frequencyMhz: parseNvidiaField(p[13]),
                memoryFrequencyMhz: parseNvidiaField(p[14]),
                maxFrequencyMhz: parseNvidiaField(p[15]),
                maxMemoryFrequencyMhz: parseNvidiaField(p[16]),
                fanPercent: parseNvidiaField(p[17])
            })
        } else {
            var usedL = parseNvidiaField(p[2])
            var totalL = parseNvidiaField(p[3])
            var utilL = p.length > 4 ? parseNvidiaField(p[4]) : null
            var tempL = p.length > 5 ? parseNvidiaField(p[5]) : null
            var powerL = p.length > 6 ? parseNvidiaField(p[6]) : null
            var freqL = p.length > 7 ? parseNvidiaField(p[7]) : null
            out.push({
                index: index,
                name: p[1].trim(),
                usedMiB: usedL,
                totalMiB: totalL,
                freeMiB: (usedL !== null && totalL !== null) ? Math.max(0, totalL - usedL) : null,
                usage: utilL !== null ? clamp(utilL / 100, 0, 1) : null,
                tempC: tempL,
                powerW: powerL,
                frequencyMhz: freqL,
                driverVersion: "",
                pciBusId: "",
                memoryFrequencyMhz: null,
                fanPercent: null
            })
        }
    }
    return out
}

function parseNvidiaQ(text) {
    var lines = String(text || "").split("\n")
    var out = { driverVersion: "", cudaVersion: "", gpus: {} }
    var cur = null
    var curBus = ""
    var depth = 0
    for (var i = 0; i < lines.length; ++i) {
        var raw = lines[i]
        var trimmed = raw.trim()
        if (!trimmed)
            continue
        var indent = raw.length - raw.replace(/^\s+/, "").length
        if (indent === 0) {
            if (trimmed.indexOf("GPU ") === 0) {
                var bus = trimmed.substring(4).trim()
                curBus = normalizeBusId(bus)
                cur = {
                    busId: bus,
                    busKey: curBus,
                    name: "", architecture: "", vbios: "", uuid: "",
                    powerLimitW: null, powerDefaultLimitW: null,
                    powerMinLimitW: null, powerMaxLimitW: null,
                    pcieGenCurrent: null, pcieGenMax: null,
                    pcieWidthCurrent: null, pcieWidthMax: null
                }
                out.gpus[curBus] = cur
                continue
            }
            var cidx = trimmed.indexOf(":")
            if (cidx > 0) {
                var k0 = trimmed.substring(0, cidx).trim().toLowerCase()
                var v0 = trimmed.substring(cidx + 1).trim()
                if (k0 === "driver version") {
                    var vm = v0.match(/\d+\.\d+(?:\.\d+)*/)
                    if (vm) out.driverVersion = vm[0]
                } else if (k0 === "cuda version") {
                    var cm = v0.match(/\d+\.\d+(?:\.\d+)*/)
                    if (cm) out.cudaVersion = cm[0]
                }
            }
            continue
        }
        if (!cur)
            continue
        var idx = trimmed.indexOf(":")
        if (idx < 0)
            continue
        var key = trimmed.substring(0, idx).trim()
        var val = trimmed.substring(idx + 1).trim()
        var kl = key.toLowerCase()
        if (kl === "product architecture") cur.architecture = val
        else if (kl === "vbios version") cur.vbios = val
        else if (kl === "gpu uuid") cur.uuid = val
        else if (kl === "product name" && !cur.name) cur.name = val
        else if (kl === "current power limit" && cur.powerLimitW === null)
            cur.powerLimitW = parseNvidiaField(val)
        else if (kl === "default power limit" && cur.powerDefaultLimitW === null)
            cur.powerDefaultLimitW = parseNvidiaField(val)
        else if (kl === "min power limit" && cur.powerMinLimitW === null)
            cur.powerMinLimitW = parseNvidiaField(val)
        else if (kl === "max power limit" && cur.powerMaxLimitW === null)
            cur.powerMaxLimitW = parseNvidiaField(val)
    }
    return out
}

function normalizeBusId(v) {
    var s = String(v || "").trim().toLowerCase()
    if (!s)
        return ""
    var parts = s.split(":")
    if (parts.length >= 2) {
        var dom = parts[0].replace(/^0+/, "")
        if (dom === "") dom = "0"
        parts[0] = dom
        return parts.join(":")
    }
    return s
}

function parseNvidiaExtra(text) {
    var lines = String(text || "").split("\n")
    var out = {}
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i].trim()
        if (!line)
            continue
        var p = line.split(",")
        if (p.length < 2)
            continue
        var idx = parseInt(p[0].trim(), 10)
        if (isNaN(idx))
            continue
        out[idx] = {
            powerMaxLimitW: p.length > 1 ? parseNvidiaField(p[1]) : null,
            powerDefaultLimitW: p.length > 2 ? parseNvidiaField(p[2]) : null,
            powerMinLimitW: p.length > 3 ? parseNvidiaField(p[3]) : null,
            pcieGenCurrent: p.length > 4 ? parseNvidiaField(p[4]) : null,
            pcieGenMax: p.length > 5 ? parseNvidiaField(p[5]) : null,
            pcieWidthCurrent: p.length > 6 ? parseNvidiaField(p[6]) : null,
            pcieWidthMax: p.length > 7 ? parseNvidiaField(p[7]) : null
        }
    }
    return out
}

// AMD pp_dpm_sclk/mclk: lines like "0: 300Mhz *"
function parsePpDpm(text) {
    var lines = String(text || "").split("\n")
    var current = null
    var max = null
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i].trim()
        if (!line)
            continue
        var m = line.match(/(\d+(?:\.\d+)?)\s*Mhz/i)
        if (!m)
            continue
        var val = parseFloat(m[1])
        if (isNaN(val))
            continue
        if (max === null || val > max)
            max = val
        if (line.indexOf("*") >= 0)
            current = val
    }
    return { current: current, max: max }
}

// NVIDIA compute applications query:
// gpu_uuid,pid,process_name,used_memory
function parseNvidiaApps(text) {
    var lines = String(text || "").split("\n")
    var out = []
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i].trim()
        if (!line)
            continue
        var p = line.split(",")
        if (p.length < 4)
            continue
        var pid = parseInt(p[1].trim(), 10)
        if (isNaN(pid))
            continue
        var used = parseNvidiaField(p[p.length - 1])
        var name = p.slice(2, p.length - 1).join(",").trim()
        out.push({
            gpuUuid: p[0].trim(),
            pid: pid,
            name: name || ("pid " + pid),
            usedMiB: used
        })
    }
    return out
}

function _lastJsonObject(text) {
    var s = String(text || "")
    var depth = 0
    var start = -1
    var lastStart = -1
    var lastEnd = -1
    var inStr = false
    var esc = false
    for (var i = 0; i < s.length; ++i) {
        var ch = s.charAt(i)
        if (inStr) {
            if (esc) { esc = false; continue }
            if (ch === "\\") { esc = true; continue }
            if (ch === "\"") inStr = false
            continue
        }
        if (ch === "\"") { inStr = true; continue }
        if (ch === "{") {
            if (depth === 0) start = i
            depth++
        } else if (ch === "}") {
            if (depth > 0) {
                depth--
                if (depth === 0 && start >= 0) {
                    lastStart = start
                    lastEnd = i + 1
                }
            }
        }
    }
    if (lastStart >= 0)
        return s.substring(lastStart, lastEnd)
    return ""
}

// Tolerant parser for `intel_gpu_top -J` JSON snapshots (tool is optional).
function parseIntelGpuTop(text) {
    var chunk = _lastJsonObject(text)
    if (!chunk)
        return null
    var obj = null
    try {
        obj = JSON.parse(chunk)
    } catch (e) {
        return null
    }
    if (!obj || typeof obj !== "object")
        return null
    var res = { usage: null, frequencyMhz: null, engines: {} }
    if (obj.frequency && typeof obj.frequency === "object") {
        var freq = obj.frequency.actual
        if (freq === undefined || freq === null)
            freq = obj.frequency.requested
        var fnum = Number(freq)
        if (isFinite(fnum) && fnum > 0) {
            if (fnum > 100000)
                fnum = fnum / 1000
            res.frequencyMhz = fnum
        }
    }
    var engines = obj.engines || obj.Engines || null
    var maxBusy = -1
    if (engines && typeof engines === "object") {
        for (var key in engines) {
            if (!Object.prototype.hasOwnProperty.call(engines, key))
                continue
            var e = engines[key]
            if (!e || typeof e !== "object")
                continue
            var b = e.busy
            if (b === undefined || b === null)
                b = e.Busy
            if (b === undefined || b === null)
                b = e.busy_percent
            var bn = Number(b)
            if (isFinite(bn)) {
                res.engines[key] = bn
                if (bn > maxBusy) maxBusy = bn
            }
        }
    }
    if (maxBusy >= 0)
        res.usage = clamp(maxBusy / 100, 0, 1)
    else if (obj.busy !== undefined) {
        var ob = Number(obj.busy)
        if (isFinite(ob))
            res.usage = clamp(ob / 100, 0, 1)
    }
    return res
}

// ---------------------------------------------------------------------------
// Sysfs discovery
// ---------------------------------------------------------------------------

var VENDOR_MAP = {
    "0x10de": "nvidia",
    "0x1002": "amd",
    "0x1022": "amd",
    "0x8086": "intel"
}

function vendorFromId(id) {
    var s = String(id || "").trim().toLowerCase()
    return VENDOR_MAP[s] || "unknown"
}

function vendorLabel(vendor) {
    if (vendor === "nvidia") return "NVIDIA"
    if (vendor === "amd") return "AMD"
    if (vendor === "intel") return "Intel"
    return "GPU"
}

function parseSysfsNumber(text) {
    var m = String(text || "").match(/-?\d+(?:\.\d+)?/)
    return m ? parseFloat(m[0]) : NaN
}

function parseNumberOrNull(text) {
    var n = parseSysfsNumber(text)
    return isNaN(n) ? null : n
}

function parseCpulist(text) {
    var out = []
    var s = String(text || "").trim()
    if (!s)
        return out
    var parts = s.split(",")
    for (var i = 0; i < parts.length; ++i) {
        var part = parts[i].trim()
        if (!part)
            continue
        var dash = part.indexOf("-")
        if (dash > 0) {
            var a = parseInt(part.substring(0, dash), 10)
            var b = parseInt(part.substring(dash + 1), 10)
            if (isNaN(a) || isNaN(b) || b < a || b - a > 65536)
                continue
            for (var c = a; c <= b; ++c)
                out.push(c)
        } else {
            var n = parseInt(part, 10)
            if (!isNaN(n))
                out.push(n)
        }
    }
    return out
}

function parseSizeBytes(text) {
    var s = String(text || "").trim()
    if (!s)
        return 0
    var m = s.match(/^(\d+(?:\.\d+)?)\s*([KMGTPE]?)(?:i?B)?$/i)
    if (!m)
        return 0
    var v = parseFloat(m[1])
    if (isNaN(v))
        return 0
    var units = { "": 1, "K": 1024, "M": 1048576, "G": 1073741824, "T": 1099511627776, "P": 1125899906842624, "E": 1152921504606846976 }
    var u = String(m[2] || "").toUpperCase()
    return v * (units[u] || 1)
}

function parsePcieGeneration(speedText) {
    var s = String(speedText || "").toLowerCase()
    var m = s.match(/(\d+(?:\.\d+)?)\s*gt\/s/)
    if (!m)
        return null
    var v = parseFloat(m[1])
    if (isNaN(v))
        return null
    if (v >= 64) return 6
    if (v >= 32) return 5
    if (v >= 16) return 4
    if (v >= 8) return 3
    if (v >= 5) return 2
    if (v >= 2.5) return 1
    return null
}

function extractGpuArchitecture(model) {
    var s = String(model || "").trim()
    if (!s)
        return ""
    var bracket = s.indexOf("[")
    if (bracket > 0) {
        var prefix = s.substring(0, bracket).trim()
        if (prefix.length > 0 && prefix.length <= 40)
            return prefix
    }
    return ""
}

function cleanVendorLabel(vendorId, vendor) {
    if (vendor === "nvidia") return "NVIDIA"
    if (vendor === "amd") return "AMD"
    if (vendor === "intel") return "Intel"
    var id = String(vendorId || "").toLowerCase()
    if (id === "0x10de") return "NVIDIA"
    if (id === "0x1002" || id === "0x1022") return "AMD"
    if (id === "0x8086") return "Intel"
    if (id === "0x13b5") return "ARM"
    if (id === "0x5143") return "Qualcomm"
    return "Other"
}

function _floatOrNull(text) {
    var n = parseSysfsNumber(text)
    return isNaN(n) ? null : n
}

// One-shot shell discovery. It only enumerates sysfs/proc metadata once per
// activation; periodic reads are done by FileView pools, not by this process.
function discoveryScript() {
    return [
        'pagesize=$(getconf PAGESIZE 2>/dev/null || echo 4096)',
        'printf "PAGESIZE\\t%s\\n" "$pagesize"',
        'clktck=$(getconf CLK_TCK 2>/dev/null || echo 100)',
        'printf "CLKTCK\\t%s\\n" "$clktck"',
        'VAL=""',
        'readfile() { VAL=""; [ -r "$1" ] || return 1; IFS= read -r VAL < "$1" 2>/dev/null || true; return 0; }',
        'arch=$(uname -m 2>/dev/null)',
        'printf "ARCH\\t%s\\n" "$arch"',
        'cpucount=0',
        'while IFS= read -r line || [ -n "$line" ]; do case "$line" in processor*) cpucount=$((cpucount+1));; esac; done < /proc/cpuinfo',
        'printf "CPUCOUNT\\t%s\\n" "$cpucount"',
        'if command -v lscpu >/dev/null 2>&1; then',
        '  LC_ALL=C lscpu 2>/dev/null | while IFS= read -r line; do',
        '    case "$line" in',
        '      Architecture:*|"Vendor ID":*|"Model name":*|"CPU family":*|Model:*|Stepping:*|"Thread(s) per core":*|"Core(s) per socket":*|"Socket(s)":*|"NUMA node(s)":*|Virtualization:*|"L1d cache":*|"L1i cache":*|"L2 cache":*|"L3 cache":*|Flags:*)',
        '        key=${line%%:*}; val=${line#*:}; val=${val# }; printf "LSCPU\\t%s\\t%s\\n" "$key" "$val" ;;',
        '    esac',
        '  done',
        'fi',
        'cpufreq=""',
        'for f in /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_cur_freq /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq /sys/devices/system/cpu/cpufreq/policy0/cpuinfo_cur_freq; do',
        '  if [ -r "$f" ]; then cpufreq="$f"; break; fi',
        'done',
        '[ -n "$cpufreq" ] && printf "CPUFREQ_PRIMARY\\t%s\\n" "$cpufreq"',
        'seenpkg=""',
        'for cdir in /sys/devices/system/cpu/cpu[0-9]*; do',
        '  [ -d "$cdir" ] || continue',
        '  c=${cdir##*/cpu}',
        '  case "$c" in *[!0-9]*) continue ;; esac',
        '  t="$cdir/topology"',
        '  pkg=""; readfile "$t/physical_package_id" && pkg="$VAL"',
        '  core=""; readfile "$t/core_id" && core="$VAL"',
        '  die=""; readfile "$t/die_id" && die="$VAL"',
        '  cluster=""; readfile "$t/cluster_id" && cluster="$VAL"',
        '  sib=""; readfile "$t/thread_siblings_list" && sib="$VAL"',
        '  corecpus=""; readfile "$t/core_cpus_list" && corecpus="$VAL"',
        '  ctype=""; readfile "$t/core_type" && ctype="$VAL"',
        '  cap=""; readfile "$cdir/cpu_capacity" && cap="$VAL"',
        '  online="1"; [ -r "$cdir/online" ] && { readfile "$cdir/online" && online="$VAL"; }',
        '  printf "CPUTOPO\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$c" "$pkg" "$core" "$die" "$cluster" "$sib" "$corecpus" "$ctype" "$cap" "$online"',
        '  for idx in "$cdir"/cache/index*; do',
        '    [ -d "$idx" ] || continue',
        '    lvl=""; readfile "$idx/level" && lvl="$VAL"',
        '    typ=""; readfile "$idx/type" && typ="$VAL"',
        '    sz=""; readfile "$idx/size" && sz="$VAL"',
        '    shr=""; readfile "$idx/shared_cpu_list" && shr="$VAL"',
        '    cid=""; readfile "$idx/id" && cid="$VAL"',
        '    printf "CPUCACHE\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$c" "$pkg" "$lvl" "$typ" "$sz" "$shr" "$cid"',
        '  done',
        '  for kind in core_throttle_count core_throttle_total_time_ms; do',
        '    f="$cdir/thermal_throttle/$kind"',
        '    if [ -r "$f" ]; then readfile "$f"; printf "THROTTLE\\t%s\\tcore\\t%s\\t%s\\n" "$c" "$kind" "$VAL"; fi',
        '  done',
        '  case " $seenpkg " in',
        '    *" $pkg "*) ;;',
        '    *) seenpkg="$seenpkg $pkg"',
        '       for kind in package_throttle_count package_throttle_total_time_ms; do',
        '         f="$cdir/thermal_throttle/$kind"',
        '         if [ -r "$f" ]; then readfile "$f"; printf "THROTTLE\\t%s\\tpackage\\t%s\\t%s\\n" "$c" "$kind" "$VAL"; fi',
        '       done ;;',
        '  esac',
        'done',
        'polseen=""',
        'for pdir in /sys/devices/system/cpu/cpufreq/policy*; do',
        '  [ -d "$pdir" ] || continue',
        '  pid=${pdir##*/policy}',
        '  cpus=""; readfile "$pdir/related_cpus" && cpus="$VAL"',
        '  [ -n "$cpus" ] || { readfile "$pdir/affected_cpus" && cpus="$VAL"; }',
        '  [ -n "$cpus" ] || cpus="$pid"',
        '  curpath=""',
        '  for src in "$pdir/scaling_cur_freq" "$pdir/cpuinfo_cur_freq"; do',
        '    [ -r "$src" ] || continue',
        '    curpath=$(readlink -f "$src" 2>/dev/null || printf "%s" "$src")',
        '    break',
        '  done',
        '  cur=""; if [ -n "$curpath" ] && [ -r "$curpath" ]; then readfile "$curpath" && cur="$VAL"; fi',
        '  min=""; readfile "$pdir/cpuinfo_min_freq" && min="$VAL"',
        '  max=""; readfile "$pdir/cpuinfo_max_freq" && max="$VAL"',
        '  base=""; readfile "$pdir/base_frequency" && base="$VAL"',
        '  smin=""; readfile "$pdir/scaling_min_freq" && smin="$VAL"',
        '  smax=""; readfile "$pdir/scaling_max_freq" && smax="$VAL"',
        '  gov=""; readfile "$pdir/scaling_governor" && gov="$VAL"',
        '  drv=""; readfile "$pdir/scaling_driver" && drv="$VAL"',
        '  govs=""; readfile "$pdir/scaling_available_governors" && govs="$VAL"',
        '  epp=""; readfile "$pdir/energy_performance_preference" && epp="$VAL"',
        '  eppavail=""; readfile "$pdir/energy_performance_available_preferences" && eppavail="$VAL"',
        '  printf "CPUPOLICY\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$pid" "$cpus" "$curpath" "$cur" "$min" "$max" "$base" "$smin" "$smax" "$gov" "$drv" "$govs" "$epp" "$eppavail"',
        '  polseen=1',
        'done',
        'if [ -z "$polseen" ]; then',
        '  for cdir in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do',
        '    [ -d "$cdir" ] || continue',
        '    c=${cdir%/cpufreq}; c=${c##*/cpu}',
        '    curpath=""',
        '    for src in "$cdir/scaling_cur_freq" "$cdir/cpuinfo_cur_freq"; do',
        '      [ -r "$src" ] || continue',
        '      curpath=$(readlink -f "$src" 2>/dev/null || printf "%s" "$src")',
        '      break',
        '    done',
        '    cur=""; if [ -n "$curpath" ] && [ -r "$curpath" ]; then readfile "$curpath" && cur="$VAL"; fi',
        '    min=""; readfile "$cdir/cpuinfo_min_freq" && min="$VAL"',
        '    max=""; readfile "$cdir/cpuinfo_max_freq" && max="$VAL"',
        '    base=""; readfile "$cdir/base_frequency" && base="$VAL"',
        '    smin=""; readfile "$cdir/scaling_min_freq" && smin="$VAL"',
        '    smax=""; readfile "$cdir/scaling_max_freq" && smax="$VAL"',
        '    gov=""; readfile "$cdir/scaling_governor" && gov="$VAL"',
        '    drv=""; readfile "$cdir/scaling_driver" && drv="$VAL"',
        '    govs=""; readfile "$cdir/scaling_available_governors" && govs="$VAL"',
        '    epp=""; readfile "$cdir/energy_performance_preference" && epp="$VAL"',
        '    eppavail=""; readfile "$cdir/energy_performance_available_preferences" && eppavail="$VAL"',
        '    printf "CPUPOLICY\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "cpu$c" "$c" "$curpath" "$cur" "$min" "$max" "$base" "$smin" "$smax" "$gov" "$drv" "$govs" "$epp" "$eppavail"',
        '  done',
        'fi',
        'for pair in "/sys/devices/cpu_core/cpus:P" "/sys/bus/event_source/devices/cpu_core/cpus:P" "/sys/devices/cpu_atom/cpus:E" "/sys/bus/event_source/devices/cpu_atom/cpus:E"; do',
        '  f=${pair%%:*}; k=${pair##*:}',
        '  if [ -r "$f" ]; then readfile "$f"; [ -n "$VAL" ] && printf "HYBRID\\t%s\\t%s\\n" "$k" "$VAL"; fi',
        'done',
        'for pair in "/sys/devices/system/cpu/cpufreq/boost:cpufreq_boost" "/sys/devices/system/cpu/intel_pstate/no_turbo:intel_no_turbo" "/sys/devices/system/cpu/intel_pstate/status:intel_status" "/sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost:hwp_dynamic_boost" "/sys/devices/system/cpu/intel_pstate/max_perf_pct:max_perf_pct" "/sys/devices/system/cpu/intel_pstate/min_perf_pct:min_perf_pct" "/sys/devices/system/cpu/intel_pstate/turbo_pct:turbo_pct" "/sys/devices/system/cpu/amd_pstate/status:amd_pstate_status"; do',
        '  f=${pair%%:*}; k=${pair##*:}',
        '  if [ -r "$f" ]; then readfile "$f"; printf "CPUBOOST\\t%s\\t%s\\n" "$k" "$VAL"; fi',
        'done',
        'for n in /sys/devices/system/node/node*; do',
        '  if [ -r "$n/cpulist" ]; then readfile "$n/cpulist"; printf "NUMA\\t%s\\t%s\\n" "${n##*node}" "$VAL"; fi',
        'done',
        'for pc in /sys/class/powercap/*; do',
        '  [ -e "$pc" ] || continue',
        '  [ -r "$pc/name" ] || continue',
        '  readfile "$pc/name" || continue',
        '  name="$VAL"; [ -n "$name" ] || continue',
        '  ep=$(readlink -f "$pc/energy_uj" 2>/dev/null || printf "%s" "$pc/energy_uj")',
        '  readable=0; [ -r "$pc/energy_uj" ] && readable=1',
        '  mx=""; readfile "$pc/max_energy_range_uj" && mx="$VAL"',
        '  pl=""; readfile "$pc/constraint_0_power_limit_uw" && pl="$VAL"',
        '  pm=""; readfile "$pc/constraint_0_max_power_uw" && pm="$VAL"',
        '  cn=""; readfile "$pc/constraint_0_name" && cn="$VAL"',
        '  printf "RAPL\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "${pc##*/}" "$name" "$ep" "$readable" "$mx" "$pl" "$pm" "$cn"',
        'done',
        'for card in /sys/class/drm/card*; do',
        '  [ -e "$card/device" ] || continue',
        '  c=${card##*/}',
        '  cnum=${c#card}',
        '  [ "$cnum" = "$c" ] && continue',
        '  case "$cnum" in ""|*[!0-9]*) continue ;; esac',
        '  devdir=$(readlink -f "$card/device" 2>/dev/null)',
        '  vendor=""; readfile "$card/device/vendor" && vendor="$VAL"',
        '  device=""; readfile "$card/device/device" && device="$VAL"',
        '  cls=""; readfile "$card/device/class" && cls="$VAL"',
        '  revision=""; readfile "$card/device/revision" && revision="$VAL"',
        '  subsys_vendor=""; readfile "$card/device/subsystem_vendor" && subsys_vendor="$VAL"',
        '  subsys_device=""; readfile "$card/device/subsystem_device" && subsys_device="$VAL"',
        '  drvpath=$(readlink -f "$card/device/driver" 2>/dev/null); drv=${drvpath##*/}; [ "$drv" = "." ] && drv=""',
        '  bdf=${devdir##*/}',
        '  model=""',
        '  if command -v lspci >/dev/null 2>&1 && [ -n "$bdf" ]; then',
        '    model=$(lspci -s "$bdf" -mm 2>/dev/null | head -n 1 | cut -d "\\"" -f 6)',
        '  fi',
        '  printf "GPU\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$c" "$vendor" "$device" "$drv" "$bdf" "$devdir" "$model"',
        '  printf "GPUINFO\\t%s\\tpci_class\\t%s\\n" "$c" "$cls"',
        '  printf "GPUINFO\\t%s\\trevision\\t%s\\n" "$c" "$revision"',
        '  printf "GPUINFO\\t%s\\tsubsystem_vendor\\t%s\\n" "$c" "$subsys_vendor"',
        '  printf "GPUINFO\\t%s\\tsubsystem_device\\t%s\\n" "$c" "$subsys_device"',
        '  bv=""; readfile "$card/device/boot_vga" && bv="$VAL"',
        '  printf "GPUINFO\\t%s\\tboot_vga\\t%s\\n" "$c" "$bv"',
        '  nn=""; readfile "$card/device/numa_node" && nn="$VAL"',
        '  printf "GPUINFO\\t%s\\tnuma_node\\t%s\\n" "$c" "$nn"',
        '  ls=""; readfile "$card/device/current_link_speed" && ls="$VAL"',
        '  lw=""; readfile "$card/device/current_link_width" && lw="$VAL"',
        '  mls=""; readfile "$card/device/max_link_speed" && mls="$VAL"',
        '  mlw=""; readfile "$card/device/max_link_width" && mlw="$VAL"',
        '  printf "GPUINFO\\t%s\\tlink_speed\\t%s\\n" "$c" "$ls"',
        '  printf "GPUINFO\\t%s\\tlink_width\\t%s\\n" "$c" "$lw"',
        '  printf "GPUINFO\\t%s\\tmax_link_speed\\t%s\\n" "$c" "$mls"',
        '  printf "GPUINFO\\t%s\\tmax_link_width\\t%s\\n" "$c" "$mlw"',
        '  rs=""; readfile "$card/device/power/runtime_status" && rs="$VAL"',
        '  ps=""; readfile "$card/device/power_state" && ps="$VAL"',
        '  printf "GPUINFO\\t%s\\truntime_status\\t%s\\n" "$c" "$rs"',
        '  printf "GPUINFO\\t%s\\tpower_state\\t%s\\n" "$c" "$ps"',
        '  modver=""; [ -n "$drv" ] && readfile "/sys/module/$drv/version" && modver="$VAL"',
        '  [ -n "$modver" ] && printf "GPUINFO\\t%s\\tdriver_version\\t%s\\n" "$c" "$modver"',
        '  vv=""; readfile "$card/device/mem_info_vram_vendor" && vv="$VAL"',
        '  [ -n "$vv" ] && printf "GPUINFO\\t%s\\tvram_vendor\\t%s\\n" "$c" "$vv"',
        '  for key in gpu_busy_percent mem_busy_percent mem_info_vram_used mem_info_vram_total mem_info_gtt_used mem_info_gtt_total; do',
        '    f="$card/device/$key"; [ -r "$f" ] && printf "GPUPATH\\t%s\\t%s\\t%s\\n" "$c" "$key" "$f"',
        '  done',
        '  [ -r "$card/device/pp_dpm_sclk" ] && printf "GPUPATH\\t%s\\tsclk\\t%s\\n" "$c" "$card/device/pp_dpm_sclk"',
        '  [ -r "$card/device/pp_dpm_mclk" ] && printf "GPUPATH\\t%s\\tmclk\\t%s\\n" "$c" "$card/device/pp_dpm_mclk"',
        '  for f in "$card/device"/hwmon/hwmon*/fan*_input; do',
        '    [ -r "$f" ] || continue',
        '    printf "GPUPATH\\t%s\\tfan\\t%s\\n" "$c" "$f"; break',
        '  done',
        '  freqfound=""',
        '  for f in "$card/gt_cur_freq_mhz" "$card/gt_act_freq_mhz" "$card/device/gt_cur_freq_mhz" "$card/device/gt_act_freq_mhz" "$card/device/drm/$c/gt_cur_freq_mhz" "$card/device/drm/$c/gt_act_freq_mhz" "$card/device/gt/gt0/rps_cur_freq_mhz" "$card/device/gt/gt0/rps_act_freq_mhz" "$card/device/tile0/gt0/freq0/cur_freq" "$card/device/tile0/gt0/freq0/act_freq"; do',
        '    [ -r "$f" ] || continue',
        '    printf "GPUPATH\\t%s\\tfreq\\t%s\\n" "$c" "$f"; freqfound=1; break',
        '  done',
        '  if [ -z "$freqfound" ]; then',
        '    for f in "$card/device"/hwmon/hwmon*/freq1_input "$card/device"/hwmon/hwmon*/freq*_input; do',
        '      [ -r "$f" ] || continue',
        '      printf "GPUPATH\\t%s\\tfreq\\t%s\\n" "$c" "$f"; break',
        '    done',
        '  fi',
        '  v=""',
        '  for f in "$card/gt_max_freq_mhz" "$card/device/gt_max_freq_mhz" "$card/device/drm/$c/gt_max_freq_mhz" "$card/device/gt/gt0/rps_max_freq_mhz"; do [ -r "$f" ] && { readfile "$f"; v="$VAL"; break; }; done',
        '  [ -n "$v" ] && printf "GPUMETA\\t%s\\tfreq_max\\t%s\\n" "$c" "$v"',
        '  v=""',
        '  for f in "$card/gt_min_freq_mhz" "$card/device/gt_min_freq_mhz" "$card/device/drm/$c/gt_min_freq_mhz" "$card/device/gt/gt0/rps_min_freq_mhz"; do [ -r "$f" ] && { readfile "$f"; v="$VAL"; break; }; done',
        '  [ -n "$v" ] && printf "GPUMETA\\t%s\\tfreq_min\\t%s\\n" "$c" "$v"',
        '  v=""',
        '  for f in "$card/gt_boost_freq_mhz" "$card/device/gt_boost_freq_mhz" "$card/device/drm/$c/gt_boost_freq_mhz" "$card/device/gt/gt0/rps_boost_freq_mhz"; do [ -r "$f" ] && { readfile "$f"; v="$VAL"; break; }; done',
        '  [ -n "$v" ] && printf "GPUMETA\\t%s\\tfreq_boost\\t%s\\n" "$c" "$v"',
        'done',
        'for dev in /sys/bus/pci/devices/*; do',
        '  [ -r "$dev/class" ] || continue',
        '  readfile "$dev/class" || continue',
        '  cls="$VAL"',
        '  case "$cls" in 0x03*) ;; *) continue ;; esac',
        '  hascard=""',
        '  for d in "$dev"/drm/card*; do [ -e "$d" ] && { hascard=1; break; }; done',
        '  [ -n "$hascard" ] && continue',
        '  readfile "$dev/vendor" || continue',
        '  vendor="$VAL"',
        '  case "$vendor" in 0x10de|0x1002|0x1022|0x8086) ;; *) continue ;; esac',
        '  readfile "$dev/device" || continue',
        '  device="$VAL"',
        '  drvpath=$(readlink -f "$dev/driver" 2>/dev/null); drv=${drvpath##*/}; [ "$drv" = "." ] && drv=""',
        '  bdf=${dev##*/}',
        '  model=""',
        '  if command -v lspci >/dev/null 2>&1; then model=$(lspci -s "$bdf" -mm 2>/dev/null | head -n 1 | cut -d "\\"" -f 6); fi',
        '  c="pci-$bdf"',
        '  printf "GPU\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$c" "$vendor" "$device" "$drv" "$bdf" "$dev" "$model"',
        '  printf "GPUINFO\\t%s\\tpci_class\\t%s\\n" "$c" "$cls"',
        '  bv=""; readfile "$dev/boot_vga" && bv="$VAL"',
        '  ls=""; readfile "$dev/current_link_speed" && ls="$VAL"',
        '  lw=""; readfile "$dev/current_link_width" && lw="$VAL"',
        '  mls=""; readfile "$dev/max_link_speed" && mls="$VAL"',
        '  mlw=""; readfile "$dev/max_link_width" && mlw="$VAL"',
        '  printf "GPUINFO\\t%s\\tboot_vga\\t%s\\n" "$c" "$bv"',
        '  printf "GPUINFO\\t%s\\tlink_speed\\t%s\\n" "$c" "$ls"',
        '  printf "GPUINFO\\t%s\\tlink_width\\t%s\\n" "$c" "$lw"',
        '  printf "GPUINFO\\t%s\\tmax_link_speed\\t%s\\n" "$c" "$mls"',
        '  printf "GPUINFO\\t%s\\tmax_link_width\\t%s\\n" "$c" "$mlw"',
        'done',
        'if [ -e /proc/driver/nvidia/version ] || [ -d /sys/module/nvidia ]; then printf "NVIDIA_KERNEL\\t1\\n"; fi',
        'if [ -r /proc/driver/nvidia/version ]; then readfile /proc/driver/nvidia/version; printf "NVIDIA_VERSION\\t%s\\n" "$VAL"; fi',
        'for info in /proc/driver/nvidia/gpus/*/information; do',
        '  [ -r "$info" ] || continue',
        '  bus=${info%/information}; bus=${bus##*/}',
        '  model=$(sed -n "s/^Model:[[:space:]]*//p" "$info" 2>/dev/null | head -n 1)',
        '  uuid=$(sed -n "s/^GPU UUID:[[:space:]]*//p" "$info" 2>/dev/null | head -n 1)',
        '  vbios=$(sed -n "s/^Video BIOS:[[:space:]]*//p" "$info" 2>/dev/null | head -n 1)',
        '  fw=$(sed -n "s/^GPU Firmware:[[:space:]]*//p" "$info" 2>/dev/null | head -n 1)',
        '  printf "NVIDIA_INFO\\t%s\\tmodel\\t%s\\n" "$bus" "$model"',
        '  printf "NVIDIA_INFO\\t%s\\tuuid\\t%s\\n" "$bus" "$uuid"',
        '  printf "NVIDIA_INFO\\t%s\\tvbios\\t%s\\n" "$bus" "$vbios"',
        '  printf "NVIDIA_INFO\\t%s\\tfirmware\\t%s\\n" "$bus" "$fw"',
        'done',
        'for icd in /usr/share/vulkan/icd.d/*.json /etc/vulkan/icd.d/*.json; do',
        '  [ -r "$icd" ] && printf "VULKAN_ICD\\t%s\\n" "${icd##*/}"',
        'done',
        'for tool in intel_gpu_top rocm-smi nvidia-smi sensors lscpu; do',
        '  command -v "$tool" >/dev/null 2>&1 && printf "TOOL\\t%s\\t1\\n" "$tool"',
        'done',
        'for h in /sys/class/hwmon/hwmon*; do',
        '  [ -d "$h" ] || continue',
        '  hid=${h##*/}',
        '  name=""; readfile "$h/name" && name="$VAL"',
        '  hdev=$(readlink -f "$h/device" 2>/dev/null)',
        '  printf "HWMON\\t%s\\t%s\\t%s\\n" "$hid" "$name" "$hdev"',
        '  for f in "$h"/temp*_input; do',
        '    [ -r "$f" ] || continue',
        '    base=${f%_input}; bl=${base##*/}',
        '    label=""; readfile "${base}_label" && label="$VAL"',
        '    crit=""; readfile "${base}_crit" && crit="$VAL"',
        '    [ -n "$crit" ] || { readfile "${base}_max" && crit="$VAL"; }',
        '    printf "TEMP\\t%s\\t%s\\t%s\\t%s\\n" "$hid" "$label" "$f" "$crit"',
        '  done',
        '  for f in "$h"/power*_average "$h"/power*_input; do',
        '    [ -r "$f" ] || continue',
        '    printf "POWER\\t%s\\t%s\\t%s\\n" "$hid" "${f##*/}" "$f"',
        '  done',
        '  for f in "$h"/fan*_input; do',
        '    [ -r "$f" ] || continue',
        '    printf "FAN\\t%s\\t%s\\t%s\\n" "$hid" "${f##*/}" "$f"',
        '  done',
        '  for f in "$h"/in*_input; do',
        '    [ -r "$f" ] || continue',
        '    printf "IN\\t%s\\t%s\\t%s\\n" "$hid" "${f##*/}" "$f"',
        '  done',
        'done',
        'for z in /sys/class/thermal/thermal_zone*; do',
        '  [ -r "$z/temp" ] || continue',
        '  crit=""',
        '  for tp in "$z"/trip_point_*_temp; do',
        '    [ -r "$tp" ] || continue',
        '    bt=${tp%_temp}; bt=${bt##*/}',
        '    tpdir=${tp%/*}',
        '    readfile "$tpdir/${bt}_type" || continue',
        '    if [ "$VAL" = "critical" ]; then readfile "$tp" && crit="$VAL"; break; fi',
        '  done',
        '  type=""; readfile "$z/type" && type="$VAL"',
        '  printf "THERMAL\\t%s\\t%s\\t%s\\t%s\\n" "${z##*/}" "$type" "$z/temp" "$crit"',
        'done',
        'for b in /sys/block/*; do',
        '  [ -d "$b" ] || continue',
        '  n=${b##*/}',
        '  case "$n" in loop*|ram*|fd*|sr*) continue ;; esac',
        '  bdev=$(readlink -f "$b/device" 2>/dev/null)',
        '  model=""',
        '  readfile "$b/device/model" && model="$VAL"',
        '  [ -z "$model" ] && readfile "$b/device/name" && model="$VAL"',
        '  sectors=""; readfile "$b/size" && sectors="$VAL"',
        '  rot=""; readfile "$b/queue/rotational" && rot="$VAL"',
        '  temp=""',
        '  for tf in "$b"/device/hwmon*/temp1_input "$b"/hwmon*/temp1_input; do',
        '    [ -r "$tf" ] && { temp="$tf"; break; }',
        '  done',
        '  case "$n" in',
        '    zram*)',
        '      printf "AUXBLOCK\\t%s\\tzram\\t%s\\t\\n" "$n" "$sectors"',
        '      ;;',
        '    dm-*|md*|nbd*|rbd*)',
        '      printf "AUXBLOCK\\t%s\\tvirtual\\t%s\\t%s\\n" "$n" "$sectors" "$model"',
        '      ;;',
        '    *)',
        '      if [ -n "$bdev" ] && [ -e "$b/device" ]; then',
        '        printf "BLOCK\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$n" "$model" "$sectors" "$rot" "$bdev" "$temp"',
        '        for part in "$b/$n"*; do',
        '          [ -d "$part" ] || continue',
        '          [ -r "$part/partition" ] || continue',
        '          readfile "$part/size" || continue',
        '          printf "PART\\t%s\\t%s\\t%s\\n" "$n" "${part##*/}" "$VAL"',
        '        done',
        '      else',
        '        printf "AUXBLOCK\\t%s\\tvirtual\\t%s\\t%s\\n" "$n" "$sectors" "$model"',
        '      fi',
        '      ;;',
        '  esac',
        'done',
        'exit 0'
    ].join("\n")
}
function _roleSensorPriority(name) {
    var n = String(name || "").toLowerCase()
    if (n === "coretemp") return 1
    if (n === "k10temp" || n === "zenpower") return 2
    if (n === "cpu_thermal" || n === "soc_thermal") return 3
    return 99
}

function _thermalPriority(type) {
    var t = String(type || "").toLowerCase()
    if (t === "x86_pkg_temp") return 1
    if (t === "cpu_thermal" || t === "cpu-thermal") return 2
    if (t === "soc_thermal" || t === "soc-thermal") return 3
    if (t === "acpitz") return 10
    return 50
}

function _cpuSensorKind(hwmonName, label, source) {
    var lab = String(label || "").toLowerCase()
    var hw = String(hwmonName || "").toLowerCase()
    if (lab.indexOf("package") >= 0 || lab.indexOf("pkg") >= 0
            || lab === "tctl" || lab === "tdie" || hw === "x86_pkg_temp")
        return "package"
    if (lab.indexOf("tccd") >= 0 || lab.indexOf("ccd") >= 0)
        return "ccd"
    if (lab.indexOf("core") >= 0)
        return "core"
    if (lab.indexOf("soc") >= 0)
        return "soc"
    if (source === "thermal")
        return "package"
    return "other"
}

function _isCpuHwmon(name) {
    var n = String(name || "").toLowerCase()
    return _roleSensorPriority(n) < 99 || n === "cpu_thermal" || n === "soc_thermal"
}

function _trim(v) {
    return String(v === undefined || v === null ? "" : v).trim()
}

function makeGpuBase(cardId, vendor, device, driver, bdf, devdir, model) {
    var vend = vendorFromId(_trim(vendor))
    var drv = _trim(driver) || "unknown"
    var mdl = _trim(model)
    var name = mdl || (vendorLabel(vend) + " (" + drv + ")")
    return {
        id: _trim(cardId) || "gpu0",
        cardId: _trim(cardId) || "",
        vendor: vend,
        vendorId: _trim(vendor) || "",
        deviceId: _trim(device) || "",
        driver: drv,
        busId: _trim(bdf) || "",
        devPath: _trim(devdir) || "",
        name: name,
        pciModel: mdl,
        architecture: extractGpuArchitecture(mdl),
        source: vend,
        vendorLabel: cleanVendorLabel(_trim(vendor), vend),
        gpuType: "unknown",
        paths: {
            busy: "", memBusy: "", vramUsed: "", vramTotal: "",
            gttUsed: "", gttTotal: "", freq: "", sclk: "", mclk: "", fan: ""
        },
        tempPath: "",
        powerPath: "",
        fanPath: "",
        voltagePath: "",
        sharedMemory: false,
        gpuUsage: null,
        utilizationMemory: null,
        memoryBusy: null,
        vramUsedMiB: null,
        vramTotalMiB: null,
        vramFreeMiB: null,
        gttUsedMiB: null,
        gttTotalMiB: null,
        temperatureC: null,
        temperatureCritC: null,
        powerWatts: null,
        powerLimitW: null,
        powerMaxLimitW: null,
        powerMinLimitW: null,
        powerDefaultLimitW: null,
        voltageV: null,
        frequencyMhz: null,
        frequencyMinMhz: null,
        frequencyMaxMhz: null,
        frequencyBoostMhz: null,
        memoryFrequencyMhz: null,
        memoryFrequencyMaxMhz: null,
        fanRpm: null,
        fanPercent: null,
        driverVersion: "",
        pciClass: "",
        revision: "",
        subsystemVendorId: "",
        subsystemDeviceId: "",
        bootVga: false,
        numaNode: null,
        runtimeStatus: "",
        powerState: "",
        linkSpeed: "",
        linkWidth: null,
        maxLinkSpeed: "",
        maxLinkWidth: null,
        pcieGeneration: null,
        maxPcieGeneration: null,
        vramVendor: "",
        uuid: "",
        vbios: "",
        nvidiaIndex: -1,
        processes: [],
        apis: [],
        telemetryError: ""
    }
}

function parseDiscovery(text) {
    var lines = String(text || "").split("\n")
    var out = {
        pagesize: 4096,
        clkTck: 100,
        cpuCount: 0,
        cpuFreqPath: "",
        nvidiaKernel: false,
        gpus: [],
        blocks: [],
        auxBlocks: [],
        temps: [],
        powers: [],
        cpuTempPath: "",
        cpuTempLabel: "",
        arch: "",
        lscpu: {},
        cpuTopology: [],
        cpuCaches: [],
        cpuFreqPolicies: [],
        cpuFreqByCpu: {},
        cpuHybrid: { p: [], e: [] },
        cpuBoost: {},
        numaNodes: [],
        raplDomains: [],
        cpuThrottle: { packages: [], cores: {}, maxCoreCount: 0, totalCoreTimeMs: 0, available: false },
        vulkanIcds: [],
        tools: {},
        nvidiaVersion: "",
        nvidiaInfo: {},
        fans: [],
        ins: [],
        cpuVoltagePath: ""
    }
    var blockByName = {}
    var hwmons = {}
    var gpuByCard = {}
    var gpuInfoPending = {}
    var gpuMetaPending = {}
    var gpuFreqSet = {}
    var thermalLines = []
    var blockTempFallbacks = {}
    var cpuTopoByCpu = {}
    var cpuFreqRaw = {}
    var cacheSeen = {}
    var throttleCore = {}
    var throttlePkg = {}
    var hybridSeen = { p: {}, e: {} }
    var raplSeen = {}

    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i]
        if (!line)
            continue
        var p = line.split("\t")
        var tag = p[0]
        if (tag === "PAGESIZE") {
            var ps = parseInt(p[1], 10)
            if (ps > 0) out.pagesize = ps
        } else if (tag === "CLKTCK") {
            var clk = parseInt(p[1], 10)
            if (clk > 0) out.clkTck = clk
        } else if (tag === "CPUCOUNT") {
            out.cpuCount = parseInt(p[1], 10) || 0
        } else if (tag === "ARCH") {
            out.arch = _trim(p[1])
        } else if (tag === "LSCPU") {
            out.lscpu[_trim(p[1])] = _trim(p[2])
        } else if (tag === "CPUFREQ_PRIMARY") {
            out.cpuFreqPath = _trim(p[1])
        } else if (tag === "CPUPOLICY") {
            var pid = _trim(p[1])
            var pcpus = parseCpulist(p[2] || "")
            if (pcpus.length === 0) {
                var pnum = parseInt(String(pid).replace(/^cpu/, ""), 10)
                if (!isNaN(pnum)) pcpus.push(pnum)
            }
            for (var pci2 = 0; pci2 < pcpus.length; ++pci2) {
                var pfc = pcpus[pci2]
                if (!cpuFreqRaw[pfc]) cpuFreqRaw[pfc] = { cpu: pfc }
                var fw = cpuFreqRaw[pfc]
                fw.policyId = pid
                fw.related = p[2] || String(pfc)
                fw.cur_path = _trim(p[3])
                fw.cur = _trim(p[4])
                fw.min = _trim(p[5])
                fw.max = _trim(p[6])
                fw.base = _trim(p[7])
                fw.scaling_min = _trim(p[8])
                fw.scaling_max = _trim(p[9])
                fw.governor = _trim(p[10])
                fw.driver = _trim(p[11])
                fw.governors = _trim(p[12])
                fw.epp = _trim(p[13])
                fw.epp_available = _trim(p[14])
            }
        } else if (tag === "CPUFREQ") {
            if (p.length === 2) {
                out.cpuFreqPath = _trim(p[1])
            } else {
                var fcpu = parseInt(p[1], 10)
                if (!isNaN(fcpu)) {
                    if (!cpuFreqRaw[fcpu]) cpuFreqRaw[fcpu] = { cpu: fcpu }
                    cpuFreqRaw[fcpu][_trim(p[2])] = _trim(p[3])
                }
            }
        } else if (tag === "CPUTOPO") {
            var cpuId = parseInt(p[1], 10)
            if (isNaN(cpuId))
                continue
            var topo = {
                cpu: cpuId,
                packageId: parseNumberOrNull(p[2]),
                coreId: parseNumberOrNull(p[3]),
                dieId: parseNumberOrNull(p[4]),
                clusterId: parseNumberOrNull(p[5]),
                siblings: parseCpulist(p[6] || ""),
                coreCpus: parseCpulist(p[7] || ""),
                coreTypeRaw: String(p[8] || "").trim(),
                capacity: parseNumberOrNull(p[9]),
                online: p[10] !== "0"
            }
            if (topo.packageId === null) topo.packageId = 0
            if (topo.coreId === null) topo.coreId = cpuId
            if (topo.dieId === null) topo.dieId = 0
            out.cpuTopology.push(topo)
            cpuTopoByCpu[cpuId] = topo
        } else if (tag === "CPUCACHE") {
            var cc = parseInt(p[1], 10)
            var cpkg = parseNumberOrNull(p[2])
            if (cpkg === null) cpkg = 0
            var lvl = parseInt(p[3], 10) || 0
            var typ = _trim(p[4])
            var sz = parseSizeBytes(_trim(p[5]))
            var shared = _trim(p[6])
            var cacheId = _trim(p[7])
            var ckey = cpkg + "|" + lvl + "|" + typ + "|" + sz + "|" + shared + "|" + cacheId
            if (!cacheSeen[ckey]) {
                cacheSeen[ckey] = true
                out.cpuCaches.push({
                    cpu: cc, packageId: cpkg, level: lvl, type: typ,
                    sizeBytes: sz, sharedCpus: shared, id: cacheId
                })
            }
        } else if (tag === "HYBRID") {
            var hk = _trim(p[1]).toLowerCase() === "e" ? "e" : "p"
            var hcpus = parseCpulist(p[2] || "")
            for (var hci = 0; hci < hcpus.length; ++hci) {
                if (!hybridSeen[hk][hcpus[hci]]) {
                    hybridSeen[hk][hcpus[hci]] = true
                    out.cpuHybrid[hk].push(hcpus[hci])
                }
            }
        } else if (tag === "CPUBOOST") {
            out.cpuBoost[_trim(p[1])] = _trim(p[2])
        } else if (tag === "NUMA") {
            out.numaNodes.push({ node: parseInt(p[1], 10) || 0, cpus: parseCpulist(p[2] || "") })
        } else if (tag === "RAPL") {
            var ep = _trim(p[3])
            var rkey = ep || _trim(p[1])
            if (!raplSeen[rkey]) {
                raplSeen[rkey] = true
                var raplLimitRaw = parseNumberOrNull(p[6])
                var raplMaxRaw = parseNumberOrNull(p[7])
                out.raplDomains.push({
                    id: _trim(p[1]), name: _trim(p[2]), energyPath: ep,
                    readable: _trim(p[4]) === "1",
                    maxRangeUj: parseNumberOrNull(p[5]),
                    powerLimitW: raplLimitRaw !== null && raplLimitRaw > 0 ? raplLimitRaw / 1000000 : null,
                    maxPowerW: raplMaxRaw !== null && raplMaxRaw > 0 ? raplMaxRaw / 1000000 : null,
                    constraint: _trim(p[8]),
                    lastEnergyUj: null, lastAt: 0, watts: null
                })
            }
        } else if (tag === "THROTTLE") {
            var tcpu = parseInt(p[1], 10)
            var tkind = _trim(p[2]) || "core"
            var tname = _trim(p[3])
            var tval = parseNumberOrNull(p[4])
            if (tval === null)
                continue
            if (tkind === "package") {
                var tpkg = cpuTopoByCpu[tcpu] ? cpuTopoByCpu[tcpu].packageId : 0
                if (!throttlePkg[tpkg]) throttlePkg[tpkg] = { packageId: tpkg, cpu: tcpu, count: 0, totalTimeMs: 0 }
                if (tname === "package_throttle_count") throttlePkg[tpkg].count = tval
                if (tname === "package_throttle_total_time_ms") throttlePkg[tpkg].totalTimeMs = tval
            } else {
                if (!throttleCore[tcpu]) throttleCore[tcpu] = { cpu: tcpu, count: 0, totalTimeMs: 0 }
                if (tname === "core_throttle_count") throttleCore[tcpu].count = tval
                if (tname === "core_throttle_total_time_ms") throttleCore[tcpu].totalTimeMs = tval
            }
        } else if (tag === "NVIDIA_KERNEL") {
            out.nvidiaKernel = true
        } else if (tag === "NVIDIA_VERSION") {
            out.nvidiaVersion = _trim(p.slice(1).join("\t"))
        } else if (tag === "NVIDIA_INFO") {
            var nbus = normalizeBusId(p[1] || "")
            if (!out.nvidiaInfo[nbus]) out.nvidiaInfo[nbus] = {}
            out.nvidiaInfo[nbus][_trim(p[2])] = _trim(p.slice(3).join("\t"))
        } else if (tag === "VULKAN_ICD") {
            var icdName = _trim(p[1])
            if (icdName && out.vulkanIcds.indexOf(icdName) < 0)
                out.vulkanIcds.push(icdName)
        } else if (tag === "TOOL") {
            out.tools[_trim(p[1])] = _trim(p[2]) === "1"
        } else if (tag === "GPU") {
            var gpu = makeGpuBase(p[1], p[2], p[3], p[4], p[5], p[6], p[7] || "")
            out.gpus.push(gpu)
            gpuByCard[gpu.cardId] = gpu
        } else if (tag === "GPUINFO") {
            var giCard = _trim(p[1])
            if (!gpuInfoPending[giCard]) gpuInfoPending[giCard] = {}
            gpuInfoPending[giCard][_trim(p[2])] = _trim(p.slice(3).join("\t"))
        } else if (tag === "GPUMETA") {
            var gmCard = _trim(p[1])
            if (!gpuMetaPending[gmCard]) gpuMetaPending[gmCard] = {}
            gpuMetaPending[gmCard][_trim(p[2])] = parseNumberOrNull(p[3])
        } else if (tag === "GPUPATH") {
            var g = gpuByCard[p[1]]
            if (!g) continue
            var key = _trim(p[2])
            var path = _trim(p[3])
            if (key === "gpu_busy_percent") {
                g.paths.busy = path
            } else if (key === "mem_busy_percent") {
                g.paths.memBusy = path
            } else if (key === "mem_info_vram_used") {
                g.paths.vramUsed = path
            } else if (key === "mem_info_vram_total") {
                g.paths.vramTotal = path
            } else if (key === "mem_info_gtt_used") {
                g.paths.gttUsed = path
            } else if (key === "mem_info_gtt_total") {
                g.paths.gttTotal = path
            } else if (key === "sclk") {
                g.paths.sclk = path
            } else if (key === "mclk") {
                g.paths.mclk = path
            } else if (key === "fan") {
                g.paths.fan = path
                g.fanPath = path
            } else if (key === "freq") {
                if (!g.paths.freq && !gpuFreqSet[p[1]]) {
                    g.paths.freq = path
                    gpuFreqSet[p[1]] = true
                }
            } else if (!g.paths.freq && !gpuFreqSet[p[1]]) {
                g.paths.freq = path
                gpuFreqSet[p[1]] = true
            }
        } else if (tag === "HWMON") {
            hwmons[_trim(p[1])] = { id: _trim(p[1]), name: _trim(p[2]), dev: _trim(p[3]), temps: [], powers: [], ins: [] }
        } else if (tag === "TEMP" || tag === "POWER" || tag === "FAN" || tag === "IN") {
            var h = hwmons[_trim(p[1])]
            if (!h) continue
            if (tag === "TEMP") {
                var label = _trim(p[2]) || ("temp " + (h.temps.length + 1))
                var critRaw = _trim(p[4])
                var crit = parseMillidegreeC(critRaw)
                var cpuLike = _isCpuHwmon(h.name)
                var sensor = {
                    path: _trim(p[3]),
                    label: label,
                    hwmonName: h.name,
                    hwmonId: h.id,
                    hwmonDev: h.dev,
                    source: "hwmon",
                    value: null,
                    isCpu: false,
                    isCpuSensor: cpuLike,
                    sensorKind: cpuLike ? _cpuSensorKind(h.name, label, "hwmon") : "other",
                    critC: crit,
                    gpuId: "",
                    diskId: ""
                }
                h.temps.push(sensor)
                out.temps.push(sensor)
            } else if (tag === "POWER") {
                var pw = {
                    path: _trim(p[3]),
                    label: h.name + " " + (_trim(p[2]) || "power"),
                    hwmonName: h.name,
                    hwmonId: h.id,
                    hwmonDev: h.dev,
                    gpuId: "",
                    isCpu: _isCpuHwmon(h.name),
                    isCpuSensor: _isCpuHwmon(h.name),
                    value: null
                }
                h.powers.push(pw)
                out.powers.push(pw)
            } else if (tag === "FAN") {
                var fan = {
                    path: _trim(p[3]),
                    label: h.name + " " + (_trim(p[2]) || "fan"),
                    hwmonName: h.name,
                    hwmonId: h.id,
                    hwmonDev: h.dev,
                    value: null
                }
                out.fans.push(fan)
            } else if (tag === "IN") {
                var vin = {
                    path: _trim(p[3]),
                    label: h.name + " " + (_trim(p[2]) || "in"),
                    hwmonName: h.name,
                    hwmonId: h.id,
                    hwmonDev: h.dev,
                    isCpu: _isCpuHwmon(h.name),
                    gpuId: "",
                    value: null
                }
                h.ins.push(vin)
                out.ins.push(vin)
                if (vin.isCpu && !out.cpuVoltagePath)
                    out.cpuVoltagePath = vin.path
            }
        } else if (tag === "THERMAL") {
            thermalLines.push({
                zone: _trim(p[1]), type: _trim(p[2]), path: _trim(p[3]),
                crit: parseMillidegreeC(_trim(p[4]))
            })
        } else if (tag === "BLOCK") {
            var sectors = parseInt(p[3], 10) || 0
            var block = {
                name: p[1] || "",
                model: p[2] || p[1] || "",
                bytes: sectors * SECTOR_BYTES,
                rotational: p[4] === "1",
                devPath: p[5] || "",
                tempPath: "",
                readBps: 0,
                writeBps: 0,
                readIops: 0,
                writeIops: 0,
                busyPct: 0,
                temperatureC: null,
                partitions: []
            }
            out.blocks.push(block)
            blockByName[block.name] = block
            if (p[6])
                blockTempFallbacks[block.name] = p[6]
        } else if (tag === "PART") {
            var parentBlock = blockByName[p[1]]
            if (parentBlock) {
                var partSectors = parseInt(p[3], 10) || 0
                parentBlock.partitions.push({
                    name: p[2] || "",
                    bytes: partSectors * SECTOR_BYTES
                })
            }
        } else if (tag === "AUXBLOCK") {
            var auxSectors = parseInt(p[3], 10) || 0
            out.auxBlocks.push({
                name: p[1] || "",
                kind: p[2] || "virtual",
                bytes: auxSectors * SECTOR_BYTES,
                model: p[4] || "",
                readBps: 0,
                writeBps: 0,
                readIops: 0,
                writeIops: 0,
                busyPct: 0
            })
        }
    }

    // Thermal zones become extra temperature sensors.
    for (var t = 0; t < thermalLines.length; ++t) {
        var z = thermalLines[t]
        var zCpu = _thermalPriority(z.type) < 50
        var zoneSensor = {
            path: z.path,
            label: z.type || z.zone,
            hwmonName: "thermal_zone",
            hwmonId: z.zone,
            hwmonDev: "",
            source: "thermal",
            value: null,
            isCpu: false,
            isCpuSensor: zCpu,
            sensorKind: _cpuSensorKind("thermal_zone", z.type, "thermal"),
            critC: z.crit,
            gpuId: "",
            diskId: "",
            isThermalZone: true
        }
        out.temps.push(zoneSensor)
    }

    // Associate hwmon devices with GPUs and block devices.
    var hwmonByDev = {}
    for (var hid in hwmons) {
        if (!Object.prototype.hasOwnProperty.call(hwmons, hid))
            continue
        var hh = hwmons[hid]
        if (hh.dev) {
            if (!hwmonByDev[hh.dev])
                hwmonByDev[hh.dev] = []
            hwmonByDev[hh.dev].push(hh)
        }
    }

    function pickGpuTemp(hh) {
        if (!hh || !hh.temps.length)
            return null
        var best = hh.temps[0]
        for (var k = 0; k < hh.temps.length; ++k) {
            var lab = String(hh.temps[k].label || "").toLowerCase()
            if (lab.indexOf("edge") >= 0 || lab.indexOf("composite") >= 0)
                return hh.temps[k]
        }
        return best
    }

    function pickGpuPower(hh) {
        if (!hh || !hh.powers.length)
            return null
        for (var k = 0; k < hh.powers.length; ++k) {
            if (hh.powers[k].label.indexOf("average") >= 0)
                return hh.powers[k]
        }
        return hh.powers[0]
    }

    var nvidiaVerMatch = String(out.nvidiaVersion || "").match(/\b(\d+\.\d+(?:\.\d+)*)\b/)
    var nvidiaDriverVersion = nvidiaVerMatch ? nvidiaVerMatch[1] : ""

    for (var gi = 0; gi < out.gpus.length; ++gi) {
        var gpu = out.gpus[gi]
        var info = gpuInfoPending[gpu.cardId] || {}
        if (info.pci_class) gpu.pciClass = info.pci_class
        if (info.revision) gpu.revision = info.revision
        if (info.subsystem_vendor) gpu.subsystemVendorId = info.subsystem_vendor
        if (info.subsystem_device) gpu.subsystemDeviceId = info.subsystem_device
        gpu.bootVga = String(info.boot_vga || "") === "1"
        if (info.numa_node !== undefined) {
            var nn = parseInt(info.numa_node, 10)
            gpu.numaNode = isNaN(nn) ? null : nn
        }
        if (info.runtime_status) gpu.runtimeStatus = info.runtime_status
        if (info.power_state) gpu.powerState = info.power_state
        if (info.driver_version) gpu.driverVersion = info.driver_version
        if (info.vram_vendor) gpu.vramVendor = info.vram_vendor
        if (info.link_speed) gpu.linkSpeed = info.link_speed
        if (info.max_link_speed) gpu.maxLinkSpeed = info.max_link_speed
        var lw = parseInt(info.link_width, 10)
        gpu.linkWidth = isNaN(lw) ? null : lw
        var mlw = parseInt(info.max_link_width, 10)
        gpu.maxLinkWidth = isNaN(mlw) ? null : mlw
        gpu.pcieGeneration = parsePcieGeneration(info.link_speed)
        gpu.maxPcieGeneration = parsePcieGeneration(info.max_link_speed)

        var meta = gpuMetaPending[gpu.cardId] || {}
        if (meta.freq_min !== undefined) gpu.frequencyMinMhz = meta.freq_min
        if (meta.freq_max !== undefined) gpu.frequencyMaxMhz = meta.freq_max
        if (meta.freq_boost !== undefined) gpu.frequencyBoostMhz = meta.freq_boost

        var nbus = normalizeBusId(gpu.busId)
        var ninfo = out.nvidiaInfo[nbus]
        if (ninfo) {
            if (ninfo.model) gpu.name = ninfo.model
            if (ninfo.uuid) gpu.uuid = ninfo.uuid
            if (ninfo.vbios) gpu.vbios = ninfo.vbios
        }
        if (gpu.vendor === "nvidia" && !gpu.driverVersion)
            gpu.driverVersion = nvidiaDriverVersion

        var matched = gpu.devPath ? (hwmonByDev[gpu.devPath] || []) : []
        for (var mi = 0; mi < matched.length; ++mi) {
            var ts = pickGpuTemp(matched[mi])
            if (ts && !gpu.tempPath) {
                gpu.tempPath = ts.path
                gpu.temperatureCritC = ts.critC
                ts.gpuId = gpu.id
                ts.isCpuSensor = false
            }
            var ps = pickGpuPower(matched[mi])
            if (ps && !gpu.powerPath) {
                gpu.powerPath = ps.path
                ps.gpuId = gpu.id
                ps.isCpu = false
                ps.isCpuSensor = false
            }
            for (var vi2 = 0; vi2 < matched[mi].ins.length && !gpu.voltagePath; ++vi2) {
                var vs = matched[mi].ins[vi2]
                if (vs) {
                    gpu.voltagePath = vs.path
                    vs.gpuId = gpu.id
                    vs.isCpu = false
                    if (out.cpuVoltagePath === vs.path)
                        out.cpuVoltagePath = ""
                }
            }
        }
        if (!gpu.tempPath) {
            // Some drivers expose the sensor via thermal zone with matching type.
            var want = gpu.vendor === "amd" ? "amdgpu" : (gpu.vendor === "intel" ? "pch" : "")
            if (want) {
                for (var si = 0; si < out.temps.length; ++si) {
                    if (String(out.temps[si].label).toLowerCase().indexOf(want) >= 0) {
                        gpu.tempPath = out.temps[si].path
                        gpu.temperatureCritC = out.temps[si].critC
                        out.temps[si].gpuId = gpu.id
                        out.temps[si].isCpuSensor = false
                        break
                    }
                }
            }
        }
        gpu.sharedMemory = gpu.vendor !== "nvidia" && !gpu.paths.vramTotal
        if (gpu.vendor === "nvidia") {
            gpu.gpuType = "dedicated"
        } else if (!gpu.sharedMemory) {
            gpu.gpuType = "dedicated"
        } else if (gpu.driver === "i915" || gpu.driver === "xe"
                   || gpu.driver === "amdgpu" || gpu.driver === "radeon"
                   || gpu.driver === "nouveau") {
            gpu.gpuType = "integrated"
        } else {
            gpu.gpuType = "unknown"
        }

        var apis = []
        for (var vi = 0; vi < out.vulkanIcds.length; ++vi) {
            var icd = String(out.vulkanIcds[vi]).toLowerCase()
            var matchesVendor = (gpu.vendor === "nvidia" && icd.indexOf("nvidia") >= 0)
                    || (gpu.vendor === "intel" && icd.indexOf("intel") >= 0)
                    || (gpu.vendor === "amd" && (icd.indexOf("radeon") >= 0 || icd.indexOf("amd") >= 0))
            if (matchesVendor && apis.indexOf("Vulkan") < 0)
                apis.push("Vulkan")
        }
        if (gpu.vendor === "nvidia" && out.nvidiaKernel)
            apis.push("CUDA")
        if (gpu.vendor === "amd" && out.tools["rocm-smi"])
            apis.push("ROCm")
        gpu.apis = apis
    }

    for (var bi = 0; bi < out.blocks.length; ++bi) {
        var blk = out.blocks[bi]
        var matchedHw = blk.devPath ? (hwmonByDev[blk.devPath] || []) : []
        var chosen = null
        for (var m = 0; m < matchedHw.length && !chosen; ++m)
            chosen = pickGpuTemp(matchedHw[m])
        if (!chosen) {
            var fb = blockTempFallbacks[blk.name]
            if (fb) {
                for (var s = 0; s < out.temps.length; ++s) {
                    if (out.temps[s].path === fb) { chosen = out.temps[s]; break }
                }
                if (!chosen) {
                    chosen = {
                        path: fb,
                        label: "DISK " + blk.name,
                        labelKey: "system.monitorparsers.disk_temp_label",
                        labelParams: { name: blk.name },
                        hwmonName: "block",
                        hwmonId: "",
                        hwmonDev: "",
                        source: "hwmon",
                        value: null,
                        isCpu: false,
                        gpuId: "",
                        diskId: blk.name
                    }
                    out.temps.push(chosen)
                }
            }
        }
        if (chosen) {
            blk.tempPath = chosen.path
            chosen.diskId = blk.name
        }
    }

    // Choose CPU temperature: hwmon (coretemp/k10temp/...) first, thermal zones as fallback.
    var bestRank = 999
    for (var i2 = 0; i2 < out.temps.length; ++i2) {
        var s2 = out.temps[i2]
        if (s2.source !== "hwmon")
            continue
        var rank = _roleSensorPriority(s2.hwmonName)
        if (rank >= 99)
            continue
        var labelRank = 50
        var lab2 = String(s2.label || "").toLowerCase()
        if (lab2.indexOf("package id 0") >= 0 || lab2 === "tctl" || lab2 === "tdie")
            labelRank = 0
        else if (lab2.indexOf("package") >= 0 || lab2.indexOf("tccd1") >= 0)
            labelRank = 2
        else if (lab2.indexOf("core") >= 0)
            labelRank = 10
        var totalRank = rank * 100 + labelRank
        if (totalRank < bestRank) {
            bestRank = totalRank
            out.cpuTempPath = s2.path
            out.cpuTempLabel = s2.label
            for (var c = 0; c < out.temps.length; ++c)
                out.temps[c].isCpu = false
            s2.isCpu = true
        }
    }
    if (!out.cpuTempPath) {
        var bestZone = 999
        for (var i3 = 0; i3 < out.temps.length; ++i3) {
            var s3 = out.temps[i3]
            if (!s3.isThermalZone)
                continue
            var zrank = _thermalPriority(s3.label)
            if (zrank < bestZone) {
                bestZone = zrank
                out.cpuTempPath = s3.path
                out.cpuTempLabel = s3.label
                for (var c2 = 0; c2 < out.temps.length; ++c2)
                    out.temps[c2].isCpu = false
                s3.isCpu = true
            }
        }
    }
    // CPU power sensors from matching hwmon names (if readable without root).
    for (var pi = 0; pi < out.powers.length; ++pi) {
        var pw2 = out.powers[pi]
        if (_roleSensorPriority(pw2.hwmonName) < 99)
            pw2.isCpu = true
    }

    // Build CPU frequency policies grouped by their canonical current-frequency path.
    function khzToMhz(v) {
        if (v === null || v === undefined)
            return null
        var str = String(v).trim()
        if (!str)
            return null
        var n = parseFloat(str)
        if (isNaN(n) || n <= 0)
            return null
        return n / 1000
    }
    var policyMap = {}
    var policyList = []
    var cpuIds = Object.keys(cpuFreqRaw)
    cpuIds.sort(function(a, b) { return Number(a) - Number(b) })
    for (var fi = 0; fi < cpuIds.length; ++fi) {
        var fcpu = parseInt(cpuIds[fi], 10)
        var fr = cpuFreqRaw[cpuIds[fi]]
        var cpath = fr.cur_path || ""
        var pkey = fr.policyId ? ("policy:" + fr.policyId)
                : (cpath ? cpath : ("cpu:" + fcpu))
        var pol = policyMap[pkey]
        if (!pol) {
            pol = {
                key: pkey,
                curPath: cpath,
                cpus: [],
                minMhz: null,
                maxMhz: null,
                baseMhz: null,
                scalingMinMhz: null,
                scalingMaxMhz: null,
                curMhz: null,
                governor: "",
                driver: "",
                governors: "",
                epp: "",
                eppAvailable: ""
            }
            policyMap[pkey] = pol
            policyList.push(pol)
        }
        if (fr.related) {
            var rel = parseCpulist(fr.related)
            for (var ri = 0; ri < rel.length; ++ri)
                if (pol.cpus.indexOf(rel[ri]) < 0) pol.cpus.push(rel[ri])
        }
        if (pol.cpus.indexOf(fcpu) < 0)
            pol.cpus.push(fcpu)
        var vmin = khzToMhz(fr.min)
        if (vmin !== null) pol.minMhz = vmin
        var vmax = khzToMhz(fr.max)
        if (vmax !== null) pol.maxMhz = vmax
        var vbase = khzToMhz(fr.base)
        if (vbase !== null) pol.baseMhz = vbase
        var vsmin = khzToMhz(fr.scaling_min)
        if (vsmin !== null) pol.scalingMinMhz = vsmin
        var vsmax = khzToMhz(fr.scaling_max)
        if (vsmax !== null) pol.scalingMaxMhz = vsmax
        var vcur = khzToMhz(fr.cur)
        if (vcur !== null) pol.curMhz = vcur
        if (fr.governor) pol.governor = fr.governor
        if (fr.driver) pol.driver = fr.driver
        if (fr.governors) pol.governors = fr.governors
        if (fr.epp) pol.epp = fr.epp
        if (fr.epp_available) pol.eppAvailable = fr.epp_available
        out.cpuFreqByCpu[fcpu] = {
            policyKey: pkey,
            curPath: cpath,
            curMhz: vcur,
            minMhz: vmin,
            maxMhz: vmax,
            baseMhz: vbase,
            governor: fr.governor || "",
            driver: fr.driver || ""
        }
    }
    policyList.sort(function(a, b) {
        var ac = a.cpus.length ? a.cpus[0] : 0
        var bc = b.cpus.length ? b.cpus[0] : 0
        return ac - bc
    })
    for (var pi2 = 0; pi2 < policyList.length; ++pi2) {
        var p2 = policyList[pi2]
        p2.cpus.sort(function(a, b) { return a - b })
        for (var ci = 0; ci < p2.cpus.length; ++ci) {
            var cid = p2.cpus[ci]
            if (!out.cpuFreqByCpu[cid])
                out.cpuFreqByCpu[cid] = {}
            out.cpuFreqByCpu[cid].policyKey = p2.key
            if (out.cpuFreqByCpu[cid].curPath === undefined)
                out.cpuFreqByCpu[cid].curPath = p2.curPath
            if (out.cpuFreqByCpu[cid].curMhz === undefined || out.cpuFreqByCpu[cid].curMhz === null)
                out.cpuFreqByCpu[cid].curMhz = p2.curMhz
            out.cpuFreqByCpu[cid].minMhz = p2.minMhz
            out.cpuFreqByCpu[cid].maxMhz = p2.maxMhz
            out.cpuFreqByCpu[cid].baseMhz = p2.baseMhz
            out.cpuFreqByCpu[cid].governor = p2.governor
            out.cpuFreqByCpu[cid].driver = p2.driver
        }
    }
    out.cpuFreqPolicies = policyList

    // CPU boost / turbo interpretation from real sysfs sources.
    var b = out.cpuBoost
    var boostEnabled = null
    var boostSource = ""
    if (b.intel_no_turbo !== undefined && String(b.intel_no_turbo).trim() !== "") {
        boostEnabled = String(b.intel_no_turbo).trim() === "0"
        boostSource = "intel_pstate.no_turbo"
    } else if (b.cpufreq_boost !== undefined && String(b.cpufreq_boost).trim() !== "") {
        boostEnabled = String(b.cpufreq_boost).trim() === "1"
        boostSource = "cpufreq.boost"
    }
    out.cpuBoostState = {
        enabled: boostEnabled,
        source: boostSource,
        intelStatus: b.intel_status || "",
        hwpDynamicBoost: b.hwp_dynamic_boost || "",
        amdPstateStatus: b.amd_pstate_status || "",
        maxPerfPct: b.max_perf_pct !== undefined ? parseNumberOrNull(b.max_perf_pct) : null,
        minPerfPct: b.min_perf_pct !== undefined ? parseNumberOrNull(b.min_perf_pct) : null,
        raw: b
    }

    // Thermal throttle counters.
    var pkgList = []
    for (var pkgKey in throttlePkg) {
        if (!Object.prototype.hasOwnProperty.call(throttlePkg, pkgKey))
            continue
        pkgList.push(throttlePkg[pkgKey])
    }
    pkgList.sort(function(a, b2) { return a.packageId - b2.packageId })
    var maxCore = 0
    var totalCoreTime = 0
    var coreCountAvail = 0
    for (var ck in throttleCore) {
        if (!Object.prototype.hasOwnProperty.call(throttleCore, ck))
            continue
        coreCountAvail++
        if (throttleCore[ck].count > maxCore) maxCore = throttleCore[ck].count
        totalCoreTime += throttleCore[ck].totalTimeMs || 0
    }
    out.cpuThrottle = {
        packages: pkgList,
        cores: throttleCore,
        maxCoreCount: maxCore,
        totalCoreTimeMs: totalCoreTime,
        available: pkgList.length > 0 || coreCountAvail > 0
    }

    // Fallback GPU telemetry-free entries still get capability hints.
    for (var gfi = 0; gfi < out.gpus.length; ++gfi) {
        var gf = out.gpus[gfi]
        if (!gf.id)
            gf.id = gf.cardId || ("gpu" + gfi)
    }

    return out
}

// Helper used by SystemMonitor to convert a raw sysfs temperature (millidegC).
function parseMillidegreeC(text) {
    var v = _floatOrNull(text)
    if (v === null)
        return null
    return v / 1000
}

function parseRpmOrMhz(text) {
    var v = _floatOrNull(text)
    return v === null ? null : v
}
