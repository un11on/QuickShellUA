.pragma library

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
        return d + "д " + h + "г " + m + "хв"
    if (h > 0)
        return h + "г " + m + "хв"
    return m + "хв"
}

function formatTemp(c) {
    if (c === null || c === undefined || !isFinite(c))
        return "Недоступно"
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
            result.cores.push({ total: total, idle: idle })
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
    var n = Math.min(prevCores.length, curCores.length)
    for (var i = 0; i < n; ++i) {
        var dTotal = curCores[i].total - prevCores[i].total
        var dIdle = curCores[i].idle - prevCores[i].idle
        if (dTotal <= 0) { out.push(-1); continue }
        if (dIdle < 0) dIdle = 0
        if (dIdle > dTotal) dIdle = dTotal
        out.push(clamp(1 - dIdle / dTotal, 0, 1))
    }
    return out
}

function parseCpuInfo(text) {
    var lines = String(text || "").split("\n")
    var model = ""
    var processors = 0
    var fallbackModel = ""
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i]
        var idx = line.indexOf(":")
        if (idx < 0)
            continue
        var key = line.substring(0, idx).trim().toLowerCase()
        var val = line.substring(idx + 1).trim()
        if (key === "processor") {
            // On x86/ARM this is the numeric CPU index; on some ARM kernels
            // "Processor" carries the human-readable model instead.
            if (/^\d+$/.test(val)) {
                processors++
            } else if (val && !fallbackModel) {
                fallbackModel = val
            }
        } else if (key === "model name" && !model) {
            model = val
        } else if ((key === "hardware" || key === "cpu model" || key === "cpu architecture") && !fallbackModel) {
            fallbackModel = val
        }
    }
    if (!model)
        model = fallbackModel
    return { model: model, cores: processors }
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

// Query order: index,name,memory.used,memory.total,utilization.gpu,temperature.gpu,power.draw,clocks.current.graphics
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
        var used = parseNvidiaField(p[2])
        var total = parseNvidiaField(p[3])
        var util = p.length > 4 ? parseNvidiaField(p[4]) : null
        var temp = p.length > 5 ? parseNvidiaField(p[5]) : null
        var power = p.length > 6 ? parseNvidiaField(p[6]) : null
        var freq = p.length > 7 ? parseNvidiaField(p[7]) : null
        out.push({
            index: index,
            name: p[1].trim(),
            usedMiB: used,
            totalMiB: total,
            usage: util !== null ? clamp(util / 100, 0, 1) : null,
            tempC: temp,
            powerW: power,
            frequencyMhz: freq
        })
    }
    return out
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
        'cpucount=$(grep -c "^processor" /proc/cpuinfo 2>/dev/null || echo 0)',
        'printf "CPUCOUNT\\t%s\\n" "$cpucount"',
        'cpufreq=""',
        'for f in /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_cur_freq /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq /sys/devices/system/cpu/cpufreq/policy0/cpuinfo_cur_freq; do',
        '  if [ -r "$f" ]; then cpufreq="$f"; break; fi',
        'done',
        '[ -n "$cpufreq" ] && printf "CPUFREQ\\t%s\\n" "$cpufreq"',
        'clean() { printf "%s" "$1" | tr "\\t\\r\\n" "   "; }',
        'for card in /sys/class/drm/card*; do',
        '  [ -e "$card/device" ] || continue',
        '  c=$(basename "$card")',
        '  case "$c" in card[0-9]*) ;; *) continue ;; esac',
        '  echo "$c" | grep -Eq "^card[0-9]+$" || continue',
        '  devdir=$(readlink -f "$card/device" 2>/dev/null)',
        '  vendor=$(cat "$card/device/vendor" 2>/dev/null)',
        '  device=$(cat "$card/device/device" 2>/dev/null)',
        '  drv=$(basename "$(readlink -f "$card/device/driver" 2>/dev/null)" 2>/dev/null)',
        '  bdf=$(basename "$devdir")',
        '  model=""',
        '  if command -v lspci >/dev/null 2>&1 && [ -n "$bdf" ]; then',
        '    model=$(lspci -s "$bdf" -mm 2>/dev/null | head -n 1 | cut -d "\\"" -f 6)',
        '  fi',
        '  printf "GPU\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$c" "$vendor" "$device" "$drv" "$bdf" "$devdir" "$(clean "$model")"',
        '  for key in gpu_busy_percent mem_info_vram_used mem_info_vram_total; do',
        '    f="$card/device/$key"',
        '    [ -r "$f" ] && printf "GPUPATH\\t%s\\t%s\\t%s\\n" "$c" "$key" "$f"',
        '  done',
        '  for f in "$card/device/gt/gt0/rps_cur_freq_mhz" "$card/device/gt/gt0/rps_act_freq_mhz" "$card/device/gt/gt0/rps_max_freq_mhz" "$card/device/gt_cur_freq_mhz" "$card/device/tile0/gt0/freq0/cur_freq" "$card/device/tile0/gt0/freq0/act_freq"; do',
        '    [ -r "$f" ] && printf "GPUPATH\\t%s\\t%s\\t%s\\n" "$c" "$(basename "$f")" "$f"',
        '  done',
        'done',
        'if [ -e /proc/driver/nvidia/version ] || [ -d /sys/module/nvidia ]; then printf "NVIDIA_KERNEL\\t1\\n"; fi',
        'for h in /sys/class/hwmon/hwmon*; do',
        '  [ -d "$h" ] || continue',
        '  hid=$(basename "$h")',
        '  name=$(cat "$h/name" 2>/dev/null)',
        '  hdev=$(readlink -f "$h/device" 2>/dev/null)',
        '  printf "HWMON\\t%s\\t%s\\t%s\\n" "$hid" "$(clean "$name")" "$hdev"',
        '  for f in "$h"/temp*_input; do',
        '    [ -r "$f" ] || continue',
        '    base=${f%_input}',
        '    label=""',
        '    [ -r "${base}_label" ] && label=$(cat "${base}_label" 2>/dev/null)',
        '    printf "TEMP\\t%s\\t%s\\t%s\\n" "$hid" "$(clean "$label")" "$f"',
        '  done',
        '  for f in "$h"/power*_average "$h"/power*_input; do',
        '    [ -r "$f" ] || continue',
        '    printf "POWER\\t%s\\t%s\\t%s\\n" "$hid" "$(basename "$f")" "$f"',
        '  done',
        'done',
        'for z in /sys/class/thermal/thermal_zone*; do',
        '  [ -r "$z/temp" ] || continue',
        '  printf "THERMAL\\t%s\\t%s\\t%s\\n" "$(basename "$z")" "$(cat "$z/type" 2>/dev/null)" "$z/temp"',
        'done',
        'for b in /sys/block/*; do',
        '  [ -d "$b" ] || continue',
        '  n=$(basename "$b")',
        '  case "$n" in loop*|ram*|fd*|sr*) continue ;; esac',
        '  bdev=$(readlink -f "$b/device" 2>/dev/null)',
        '  model=""',
        '  [ -r "$b/device/model" ] && model=$(cat "$b/device/model" 2>/dev/null)',
        '  [ -z "$model" ] && [ -r "$b/device/name" ] && model=$(cat "$b/device/name" 2>/dev/null)',
        '  sectors=$(cat "$b/size" 2>/dev/null)',
        '  rot=$(cat "$b/queue/rotational" 2>/dev/null)',
        '  temp=""',
        '  for tf in "$b"/device/hwmon*/temp1_input "$b"/hwmon*/temp1_input; do',
        '    [ -r "$tf" ] && { temp="$tf"; break; }',
        '  done',
        '  case "$n" in',
        '    zram*)',
        '      printf "AUXBLOCK\\t%s\\tzram\\t%s\\t\\n" "$n" "$sectors"',
        '      ;;',
        '    dm-*|md*|nbd*|rbd*)',
        '      printf "AUXBLOCK\\t%s\\tvirtual\\t%s\\t%s\\n" "$n" "$sectors" "$(clean "$model")"',
        '      ;;',
        '    *)',
        '      if [ -n "$bdev" ] && [ -e "$b/device" ]; then',
        '        printf "BLOCK\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$n" "$(clean "$model")" "$sectors" "$rot" "$bdev" "$temp"',
        '        for part in "$b/$n"*; do',
        '          [ -d "$part" ] || continue',
        '          [ -r "$part/partition" ] || continue',
        '          printf "PART\\t%s\\t%s\\t%s\\n" "$n" "$(basename "$part")" "$(cat "$part/size" 2>/dev/null)"',
        '        done',
        '      else',
        '        printf "AUXBLOCK\\t%s\\tvirtual\\t%s\\t%s\\n" "$n" "$sectors" "$(clean "$model")"',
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
        cpuTempLabel: ""
    }
    var blockByName = {}
    var hwmons = {}
    var gpuByCard = {}
    var gpuFreqSet = {}
    var thermalLines = []
    var blockTempFallbacks = {}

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
        } else if (tag === "CPUFREQ") {
            out.cpuFreqPath = p[1] || ""
        } else if (tag === "NVIDIA_KERNEL") {
            out.nvidiaKernel = true
        } else if (tag === "GPU") {
            var vendor = vendorFromId(p[2])
            var driver = p[4] || "unknown"
            var model = p[7] || ""
            var name = model || (vendorLabel(vendor) + " (" + driver + ")")
            var gpu = {
                id: p[1] || ("gpu" + out.gpus.length),
                cardId: p[1] || "",
                vendor: vendor,
                vendorId: p[2] || "",
                deviceId: p[3] || "",
                driver: driver,
                busId: p[5] || "",
                devPath: p[6] || "",
                name: name,
                source: vendor,
                paths: { busy: "", vramUsed: "", vramTotal: "", freq: "" },
                tempPath: "",
                powerPath: "",
                sharedMemory: false,
                gpuUsage: null,
                vramUsedMiB: null,
                vramTotalMiB: null,
                temperatureC: null,
                powerWatts: null,
                frequencyMhz: null,
                telemetryError: ""
            }
            out.gpus.push(gpu)
            gpuByCard[gpu.cardId] = gpu
        } else if (tag === "GPUPATH") {
            var g = gpuByCard[p[1]]
            if (!g) continue
            var key = p[2]
            var path = p[3] || ""
            if (key === "gpu_busy_percent") {
                g.paths.busy = path
            } else if (key === "mem_info_vram_used") {
                g.paths.vramUsed = path
            } else if (key === "mem_info_vram_total") {
                g.paths.vramTotal = path
            } else if (!g.paths.freq && !gpuFreqSet[p[1]]) {
                g.paths.freq = path
                gpuFreqSet[p[1]] = true
            }
        } else if (tag === "HWMON") {
            hwmons[p[1]] = { id: p[1], name: p[2] || "", dev: p[3] || "", temps: [], powers: [] }
        } else if (tag === "TEMP" || tag === "POWER") {
            var h = hwmons[p[1]]
            if (!h) continue
            if (tag === "TEMP") {
                var label = p[2] || ("temp " + (h.temps.length + 1))
                var sensor = {
                    path: p[3] || "",
                    label: label,
                    hwmonName: h.name,
                    hwmonId: h.id,
                    hwmonDev: h.dev,
                    source: "hwmon",
                    value: null,
                    isCpu: false,
                    gpuId: "",
                    diskId: ""
                }
                h.temps.push(sensor)
                out.temps.push(sensor)
            } else {
                var pw = {
                    path: p[3] || "",
                    label: h.name + " " + (p[2] || "power"),
                    hwmonName: h.name,
                    hwmonId: h.id,
                    hwmonDev: h.dev,
                    gpuId: "",
                    isCpu: false,
                    value: null
                }
                h.powers.push(pw)
                out.powers.push(pw)
            }
        } else if (tag === "THERMAL") {
            thermalLines.push({ zone: p[1] || "", type: p[2] || "", path: p[3] || "" })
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
        var zoneSensor = {
            path: z.path,
            label: z.type || z.zone,
            hwmonName: "thermal_zone",
            hwmonId: z.zone,
            hwmonDev: "",
            source: "thermal",
            value: null,
            isCpu: false,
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

    for (var gi = 0; gi < out.gpus.length; ++gi) {
        var gpu = out.gpus[gi]
        var matched = gpu.devPath ? (hwmonByDev[gpu.devPath] || []) : []
        for (var mi = 0; mi < matched.length; ++mi) {
            var ts = pickGpuTemp(matched[mi])
            if (ts && !gpu.tempPath) {
                gpu.tempPath = ts.path
                ts.gpuId = gpu.id
            }
            var ps = pickGpuPower(matched[mi])
            if (ps && !gpu.powerPath) {
                gpu.powerPath = ps.path
                ps.gpuId = gpu.id
            }
        }
        if (!gpu.tempPath) {
            // Some drivers expose the sensor via thermal zone with matching type.
            var want = gpu.vendor === "amd" ? "amdgpu" : (gpu.vendor === "intel" ? "pch" : "")
            if (want) {
                for (var si = 0; si < out.temps.length; ++si) {
                    if (String(out.temps[si].label).toLowerCase().indexOf(want) >= 0) {
                        gpu.tempPath = out.temps[si].path
                        out.temps[si].gpuId = gpu.id
                        break
                    }
                }
            }
        }
        gpu.sharedMemory = gpu.vendor !== "nvidia" && !gpu.paths.vramTotal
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
                        label: "Диск " + blk.name,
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
