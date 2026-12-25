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
