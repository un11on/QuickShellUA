pragma Singleton
import QtQuick
import Quickshell.Io
import "MonitorParsers.js" as P

// ============================================================================
// QuickShellUA SystemMonitor — single source of truth for system metrics.
//
// Consumers subscribe by token: setConsumer("id", true/false). Collection
// starts only when at least one consumer is active and always stops when the
// last consumer leaves. All periodic sampling is driven by timers bound to
// `active`; FileViews never poll by themselves, and nvidia-smi runs only when
// an NVIDIA GPU/kernel driver was discovered.
// ============================================================================
QtObject {
    id: root

    // ------------------------------------------------------------------ Lifecycle
    property var _consumers: ({})
    property int subscriberCount: 0
    readonly property bool active: subscriberCount > 0
    property bool discoveryReady: false
    property int pageSize: 4096
    property int clkTck: 100

    function setConsumer(id, on) {
        var key = String(id || "default")
        var has = root._consumers[key] === true
        if (on && !has) {
            root._consumers[key] = true
            root.subscriberCount = root.subscriberCount + 1
        } else if (!on && has) {
            delete root._consumers[key]
            root.subscriberCount = Math.max(0, root.subscriberCount - 1)
        }
    }

    function acquire(id) { root.setConsumer(id || "anonymous", true) }
    function release(id) { root.setConsumer(id || "anonymous", false) }

    onActiveChanged: {
        if (root.active)
            root._activate()
        else
            root._deactivate()
    }

    // ------------------------------------------------------------------ CPU
    property real _cpuUsage: 0
    readonly property real cpuUsage: _cpuUsage
    property var _cpuPerCore: []
    readonly property var cpuPerCore: _cpuPerCore
    property int cpuCount: 0
    property string cpuModel: ""
    property var cpuFrequencyMhz: null
    property real load1: 0
    property real load5: 0
    property real load15: 0
    property real uptimeSeconds: 0
    property var _prevCpu: null
    property bool _cpuInfoLoaded: false

    // ------------------------------------------------------------------ Memory
    property var memory: ({
        totalBytes: 0, availableBytes: 0, usedBytes: 0, usage: 0,
        totalGiB: 0, usedGiB: 0, availableGiB: 0, cacheGiB: 0,
        buffersGiB: 0, sharedGiB: 0, swapTotalGiB: 0, swapUsedGiB: 0, swapUsage: 0
    })
    readonly property real ramUsage: memory.usage
    readonly property real ramUsedGiB: memory.usedGiB
    readonly property real ramTotalGiB: memory.totalGiB
    readonly property real ramAvailableGiB: memory.availableGiB
    readonly property real swapUsage: memory.swapUsage
    readonly property real swapUsedGiB: memory.swapUsedGiB
    readonly property real swapTotalGiB: memory.swapTotalGiB

    // ------------------------------------------------------------------ GPU
    property var gpus: []
    property var primaryGpu: ({
        id: "", cardId: "", vendor: "none", vendorId: "", deviceId: "", driver: "",
        busId: "", devPath: "", name: "", source: "none", sharedMemory: false,
        gpuUsage: null, vramUsedMiB: null, vramTotalMiB: null,
        temperatureC: null, powerWatts: null, frequencyMhz: null, telemetryError: ""
    })
    property string _gpuError: "Визначення GPU…"
    readonly property bool gpuAvailable: primaryGpu && primaryGpu.gpuUsage !== null && primaryGpu.gpuUsage !== undefined
    readonly property real gpuUsage: root.gpuAvailable ? primaryGpu.gpuUsage : 0
    readonly property string gpuError: _gpuError
    readonly property string gpuName: primaryGpu ? String(primaryGpu.name || "") : ""
    readonly property string gpuVendor: primaryGpu ? String(primaryGpu.vendor || "") : ""
    readonly property string gpuDriver: primaryGpu ? String(primaryGpu.driver || "") : ""
    readonly property string gpuSource: primaryGpu ? String(primaryGpu.source || "") : ""
    readonly property bool gpuVramShared: primaryGpu ? primaryGpu.sharedMemory === true : false
    readonly property bool gpuHasVram: primaryGpu && primaryGpu.vramTotalMiB !== null && primaryGpu.vramTotalMiB !== undefined && primaryGpu.vramTotalMiB > 0
    readonly property real gpuVramUsedMiB: primaryGpu && primaryGpu.vramUsedMiB !== null && primaryGpu.vramUsedMiB !== undefined ? primaryGpu.vramUsedMiB : 0
    readonly property real gpuVramTotalMiB: root.gpuHasVram ? primaryGpu.vramTotalMiB : 0
    readonly property real gpuVramUsage: root.gpuHasVram ? P.clamp(root.gpuVramUsedMiB / root.gpuVramTotalMiB, 0, 1) : 0
    readonly property var gpuTemperatureC: primaryGpu ? primaryGpu.temperatureC : null
    readonly property var gpuPowerWatts: primaryGpu ? primaryGpu.powerWatts : null
    readonly property var gpuFrequencyMhz: primaryGpu ? primaryGpu.frequencyMhz : null
    property bool _hybridGpu: false
    property bool _nvidiaPossible: false
    property bool _nvidiaKernel: false

    // ------------------------------------------------------------------ Temperatures / Power
    property var temperatures: []
    property var cpuTempC: null
    property string _cpuTempLabel: ""
    property var maxTempC: null
    property string _maxTempLabel: ""
    property var tempPrimaryC: null
    property string tempPrimaryLabel: ""
    property string _cpuTempPath: ""
    property var power: ({ cpuWatts: null, gpuWatts: null })

    // ------------------------------------------------------------------ Disks
    property var disks: []
    property var partitions: []
    property var auxDisks: []
    property var _diskList: []
    property var _auxList: []
    property var _prevDisk: null
    property real _prevDiskTs: 0

    // ------------------------------------------------------------------ Network
    property string activeInterface: ""
    property string ipAddress: ""
    property real downloadSpeed: 0
    property real uploadSpeed: 0
    property bool vpnActive: false
    property string connectionType: "disconnected"
    property var interfaces: []
    property var _netCurrent: ({})
    property var _netRates: ({})
    property var _prevNet: null
    property real _prevNetTs: 0
    property string _metadataRoute: ""
    property string _procRouteIface: ""
    property string _metadataIp: ""

    // ------------------------------------------------------------------ Processes
    property var processes: []
    property int processCount: 0
    property bool processesReady: false
    property var _prevProcMap: ({})
    property real _prevProcAt: 0

    // ------------------------------------------------------------------ History (60 points)
    property var cpuHistory: P.pushHistory([], 0, P.HISTORY_LENGTH)
    property var ramHistory: P.pushHistory([], 0, P.HISTORY_LENGTH)
    property var gpuHistory: P.pushHistory([], -1, P.HISTORY_LENGTH)
    property var tempHistory: P.pushHistory([], -1, P.HISTORY_LENGTH)
    property var vramHistory: P.pushHistory([], -1, P.HISTORY_LENGTH)
    property var netDownHistory: P.pushHistory([], 0, P.HISTORY_LENGTH)
    property var netUpHistory: P.pushHistory([], 0, P.HISTORY_LENGTH)

    // ------------------------------------------------------------------ Internal state
    property var _gpuList: []
    property var _tempList: []
    property var _powerList: []
    property string _cpuFreqPath: ""
    property var _gpuPathDescs: []
    property var _nvidiaGpusRef: []
    property bool _discoveryInFlight: false
    property int _discoveryGen: 0
    property int _discoveryRunGen: 0

    property real _cpuPowerW: -1
    property bool _nvidiaInFlight: false
    property bool _nvidiaUnavailable: false
    property bool _nvidiaTried: false
    property bool _nvidiaPending: false
    property int _nvidiaFailCount: 0
    property string _nvidiaError: ""
    property real _nvidiaNextTry: 0
    property int _nvidiaGen: 0
    property int _nvidiaRunGen: 0

    property int _metadataGen: 0
    property int _metadataRunGen: 0
    property bool _metadataPending: false

    // Sysfs reader pool state (4 reusable FileViews, no per-sensor objects).
    property var _sysQueue: []
    property var _readerBusy: [false, false, false, false]
    property var _readerCurrent: [null, null, null, null]
    property int _sysGen: 0
    property bool _tempBatchInFlight: false
    property int _tempBatchRemaining: 0
    property bool _gpuBatchInFlight: false
    property int _gpuBatchRemaining: 0

    readonly property bool _gpuSysRequired: _gpuPathDescs.length > 0

    // ------------------------------------------------------------------ Lifecycle internals
    function _activate() {
        root._resetRuntime()
        if (root.discoveryReady) {
            if (!root._cpuInfoLoaded)
                root.cpuinfoFile.reload()
        } else {
            root._startDiscovery()
        }
    }

    function _deactivate() {
        root._discoveryGen++
        root._discoveryInFlight = false
        if (root.discoveryProc.running)
            root.discoveryProc.running = false
        if (root.nvidiaProc.running)
            root.nvidiaProc.running = false
        if (root.metadataProc.running)
            root.metadataProc.running = false
        if (root.processProc.running)
            root.processProc.running = false
        root._resetRuntime()
    }

    function _resetRuntime() {
        root._sysGen++
        root._sysQueue = []
        root._tempBatchInFlight = false
        root._tempBatchRemaining = 0
        root._gpuBatchInFlight = false
        root._gpuBatchRemaining = 0

        root._prevCpu = null
        root._cpuPerCore = []
        root.cpuFrequencyMhz = null
        root._prevNet = null
        root._netCurrent = ({})
        root._netRates = ({})
        root._prevNetTs = 0
        root._metadataRoute = ""
        root._procRouteIface = ""
        root._metadataGen++
        root._metadataRunGen = 0
        root._metadataPending = false
        root._prevDisk = null
        root._prevDiskTs = 0
        root._prevProcMap = ({})
        root._prevProcAt = 0

        root._nvidiaGen++
        root._nvidiaInFlight = false
        root._nvidiaPending = false
        root._nvidiaUnavailable = false
        root._nvidiaTried = false
        root._nvidiaError = ""
        root._nvidiaFailCount = 0
        root._nvidiaNextTry = 0
    }

    function _startDiscovery() {
        if (!root.active || root.discoveryReady || root._discoveryInFlight || root.discoveryProc.running)
            return
        root._discoveryInFlight = true
        root._discoveryGen++
        root._discoveryRunGen = root._discoveryGen
        root.discoveryProc.running = true
    }

    // ------------------------------------------------------------------ Discovery apply
    function _applyDiscovery(disc) {
        root.pageSize = disc.pagesize > 0 ? disc.pagesize : 4096
        root.clkTck = disc.clkTck > 0 ? disc.clkTck : 100
        if (disc.cpuCount > 0 && root.cpuCount <= 0)
            root.cpuCount = disc.cpuCount
        root._gpuList = disc.gpus || []
        root._diskList = disc.blocks || []
        root._auxList = disc.auxBlocks || []
        root._tempList = disc.temps || []
        root._powerList = disc.powers || []
        root._cpuFreqPath = disc.cpuFreqPath || ""
        root._cpuTempPath = disc.cpuTempPath || ""
        root._nvidiaKernel = disc.nvidiaKernel === true
        root._nvidiaPossible = root._nvidiaKernel
        for (let i = 0; i < root._gpuList.length; ++i) {
            if (root._gpuList[i].vendor === "nvidia")
                root._nvidiaPossible = true
        }

        var gpuDescs = []
        for (let g = 0; g < root._gpuList.length; ++g) {
            let gpu = root._gpuList[g]
            let keys = ["busy", "vramUsed", "vramTotal", "freq"]
            for (let k = 0; k < keys.length; ++k) {
                let key = keys[k]
                if (gpu.paths && gpu.paths[key])
                    gpuDescs.push({ path: gpu.paths[key], apply: "gpu", gpuId: gpu.id, field: key })
            }
        }
        root._gpuPathDescs = gpuDescs
        root._publishGpus()
        root._publishTemps()
        root._publishPower()
        root._publishDisks()
        root._publishAuxDisks()
        root.discoveryReady = true
        if (!root._cpuInfoLoaded && root.active)
            root.cpuinfoFile.reload()
    }

    // ------------------------------------------------------------------ Publish helpers
    function _blankGpu() {
        return {
            id: "", cardId: "", vendor: "none", vendorId: "", deviceId: "", driver: "",
            busId: "", devPath: "", name: "", source: "none", sharedMemory: false,
            gpuUsage: null, vramUsedMiB: null, vramTotalMiB: null,
            temperatureC: null, powerWatts: null, frequencyMhz: null, telemetryError: ""
        }
    }

    function _copyGpu(g) {
        return {
            id: g.id, cardId: g.cardId, vendor: g.vendor, vendorId: g.vendorId,
            deviceId: g.deviceId, driver: g.driver, busId: g.busId, devPath: g.devPath,
            name: g.name, source: g.source, sharedMemory: g.sharedMemory === true,
            gpuUsage: (g.gpuUsage === undefined ? null : g.gpuUsage),
            vramUsedMiB: (g.vramUsedMiB === undefined ? null : g.vramUsedMiB),
            vramTotalMiB: (g.vramTotalMiB === undefined ? null : g.vramTotalMiB),
            temperatureC: (g.temperatureC === undefined ? null : g.temperatureC),
            powerWatts: (g.powerWatts === undefined ? null : g.powerWatts),
            frequencyMhz: (g.frequencyMhz === undefined ? null : g.frequencyMhz),
            telemetryError: String(g.telemetryError || "")
        }
    }

    function _pickPrimaryGpu(list) {
        var best = null
        var bestScore = -1
        for (let i = 0; i < list.length; ++i) {
            let g = list[i]
            let score = 0
            if (g.gpuUsage !== null && g.gpuUsage !== undefined)
                score += 100
            if (!g.sharedMemory)
                score += 20
            if (g.vendor === "nvidia")
                score += 10
            else if (g.vendor === "amd")
                score += 8
            else if (g.vendor === "intel")
                score += 4
            if (score > bestScore) {
                bestScore = score
                best = g
            }
        }
        return best
    }

    function _computeGpuError(primary) {
        if (!root.discoveryReady)
            return "Визначення GPU…"
        if (!primary || !primary.id) {
            if (root._nvidiaKernel && root._nvidiaError)
                return root._nvidiaError
            return "GPU не виявлено"
        }
        if (primary.gpuUsage !== null && primary.gpuUsage !== undefined)
            return ""
        if (primary.vendor === "nvidia") {
            if (root._nvidiaError)
                return root._nvidiaError
            if (!root._nvidiaTried)
                return "Очікування даних NVIDIA…"
            return "Немає даних NVIDIA"
        }
        if (primary.vendor === "amd")
            return "Навантаження GPU недоступне (amdgpu)"
        if (primary.vendor === "intel")
            return "Навантаження GPU недоступне (" + (primary.driver || "i915/xe") + ")"
        return "Навантаження GPU недоступне"
    }

    function _publishGpus() {
        var list = []
        var nvidiaCount = 0
        var nonNvidia = 0
        var nvidia = []
        for (let i = 0; i < root._gpuList.length; ++i) {
            let g = root._gpuList[i]
            if (g.vendor === "nvidia") { nvidiaCount++; nvidia.push(g) }
            else nonNvidia++
            list.push(root._copyGpu(g))
        }
        root._nvidiaGpusRef = nvidia
        root._hybridGpu = nvidiaCount > 0 && nonNvidia > 0
        if (root._nvidiaPossible && !root._nvidiaKernel && nvidiaCount > 0)
            root._nvidiaPossible = true
        root.gpus = list
        var prim = root._pickPrimaryGpu(list)
        root.primaryGpu = prim ? prim : root._blankGpu()
        root._gpuError = root._computeGpuError(prim)
        root._publishPower()
        root._publishTemps()
    }

    function _publishTemps() {
        var out = []
        var cpu = null
        var cpuLabel = ""
        var max = null
        var maxLabel = ""
        for (let i = 0; i < root._tempList.length; ++i) {
            let s = root._tempList[i]
            let val = (s.value === undefined ? null : s.value)
            out.push({
                path: s.path, label: s.label, source: s.source,
                value: val, isCpu: s.isCpu === true
            })
            if (s.isCpu && val !== null) {
                cpu = val
                cpuLabel = s.label
            }
            if (val !== null && (max === null || val > max)) {
                max = val
                maxLabel = s.label
            }
        }
        root.temperatures = out
        root.cpuTempC = cpu
        root._cpuTempLabel = cpuLabel
        root.maxTempC = max
        root._maxTempLabel = maxLabel

        var pg = root.primaryGpu
        var gpuTemp = (pg && pg.temperatureC !== null && pg.temperatureC !== undefined) ? pg.temperatureC : null
        if (cpu !== null) {
            root.tempPrimaryC = cpu
            root.tempPrimaryLabel = cpuLabel ? ("CPU · " + cpuLabel) : "CPU"
        } else if (gpuTemp !== null) {
            root.tempPrimaryC = gpuTemp
            root.tempPrimaryLabel = "GPU"
        } else if (max !== null) {
            root.tempPrimaryC = max
            root.tempPrimaryLabel = maxLabel || "Датчик"
        } else {
            root.tempPrimaryC = null
            root.tempPrimaryLabel = ""
        }
    }

    function _publishPower() {
        var cpuW = null
        for (let i = 0; i < root._powerList.length; ++i) {
            let pw = root._powerList[i]
            if (pw.isCpu && pw.value !== null && pw.value !== undefined) {
                cpuW = pw.value
                break
            }
        }
        var gpuW = null
        var pg = root.primaryGpu
        if (pg && pg.powerWatts !== null && pg.powerWatts !== undefined)
            gpuW = pg.powerWatts
        root.power = { cpuWatts: cpuW, gpuWatts: gpuW }
    }

    function _publishDisks() {
        var out = []
        var parts = []
        for (let i = 0; i < root._diskList.length; ++i) {
            let d = root._diskList[i]
            let plist = []
            let srcParts = d.partitions || []
            for (let pi = 0; pi < srcParts.length; ++pi) {
                let part = {
                    name: srcParts[pi].name,
                    bytes: srcParts[pi].bytes,
                    parent: d.name
                }
                plist.push(part)
                parts.push(part)
            }
            out.push({
                name: d.name, model: d.model, bytes: d.bytes,
                rotational: d.rotational === true,
                kind: (String(d.name).indexOf("nvme") === 0) ? "nvme" : (d.rotational === true ? "hdd" : "ssd"),
                readBps: d.readBps || 0, writeBps: d.writeBps || 0,
                readIops: d.readIops || 0, writeIops: d.writeIops || 0,
                busyPct: d.busyPct || 0,
                temperatureC: (d.temperatureC === undefined ? null : d.temperatureC),
                partitions: plist
            })
        }
        root.disks = out
        root.partitions = parts
    }

    function _publishAuxDisks() {
        var out = []
        for (let i = 0; i < root._auxList.length; ++i) {
            let a = root._auxList[i]
            out.push({
                name: a.name, kind: a.kind, bytes: a.bytes, model: a.model || "",
                readBps: a.readBps || 0, writeBps: a.writeBps || 0,
                busyPct: a.busyPct || 0
            })
        }
        root.auxDisks = out
    }

    // ------------------------------------------------------------------ Fast /proc tick
    function _onFastTick() {
        if (!root.active || !root.discoveryReady)
            return
        root.statFile.reload()
        root.meminfoFile.reload()
        root.loadavgFile.reload()
        root.uptimeFile.reload()
        root.diskstatsFile.reload()
        root.netdevFile.reload()
        root._pushHistories()
    }

    function _pushHistories() {
        var t = root.tempPrimaryC
        var tempNorm = (t === null || t === undefined) ? -1 : P.clamp(t / 100, 0, 1)
        root.cpuHistory = P.pushHistory(root.cpuHistory, root.cpuUsage, P.HISTORY_LENGTH)
        root.ramHistory = P.pushHistory(root.ramHistory, root.ramUsage, P.HISTORY_LENGTH)
        root.gpuHistory = P.pushHistory(root.gpuHistory, root.gpuAvailable ? root.gpuUsage : -1, P.HISTORY_LENGTH)
        root.vramHistory = P.pushHistory(root.vramHistory, root.gpuHasVram ? root.gpuVramUsage : -1, P.HISTORY_LENGTH)
        root.tempHistory = P.pushHistory(root.tempHistory, tempNorm, P.HISTORY_LENGTH)
        root.netDownHistory = P.pushHistory(root.netDownHistory, root.downloadSpeed, P.HISTORY_LENGTH)
        root.netUpHistory = P.pushHistory(root.netUpHistory, root.uploadSpeed, P.HISTORY_LENGTH)
    }

    function _onStat(text) {
        if (!root.active) return
        var cur = P.parseCpuStat(text)
        if (cur.count > 0 && root.cpuCount !== cur.count)
            root.cpuCount = cur.count
        if (root._prevCpu) {
            let u = P.computeCpuUsage(root._prevCpu, cur)
            if (u >= 0)
                root._cpuUsage = u
            root._cpuPerCore = P.computePerCoreUsage(root._prevCpu.cores, cur.cores)
        }
        root._prevCpu = cur
    }

    function _onMeminfo(text) {
        if (!root.active) return
        root.memory = P.parseMeminfo(text)
    }

    function _onLoadavg(text) {
        if (!root.active) return
        var l = P.parseLoadavg(text)
        root.load1 = l.load1
        root.load5 = l.load5
        root.load15 = l.load15
    }

    function _onUptime(text) {
        if (!root.active) return
        root.uptimeSeconds = P.parseUptime(text)
    }

    function _onCpuinfo(text) {
        if (!root.active) return
        var info = P.parseCpuInfo(text)
        root._cpuInfoLoaded = true
        if (info.model)
            root.cpuModel = info.model
        if (info.cores > 0 && root.cpuCount <= 0)
            root.cpuCount = info.cores
    }

    // ------------------------------------------------------------------ Disks
    function _onDiskstats(text) {
        if (!root.active) return
        var now = Date.now()
        var cur = P.parseDiskstats(text)
        var dtMs = root._prevDiskTs > 0 ? now - root._prevDiskTs : 0
        var rates = P.computeDiskRates(root._prevDisk, cur, dtMs)
        for (let i = 0; i < root._diskList.length; ++i) {
            let d = root._diskList[i]
            let r = rates[d.name]
            if (r) {
                d.readBps = r.readBps
                d.writeBps = r.writeBps
                d.readIops = r.readIops
                d.writeIops = r.writeIops
                d.busyPct = r.busyPct
            } else {
                d.readBps = 0; d.writeBps = 0; d.readIops = 0; d.writeIops = 0; d.busyPct = 0
            }
        }
        for (let ai = 0; ai < root._auxList.length; ++ai) {
            let ad = root._auxList[ai]
            let ar = rates[ad.name]
            if (ar) {
                ad.readBps = ar.readBps
                ad.writeBps = ar.writeBps
                ad.busyPct = ar.busyPct
            } else {
                ad.readBps = 0; ad.writeBps = 0; ad.busyPct = 0
            }
        }
        root._prevDisk = cur
        root._prevDiskTs = now
        root._publishDisks()
        root._publishAuxDisks()
    }

    // ------------------------------------------------------------------ Network
    function _onNetdev(text) {
        if (!root.active) return
        var now = Date.now()
        var cur = P.parseNetDev(text)
        var dtSec = root._prevNetTs > 0 ? (now - root._prevNetTs) / 1000 : 0
        var rates = P.computeNetRates(root._prevNet, cur, dtSec)
        root._netCurrent = cur
        root._netRates = rates
        root._prevNet = cur
        root._prevNetTs = now
        root._rebuildInterfaces()
    }

    function _rebuildInterfaces() {
        var list = []
        for (let name in root._netCurrent) {
            if (!Object.prototype.hasOwnProperty.call(root._netCurrent, name))
                continue
            if (name === "lo")
                continue
            let c = root._netCurrent[name]
            let r = root._netRates[name] || { rxRate: 0, txRate: 0 }
            let cls = P.classifyInterface(name)
            list.push({
                name: name,
                rxBytes: c.rxBytes,
                txBytes: c.txBytes,
                rxRate: r.rxRate || 0,
                txRate: r.txRate || 0,
                isActive: name === root.activeInterface,
                isVirtual: P.isVirtualInterface(name),
                connectionType: cls.connectionType
            })
        }
        list.sort(function(a, b) {
            if (a.isActive !== b.isActive) return a.isActive ? -1 : 1
            if (a.isVirtual !== b.isVirtual) return a.isVirtual ? 1 : -1
            return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0)
        })
        root.interfaces = list
        if (root.activeInterface && root._netRates[root.activeInterface]) {
            root.downloadSpeed = root._netRates[root.activeInterface].rxRate || 0
            root.uploadSpeed = root._netRates[root.activeInterface].txRate || 0
        } else {
            root.downloadSpeed = 0
            root.uploadSpeed = 0
        }
    }

    function _setActiveInterface(iface) {
        var name = String(iface || "")
        if (name !== root.activeInterface) {
            root.activeInterface = name
            let cls = P.classifyInterface(name)
            root.connectionType = cls.connectionType
            root.vpnActive = cls.vpnActive
        }
        root._rebuildInterfaces()
    }

    function _refreshRoute() {
        if (!root.active || !root.discoveryReady)
            return
        if (root.metadataProc.running) {
            root._metadataPending = true
            return
        }
        root._metadataPending = false
        root._metadataRunGen = root._metadataGen
        root.metadataProc.running = true
        root.routeFile.reload()
    }

    function _onMetadataFinished(exitCode, text) {
        var sameGen = root._metadataRunGen === root._metadataGen
        if (!sameGen) {
            if (root.active && root._metadataPending && !root.metadataProc.running) {
                root._metadataPending = false
                root._refreshRoute()
            }
            return
        }
        if (!root.active)
            return
        var meta = P.parseMetadataOutput(text)
        root._metadataRoute = meta.route
        root._metadataIp = meta.ipAddress
        if (meta.ipAddress)
            root.ipAddress = meta.ipAddress
        if (meta.route) {
            root._setActiveInterface(meta.route)
        } else if (root._procRouteIface) {
            root._setActiveInterface(root._procRouteIface)
        } else {
            root._setActiveInterface("")
        }
    }

    function _onRouteFile(text) {
        if (!root.active) return
        var iface = P.parseProcRoute(text)
        root._procRouteIface = iface
        if (!root._metadataRoute && iface)
            root._setActiveInterface(iface)
    }

    // ------------------------------------------------------------------ Processes
    function _triggerProcesses() {
        if (!root.active || !root.discoveryReady)
            return
        if (!root.processProc.running)
            root.processProc.running = true
    }

    function _onProcessesFinished(exitCode, text) {
        if (!root.active || !root.discoveryReady)
            return
        if (exitCode !== 0 && !String(text || "").trim())
            return
        var now = Date.now()
        var dt = root._prevProcAt > 0 ? (now - root._prevProcAt) / 1000 : 0
        var raw = P.parseProcesses(text, root.pageSize)
        var res = P.computeProcessCpu(root._prevProcMap, raw, dt, root.memory.totalBytes, root.clkTck)
        root._prevProcMap = res.nextMap
        root._prevProcAt = now
        var list = res.processes
        list.sort(function(a, b) {
            if (b.cpu !== a.cpu) return b.cpu - a.cpu
            if (b.rssBytes !== a.rssBytes) return b.rssBytes - a.rssBytes
            return a.pid - b.pid
        })
        root.processes = list
        root.processCount = list.length
        root.processesReady = true
    }

    // ------------------------------------------------------------------ Discovery / NVIDIA handlers
    function _onDiscoveryFinished(exitCode, text) {
        var sameGen = root._discoveryRunGen === root._discoveryGen
        if (sameGen)
            root._discoveryInFlight = false
        if (!root.active)
            return
        if (!sameGen) {
            if (!root.discoveryReady && !root._discoveryInFlight && !root.discoveryProc.running)
                root._startDiscovery()
            return
        }
        var disc = P.parseDiscovery(text || "")
        root._applyDiscovery(disc)
    }

    function _backoffMs() {
        var k = Math.min(5, Math.max(0, root._nvidiaFailCount - 1))
        return Math.min(300000, 15000 * Math.pow(2, k))
    }

    function _requestNvidia() {
        if (!root.active || !root.discoveryReady || !root._nvidiaPossible)
            return
        if (root._nvidiaUnavailable || root._nvidiaInFlight)
            return
        if (root.nvidiaProc.running) {
            root._nvidiaPending = true
            return
        }
        if (Date.now() < root._nvidiaNextTry)
            return
        root._nvidiaPending = false
        root._nvidiaInFlight = true
        root._nvidiaRunGen = root._nvidiaGen
        root.nvidiaProc.running = true
    }

    function _applyNvidiaEntries(entries) {
        var nv = []
        for (let i = 0; i < root._gpuList.length; ++i) {
            if (root._gpuList[i].vendor === "nvidia")
                nv.push(root._gpuList[i])
        }
        for (let e = 0; e < entries.length; ++e) {
            let entry = entries[e]
            let gpu = null
            if (nv.length > 0) {
                if (entry.index >= 0 && entry.index < nv.length)
                    gpu = nv[entry.index]
                else if (e < nv.length)
                    gpu = nv[e]
            }
            if (!gpu) {
                let id = "nvidia" + entry.index
                for (let j = 0; j < root._gpuList.length; ++j) {
                    if (root._gpuList[j].id === id) { gpu = root._gpuList[j]; break }
                }
                if (!gpu) {
                    gpu = {
                        id: id, cardId: "", vendor: "nvidia", vendorId: "0x10de", deviceId: "",
                        driver: "nvidia", busId: "", devPath: "", name: entry.name || "NVIDIA GPU",
                        source: "nvidia-smi", paths: { busy: "", vramUsed: "", vramTotal: "", freq: "" },
                        tempPath: "", powerPath: "", sharedMemory: false,
                        gpuUsage: null, vramUsedMiB: null, vramTotalMiB: null,
                        temperatureC: null, powerWatts: null, frequencyMhz: null, telemetryError: ""
                    }
                    root._gpuList.push(gpu)
                    nv.push(gpu)
                }
            }
            if (!gpu)
                continue
            if (entry.name)
                gpu.name = entry.name
            if (entry.usage !== null) {
                gpu.gpuUsage = entry.usage
                gpu.source = "nvidia-smi"
            }
            if (entry.usedMiB !== null) gpu.vramUsedMiB = entry.usedMiB
            if (entry.totalMiB !== null) gpu.vramTotalMiB = entry.totalMiB
            if (entry.tempC !== null) gpu.temperatureC = entry.tempC
            if (entry.powerW !== null) gpu.powerWatts = entry.powerW
            if (entry.frequencyMhz !== null) gpu.frequencyMhz = entry.frequencyMhz
            gpu.telemetryError = ""
        }
    }

    function _onNvidiaFinished(exitCode, text) {
        var sameGen = root._nvidiaRunGen === root._nvidiaGen
        if (sameGen)
            root._nvidiaInFlight = false
        if (!root.active)
            return
        if (!sameGen) {
            if (root._nvidiaPending && !root.nvidiaProc.running) {
                root._nvidiaPending = false
                root._requestNvidia()
            }
            return
        }
        var entries = exitCode === 0 ? P.parseNvidiaSmi(text) : []
        root._nvidiaTried = true
        if (exitCode === 0 && entries.length > 0) {
            root._nvidiaError = ""
            root._nvidiaFailCount = 0
            root._nvidiaNextTry = 0
            root._applyNvidiaEntries(entries)
            root._publishGpus()
            return
        }
        root._nvidiaFailCount++
        if (exitCode === 127) {
            root._nvidiaUnavailable = true
            root._nvidiaError = "nvidia-smi недоступний"
        } else if (exitCode === 124) {
            root._nvidiaError = "Таймаут nvidia-smi"
            root._nvidiaNextTry = Date.now() + root._backoffMs()
        } else if (exitCode === 0) {
            root._nvidiaError = "Порожня відповідь nvidia-smi"
            root._nvidiaNextTry = Date.now() + root._backoffMs()
        } else {
            root._nvidiaError = "Немає даних GPU"
            root._nvidiaNextTry = Date.now() + root._backoffMs()
        }
        root._publishGpus()
    }

    // ------------------------------------------------------------------ Sysfs reader pool
    function _readerFor(slot) {
        if (slot === 0) return root.sysReader0
        if (slot === 1) return root.sysReader1
        if (slot === 2) return root.sysReader2
        return root.sysReader3
    }

    function _enqueueTemps() {
        if (!root.active || !root.discoveryReady)
            return
        if (root._tempBatchInFlight || root._sysQueue.length > 0)
            return
        var list = []
        for (let i = 0; i < root._tempList.length; ++i) {
            if (root._tempList[i].path)
                list.push({ path: root._tempList[i].path, apply: "temp", index: i, batch: "temp" })
        }
        for (let p = 0; p < root._powerList.length; ++p) {
            if (root._powerList[p].path)
                list.push({ path: root._powerList[p].path, apply: "power", index: p, batch: "temp" })
        }
        if (root._cpuFreqPath)
            list.push({ path: root._cpuFreqPath, apply: "cpuFreq", batch: "temp" })
        if (list.length === 0)
            return
        root._tempBatchInFlight = true
        root._tempBatchRemaining = list.length
        root._enqueueSys(list)
    }

    function _enqueueGpuSys() {
        if (!root.active || !root.discoveryReady)
            return
        if (root._gpuBatchInFlight || root._gpuPathDescs.length === 0 || root._sysQueue.length > 0)
            return
        var list = []
        for (let i = 0; i < root._gpuPathDescs.length; ++i) {
            let src = root._gpuPathDescs[i]
            list.push({ path: src.path, apply: "gpu", gpuId: src.gpuId, field: src.field, batch: "gpu" })
        }
        root._gpuBatchInFlight = true
        root._gpuBatchRemaining = list.length
        root._enqueueSys(list)
    }

    function _enqueueSys(list) {
        for (let i = 0; i < list.length; ++i) {
            list[i].gen = root._sysGen
            root._sysQueue.push(list[i])
        }
        root._pumpSysQueue()
    }

    function _pumpSysQueue() {
        if (!root.active || !root.discoveryReady)
            return
        for (let slot = 0; slot < 4; ++slot) {
            if (root._readerBusy[slot])
                continue
            while (root._sysQueue.length > 0 && root._sysQueue[0].gen !== root._sysGen)
                root._sysQueue.shift()
            if (root._sysQueue.length === 0)
                break
            let desc = root._sysQueue.shift()
            let reader = root._readerFor(slot)
            if (!reader)
                continue
            root._readerBusy[slot] = true
            root._readerCurrent[slot] = desc
            reader.path = desc.path
            reader.reload()
        }
    }

    function _sysItemFinished(desc) {
        if (desc.batch === "temp") {
            root._tempBatchRemaining = Math.max(0, root._tempBatchRemaining - 1)
            if (root._tempBatchRemaining === 0)
                root._tempBatchInFlight = false
        } else if (desc.batch === "gpu") {
            root._gpuBatchRemaining = Math.max(0, root._gpuBatchRemaining - 1)
            if (root._gpuBatchRemaining === 0)
                root._gpuBatchInFlight = false
        }
    }

    function _onSysReadDone(slot, text) {
        var desc = root._readerCurrent[slot]
        if (!desc)
            return
        root._readerBusy[slot] = false
        root._readerCurrent[slot] = null
        if (desc.gen === root._sysGen && root.active) {
            if (text !== null && text !== undefined)
                root._applySysValue(desc, text)
            root._sysItemFinished(desc)
        }
        // Never repoint/reload a FileView from inside its own loaded signal:
        // FileView still owns the in-flight reader until the signal returns,
        // so synchronous reuse would orphan the new read. Defer the pump.
        Qt.callLater(root._pumpSysQueue)
    }

    function _findGpu(gpuId) {
        for (let i = 0; i < root._gpuList.length; ++i) {
            if (root._gpuList[i].id === gpuId)
                return root._gpuList[i]
        }
        return null
    }

    function _applySysValue(desc, text) {
        if (desc.apply === "temp") {
            let v = P.parseMillidegreeC(text)
            if (v === null || isNaN(v))
                return
            let sensor = root._tempList[desc.index]
            if (!sensor)
                return
            sensor.value = v
            let gpuChanged = false
            let diskChanged = false
            if (sensor.gpuId) {
                let gpu = root._findGpu(sensor.gpuId)
                if (gpu) { gpu.temperatureC = v; gpuChanged = true }
            }
            if (sensor.diskId) {
                for (let d = 0; d < root._diskList.length; ++d) {
                    if (root._diskList[d].name === sensor.diskId) {
                        root._diskList[d].temperatureC = v
                        diskChanged = true
                        break
                    }
                }
            }
            if (diskChanged)
                root._publishDisks()
            if (gpuChanged)
                root._publishGpus()
            else
                root._publishTemps()
        } else if (desc.apply === "gpu") {
            let g = root._findGpu(desc.gpuId)
            if (!g)
                return
            let n = P.parseSysfsNumber(text)
            if (isNaN(n))
                return
            if (desc.field === "busy") {
                g.gpuUsage = P.clamp(n / 100, 0, 1)
                g.source = "amdgpu"
                g.telemetryError = ""
            } else if (desc.field === "vramUsed") {
                g.vramUsedMiB = Math.max(0, n / 1048576)
            } else if (desc.field === "vramTotal") {
                g.vramTotalMiB = Math.max(0, n / 1048576)
                if (n > 0)
                    g.sharedMemory = false
            } else if (desc.field === "freq") {
                g.frequencyMhz = Math.max(0, n)
            } else {
                return
            }
            root._publishGpus()
        } else if (desc.apply === "power") {
            let pw = root._powerList[desc.index]
            if (!pw)
                return
            let raw = P.parseSysfsNumber(text)
            if (isNaN(raw))
                return
            pw.value = Math.max(0, raw / 1000000)
            if (pw.gpuId) {
                let pg = root._findGpu(pw.gpuId)
                if (pg) {
                    pg.powerWatts = pw.value
                    root._publishGpus()
                    return
                }
            }
            if (pw.isCpu)
                root._cpuPowerW = pw.value
            root._publishPower()
        } else if (desc.apply === "cpuFreq") {
            let n = P.parseSysfsNumber(text)
            if (!isNaN(n) && n > 0)
                root.cpuFrequencyMhz = n / 1000
        }
    }

    function refreshNow() {
        if (!root.active || !root.discoveryReady)
            return
        root.statFile.reload()
        root.meminfoFile.reload()
        root.loadavgFile.reload()
        root.uptimeFile.reload()
        root.diskstatsFile.reload()
        root.netdevFile.reload()
        root._enqueueTemps()
        root._enqueueGpuSys()
    }

    function refreshGpu() {
        if (!root.active || !root.discoveryReady)
            return
        root._enqueueGpuSys()
        if (root._nvidiaPossible && !root._nvidiaUnavailable && !root._nvidiaInFlight && !root.nvidiaProc.running) {
            root._nvidiaNextTry = 0
            root._requestNvidia()
        }
    }

    function refreshMetadata() {
        if (!root.active || !root.discoveryReady)
            return
        root._refreshRoute()
    }

    Component.onDestruction: {
        if (root.active)
            root._deactivate()
    }

    // ------------------------------------------------------------------ Fixed /proc readers
    property FileView statFile: FileView {
        path: "/proc/stat"; printErrors: false
        onLoaded: root._onStat(text())
    }
    property FileView meminfoFile: FileView {
        path: "/proc/meminfo"; printErrors: false
        onLoaded: root._onMeminfo(text())
    }
    property FileView loadavgFile: FileView {
        path: "/proc/loadavg"; printErrors: false
        onLoaded: root._onLoadavg(text())
    }
    property FileView uptimeFile: FileView {
        path: "/proc/uptime"; printErrors: false
        onLoaded: root._onUptime(text())
    }
    property FileView diskstatsFile: FileView {
        path: "/proc/diskstats"; printErrors: false
        onLoaded: root._onDiskstats(text())
    }
    property FileView netdevFile: FileView {
        path: "/proc/net/dev"; printErrors: false
        onLoaded: root._onNetdev(text())
    }
    property FileView routeFile: FileView {
        path: "/proc/net/route"; printErrors: false
        onLoaded: root._onRouteFile(text())
    }
    property FileView cpuinfoFile: FileView {
        path: "/proc/cpuinfo"; printErrors: false
        onLoaded: root._onCpuinfo(text())
    }

    // 4 reusable async readers for discovered sysfs paths.
    property FileView sysReader0: FileView {
        path: ""; printErrors: false
        onLoaded: root._onSysReadDone(0, text())
        onLoadFailed: root._onSysReadDone(0, null)
    }
    property FileView sysReader1: FileView {
        path: ""; printErrors: false
        onLoaded: root._onSysReadDone(1, text())
        onLoadFailed: root._onSysReadDone(1, null)
    }
    property FileView sysReader2: FileView {
        path: ""; printErrors: false
        onLoaded: root._onSysReadDone(2, text())
        onLoadFailed: root._onSysReadDone(2, null)
    }
    property FileView sysReader3: FileView {
        path: ""; printErrors: false
        onLoaded: root._onSysReadDone(3, text())
        onLoadFailed: root._onSysReadDone(3, null)
    }

    // ------------------------------------------------------------------ Aggregated processes
    property Process discoveryProc: Process {
        command: ["sh", "-c", P.discoveryScript()]
        stdout: StdioCollector { id: discoveryOut }
        onExited: function(exitCode, exitStatus) {
            root._onDiscoveryFinished(exitCode, discoveryOut.text)
        }
    }

    property Process nvidiaProc: Process {
        command: ["sh", "-c",
                  "command -v nvidia-smi >/dev/null 2>&1 || exit 127; " +
                  "q=index,name,memory.used,memory.total,utilization.gpu,temperature.gpu,power.draw,clocks.current.graphics; " +
                  "if command -v timeout >/dev/null 2>&1; then " +
                  "exec timeout 4 nvidia-smi --query-gpu=\"$q\" --format=csv,noheader,nounits 2>/dev/null; " +
                  "else exec nvidia-smi --query-gpu=\"$q\" --format=csv,noheader,nounits 2>/dev/null; fi"]
        stdout: StdioCollector { id: nvidiaOut }
        onExited: function(exitCode, exitStatus) {
            root._onNvidiaFinished(exitCode, nvidiaOut.text)
        }
    }

    property Process metadataProc: Process {
        command: ["sh", "-c", P.metadataScript()]
        stdout: StdioCollector { id: metadataOut }
        onExited: function(exitCode, exitStatus) {
            root._onMetadataFinished(exitCode, metadataOut.text)
        }
    }

    property Process processProc: Process {
        // Single aggregated read: /proc/<pid>/stat only, never cmdline/environ.
        command: ["sh", "-c", "cat /proc/[0-9]*/stat 2>/dev/null"]
        stdout: StdioCollector { id: processOut }
        onExited: function(exitCode, exitStatus) {
            root._onProcessesFinished(exitCode, processOut.text)
        }
    }

    // ------------------------------------------------------------------ Timers (all stop when inactive)
    property Timer fastTimer: Timer {
        interval: 1000
        repeat: true
        running: root.active && root.discoveryReady
        triggeredOnStart: true
        onTriggered: root._onFastTick()
    }
    property Timer sysTimer: Timer {
        interval: 2000
        repeat: true
        running: root.active && root.discoveryReady
        triggeredOnStart: true
        onTriggered: root._enqueueTemps()
    }
    property Timer gpuSysTimer: Timer {
        interval: 5000
        repeat: true
        running: root.active && root.discoveryReady && root._gpuSysRequired
        triggeredOnStart: true
        onTriggered: root._enqueueGpuSys()
    }
    property Timer nvidiaTimer: Timer {
        // Hybrid laptops poll less often to reduce dGPU wake-ups.
        interval: root._hybridGpu ? 10000 : 6000
        repeat: true
        running: root.active && root.discoveryReady && root._nvidiaPossible && !root._nvidiaUnavailable
        triggeredOnStart: true
        onTriggered: root._requestNvidia()
    }
    property Timer routeTimer: Timer {
        interval: 15000
        repeat: true
        running: root.active && root.discoveryReady
        triggeredOnStart: true
        onTriggered: root._refreshRoute()
    }
    property Timer processTimer: Timer {
        interval: 3000
        repeat: true
        running: root.active && root.discoveryReady
        triggeredOnStart: true
        onTriggered: root._triggerProcesses()
    }
}
