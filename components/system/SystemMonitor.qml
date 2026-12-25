pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "MonitorParsers.js" as P
import ".."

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
            root._syncDaemonMode()
        } else if (!on && has) {
            delete root._consumers[key]
            root.subscriberCount = Math.max(0, root.subscriberCount - 1)
            root._syncDaemonMode()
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
    property bool _cpuInfoPublished: false

    // ------------------------------------------------------------------ CPU Manager (detailed)
    property bool cpuManagerActive: false
    property bool gpuManagerActive: false
    property bool processesActive: false
    property var cpuInfo: ({
        model: "", vendor: "", vendorId: "", architecture: "",
        family: "", modelId: "", stepping: "", microcode: "",
        packageCount: 0, physicalCores: 0, logicalThreads: 0, threadsPerCore: 0,
        flags: [], flagsText: "", virtualization: "", socketText: "",
        generation: "", numaNodes: [], lscpu: {}
    })
    property var cpuTopology: []
    property var cpuPackages: []
    property var cpuCores: []
    property var cpuCaches: []
    property var cpuCacheSummary: ({
        l1dBytes: 0, l1iBytes: 0, l2Bytes: 0, l3Bytes: 0, l4Bytes: 0,
        l1dInstances: 0, l1iInstances: 0, l2Instances: 0, l3Instances: 0
    })
    property var cpuFreqPolicies: []
    property var cpuBoostState: ({ enabled: null, source: "", intelStatus: "", hwpDynamicBoost: "", amdPstateStatus: "", maxPerfPct: null, minPerfPct: null })
    property var cpuThrottle: ({ packages: [], cores: {}, maxCoreCount: 0, totalCoreTimeMs: 0, available: false })
    property var cpuPowerInfo: ({ watts: null, hwmonWatts: null, voltageV: null, domains: [], limits: [] })
    property var cpuCapabilities: ({
        frequency: false, perCoreFrequency: false, temperature: false,
        perCoreTemperature: false, power: false, voltage: false,
        throttle: false, boost: false, numa: false, hybrid: false
    })
    property var cpuSensors: []

    // ------------------------------------------------------------------ GPU Manager (detailed)
    property var gpuProcesses: []
    property int detailHistoryLength: 300
    property var cpuDetailHistory: ({
        load: [], avgFreq: [], maxFreq: [], temp: [], maxTemp: [],
        power: [], voltage: [], perCore: ({})
    })
    property var gpuDetailHistory: ({})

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
    readonly property bool gpuAvailable: primaryGpu && primaryGpu.gpuUsage !== null && primaryGpu.gpuUsage !== undefined
    readonly property real gpuUsage: root.gpuAvailable ? primaryGpu.gpuUsage : 0
    readonly property string gpuError: root._computeGpuError(root.primaryGpu)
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
    property var _fanList: []
    property var _inList: []
    property string _cpuFreqPath: ""
    property var _cpuFreqPolicyDescs: []
    property var _cpuFreqByCpuStatic: ({})
    property var _cpuFreqPoliciesStatic: []
    property var _cpuTopoStatic: []
    property var _cpuCachesStatic: []
    property var _cpuHybridStatic: ({ p: [], e: [] })
    property var _cpuBoostStatic: ({ enabled: null, source: "" })
    property var _cpuThrottleStatic: ({ packages: [], cores: {}, maxCoreCount: 0, totalCoreTimeMs: 0, available: false })
    property var _numaStatic: []
    property var _raplDomains: []
    property var _archStatic: ""
    property var _lscpuStatic: ({})
    property var _cpuInfoStatic: ({})
    property var _vulkanIcdsStatic: []
    property var _toolsStatic: ({})
    property var _cpuCoresBase: []
    property var _cpuPackagesBase: []
    property var _cpuUsageMap: ({})
    property var _cpuFreqMhz: ({})
    property string _cpuVoltagePath: ""
    property bool _cpuDetailInFlight: false
    property int _cpuDetailRemaining: 0
    property bool _gpuDetailInFlight: false
    property int _gpuDetailRemaining: 0
    property var _gpuPathDescs: []
    property var _nvidiaGpusRef: []
    property bool _discoveryInFlight: false
    property int _discoveryGen: 0
    property int _discoveryRunGen: 0
    property bool _rediscoveryRequested: false
    property var _cpuThrottleLast: ({})

    property real _cpuPowerW: -1
    property bool _nvidiaInFlight: false
    property bool _nvidiaUnavailable: false
    property bool _nvidiaTried: false
    property bool _nvidiaPending: false
    property int _nvidiaFailCount: 0
    property string _nvidiaErrorKey: ""
    readonly property string _nvidiaError: root._nvidiaErrorKey === ""
        ? "" : I18n.t(root._nvidiaErrorKey)
    property real _nvidiaNextTry: 0
    property int _nvidiaGen: 0
    property int _nvidiaRunGen: 0

    property int _nvidiaInfoGen: 0
    property int _nvidiaInfoRunGen: 0
    property bool _nvidiaInfoInFlight: false
    property bool _nvidiaInfoRequested: false
    property bool _nvidiaInfoTried: false
    property bool _nvidiaAppsInFlight: false
    property bool _intelGpuTopInFlight: false
    property var _intelGpuTopGen: 0
    property var _gpuProcessesRaw: []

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
    function setManagerActive(kind, on) {
        var state = on === true
        if (kind === "cpu") {
            if (root.cpuManagerActive === state)
                return
            root.cpuManagerActive = state
            root._syncDaemonMode()
            if (state && root.active && root.discoveryReady) {
                root._publishCpuDetails()
                root._enqueueCpuDetail()
            }
        } else if (kind === "gpu") {
            if (root.gpuManagerActive === state)
                return
            root.gpuManagerActive = state
            root._syncDaemonMode()
            if (state && root.active && root.discoveryReady) {
                root.refreshGpu()
            }
        } else if (kind === "processes") {
            if (root.processesActive === state)
                return
            root.processesActive = state
            root._syncDaemonMode()
        }
    }

    function refreshCpuDetail() {
        if (!root.active || !root.discoveryReady)
            return
        root._enqueueCpuDetail()
    }

    function refreshHardware() {
        if (!root.active)
            return
        if (!root.discoveryReady) {
            root._startDiscovery()
            return
        }
        root._startRediscovery()
        root.refreshNow()
        root.refreshGpu()
    }

    function _activate() {
        root._resetRuntime()
        root._syncDaemonMode()
        if (root.discoveryReady) {
            if (!root._cpuInfoLoaded)
                root.cpuinfoFile.reload()
            root._publishCpuDetails()
            root._publishTemps()
            root._publishPower()
            root._publishGpus()
            if (root.cpuManagerActive)
                root._enqueueCpuDetail()
            if (root.gpuManagerActive) {
                root.refreshGpu()
            }
        } else {
            root._startDiscovery()
        }
    }

    function _deactivate() {
        root._syncDaemonMode()
        root._discoveryGen++
        root._discoveryInFlight = false
        root._rediscoveryRequested = false
        if (root.discoveryOnceProc.running)
            root.discoveryOnceProc.running = false
        root._resetRuntime()
    }

    function _resetRuntime() {
        root._sysGen++
        root._sysQueue = []
        root._tempBatchInFlight = false
        root._tempBatchRemaining = 0
        root._gpuBatchInFlight = false
        root._gpuBatchRemaining = 0
        root._cpuDetailInFlight = false
        root._cpuDetailRemaining = 0

        root._prevCpu = null
        root._cpuPerCore = []
        root._cpuUsageMap = ({})
        root._cpuFreqMhz = ({})
        root.cpuFrequencyMhz = null
        root.cpuDetailHistory = ({
            load: [], avgFreq: [], maxFreq: [], temp: [], maxTemp: [],
            power: [], voltage: [], perCore: ({})
        })
        root.gpuDetailHistory = ({})
        root.gpuProcesses = []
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
        root._nvidiaErrorKey = ""
        root._nvidiaFailCount = 0
        root._nvidiaNextTry = 0
        root._nvidiaInfoGen++
        root._nvidiaInfoInFlight = false
        root._nvidiaInfoRequested = false
        root._nvidiaInfoTried = false
        root._nvidiaAppsInFlight = false
        root._intelGpuTopInFlight = false
    }

    function _startDiscovery() {
        if (!root.active || root.discoveryReady || root._discoveryInFlight)
            return
        root._discoveryInFlight = true
        root._discoveryGen++
        root._discoveryRunGen = root._discoveryGen
        if (root.sysmonDaemonProc.running) {
            root._sendDaemonCmd("discovery")
        } else if (!root.discoveryOnceProc.running) {
            root.discoveryOnceProc.running = true
        }
    }

    function _startRediscovery() {
        if (!root.active || !root.discoveryReady)
            return
        if (root._discoveryInFlight) {
            root._rediscoveryRequested = true
            return
        }
        root._rediscoveryRequested = false
        root._discoveryInFlight = true
        root._discoveryGen++
        root._discoveryRunGen = root._discoveryGen
        if (root.sysmonDaemonProc.running) {
            root._sendDaemonCmd("discovery")
        } else if (!root.discoveryOnceProc.running) {
            root.discoveryOnceProc.running = true
        }
    }

    // ------------------------------------------------------------------ Discovery apply
    function _applyDiscovery(disc) {
        root.pageSize = disc.pagesize > 0 ? disc.pagesize : 4096
        root.clkTck = disc.clkTck > 0 ? disc.clkTck : 100
        if (disc.cpuCount > 0)
            root.cpuCount = disc.cpuCount
        if (disc.cpuModel && String(disc.cpuModel).length > 0)
            root.cpuModel = String(disc.cpuModel)

        var oldTemps = {}
        for (let ot = 0; ot < root._tempList.length; ++ot) {
            let os = root._tempList[ot]
            if (os && os.path)
                oldTemps[os.path] = os.value
        }
        var oldPower = {}
        for (let op = 0; op < root._powerList.length; ++op) {
            let opw = root._powerList[op]
            if (opw && opw.path)
                oldPower[opw.path] = opw.value
        }
        var oldIns = {}
        for (let oi = 0; oi < root._inList.length; ++oi) {
            let oin = root._inList[oi]
            if (oin && oin.path)
                oldIns[oin.path] = oin.value
        }
        var oldGpuById = {}
        var oldGpuByBus = {}
        for (let og = 0; og < root._gpuList.length; ++og) {
            let old = root._gpuList[og]
            if (old.id) oldGpuById[old.id] = old
            if (old.busId) oldGpuByBus[P.normalizeBusId(old.busId)] = old
        }

        var newGpus = disc.gpus || []
        for (let ng = 0; ng < newGpus.length; ++ng) {
            let g = newGpus[ng]
            var old = null
            if (g.busId)
                old = oldGpuByBus[P.normalizeBusId(g.busId)] || null
            if (!old && !g.busId)
                old = oldGpuById[g.id] || null
            if (!old)
                continue
            g.gpuUsage = (old.gpuUsage === undefined ? null : old.gpuUsage)
            g.utilizationMemory = (old.utilizationMemory === undefined ? null : old.utilizationMemory)
            g.memoryBusy = (old.memoryBusy === undefined ? null : old.memoryBusy)
            g.vramUsedMiB = (old.vramUsedMiB === undefined ? null : old.vramUsedMiB)
            if ((g.vramTotalMiB === null || g.vramTotalMiB === undefined)
                    && old.vramTotalMiB !== null && old.vramTotalMiB !== undefined)
                g.vramTotalMiB = old.vramTotalMiB
            g.vramFreeMiB = (old.vramFreeMiB === undefined ? null : old.vramFreeMiB)
            g.gttUsedMiB = (old.gttUsedMiB === undefined ? null : old.gttUsedMiB)
            g.gttTotalMiB = (old.gttTotalMiB === undefined ? null : old.gttTotalMiB)
            g.temperatureC = (old.temperatureC === undefined ? null : old.temperatureC)
            if (g.temperatureCritC === null || g.temperatureCritC === undefined)
                g.temperatureCritC = old.temperatureCritC
            g.powerWatts = (old.powerWatts === undefined ? null : old.powerWatts)
            g.powerLimitW = (old.powerLimitW === undefined ? null : old.powerLimitW)
            g.powerMaxLimitW = (old.powerMaxLimitW === undefined ? null : old.powerMaxLimitW)
            g.powerMinLimitW = (old.powerMinLimitW === undefined ? null : old.powerMinLimitW)
            g.powerDefaultLimitW = (old.powerDefaultLimitW === undefined ? null : old.powerDefaultLimitW)
            g.voltageV = (old.voltageV === undefined ? null : old.voltageV)
            g.frequencyMhz = (old.frequencyMhz === undefined ? null : old.frequencyMhz)
            g.memoryFrequencyMhz = (old.memoryFrequencyMhz === undefined ? null : old.memoryFrequencyMhz)
            g.memoryFrequencyMaxMhz = (old.memoryFrequencyMaxMhz === undefined ? null : old.memoryFrequencyMaxMhz)
            g.fanRpm = (old.fanRpm === undefined ? null : old.fanRpm)
            g.fanPercent = (old.fanPercent === undefined ? null : old.fanPercent)
            g.processes = old.processes || []
            if (!g.driverVersion && old.driverVersion) g.driverVersion = old.driverVersion
            if (old.deviceId === g.deviceId && old.vendorId === g.vendorId
                    && old.architecture)
                g.architecture = old.architecture
            if (old.engineUsage) g.engineUsage = _copyObj(old.engineUsage)
            if (!g.vramVendor && old.vramVendor) g.vramVendor = old.vramVendor
            if (!g.apis) g.apis = []
            if (g.apis.length === 0 && old.apis) g.apis = old.apis
            if (g.vendor === "nvidia" && old.nvidiaIndex !== undefined)
                g.nvidiaIndex = old.nvidiaIndex
            if (!g.uuid && old.uuid) g.uuid = old.uuid
            if (!g.vbios && old.vbios) g.vbios = old.vbios
            if (g.paths) {
                if (!g.paths.sclk && old.paths && old.paths.sclk) g.paths.sclk = old.paths.sclk
                if (!g.paths.mclk && old.paths && old.paths.mclk) g.paths.mclk = old.paths.mclk
            }
        }
        root._gpuList = newGpus
        root._diskList = disc.blocks || []
        root._auxList = disc.auxBlocks || []
        root._tempList = disc.temps || []
        for (let nt = 0; nt < root._tempList.length; ++nt) {
            let ns = root._tempList[nt]
            if (ns.path && oldTemps[ns.path] !== undefined)
                ns.value = oldTemps[ns.path]
        }
        root._powerList = disc.powers || []
        for (let np = 0; np < root._powerList.length; ++np) {
            let npw = root._powerList[np]
            if (npw.path && oldPower[npw.path] !== undefined)
                npw.value = oldPower[npw.path]
        }
        root._fanList = disc.fans || []
        root._inList = disc.ins || []
        for (let ni = 0; ni < root._inList.length; ++ni) {
            let nin = root._inList[ni]
            if (nin.path && oldIns[nin.path] !== undefined)
                nin.value = oldIns[nin.path]
        }
        root._cpuFreqPath = disc.cpuFreqPath || ""
        root._cpuTempPath = disc.cpuTempPath || ""
        root._cpuTopoStatic = disc.cpuTopology || []
        root._cpuCachesStatic = disc.cpuCaches || []
        root._cpuFreqPoliciesStatic = disc.cpuFreqPolicies || []
        root._cpuFreqByCpuStatic = disc.cpuFreqByCpu || {}
        root._cpuHybridStatic = disc.cpuHybrid || { p: [], e: [] }
        root._cpuBoostStatic = disc.cpuBoostState || { enabled: null, source: "" }
        root._cpuThrottleStatic = disc.cpuThrottle || { packages: [], cores: {}, maxCoreCount: 0, totalCoreTimeMs: 0, available: false }
        root._numaStatic = disc.numaNodes || []
        root._raplDomains = disc.raplDomains || []
        root._archStatic = disc.arch || ""
        root._lscpuStatic = disc.lscpu || {}
        root._vulkanIcdsStatic = disc.vulkanIcds || []
        root._toolsStatic = disc.tools || {}
        root._cpuVoltagePath = disc.cpuVoltagePath || ""

        var freshFreq = {}
        for (let fk in root._cpuFreqByCpuStatic) {
            if (!Object.prototype.hasOwnProperty.call(root._cpuFreqByCpuStatic, fk))
                continue
            let fb = root._cpuFreqByCpuStatic[fk]
            if (fb && fb.curMhz !== null && fb.curMhz !== undefined)
                freshFreq[Number(fk)] = fb.curMhz
        }
        root._cpuFreqMhz = freshFreq

        var cpuDescs = []
        var pols = root._cpuFreqPoliciesStatic
        for (let pi = 0; pi < pols.length; ++pi) {
            let pol = pols[pi]
            if (pol.curPath) {
                cpuDescs.push({
                    path: pol.curPath,
                    apply: "cpuFreqPolicy",
                    policyKey: pol.key,
                    cpus: (pol.cpus || []).slice(),
                    batch: "cpuDetail"
                })
            }
        }
        root._cpuFreqPolicyDescs = cpuDescs

        var gpuDescs = []
        for (let g = 0; g < root._gpuList.length; ++g) {
            let gpu = root._gpuList[g]
            let keys = ["busy", "memBusy", "vramUsed", "vramTotal",
                        "gttUsed", "gttTotal", "sclk", "mclk", "freq", "fan"]
            for (let k = 0; k < keys.length; ++k) {
                let key = keys[k]
                if (gpu.paths && gpu.paths[key])
                    gpuDescs.push({
                        path: gpu.paths[key],
                        apply: "gpu",
                        gpuId: gpu.id,
                        field: key,
                        batch: "gpu"
                    })
            }
        }
        root._gpuPathDescs = gpuDescs
        root._nvidiaKernel = disc.nvidiaKernel === true
        root._nvidiaPossible = root._nvidiaKernel
        for (let i = 0; i < root._gpuList.length; ++i) {
            if (root._gpuList[i].vendor === "nvidia")
                root._nvidiaPossible = true
        }

        root._publishCpuStatic()
        root._publishTemps()
        root._publishPower()
        root._publishDisks()
        root._publishAuxDisks()
        root._publishGpus()
        root.discoveryReady = true
        if (!root._cpuInfoLoaded && root.active)
            root.cpuinfoFile.reload()
        if (root.active) {
            if (root.cpuManagerActive)
                root._enqueueCpuDetail()
            if (root.gpuManagerActive) {
                root.refreshGpu()
            }
        }
    }

    // ------------------------------------------------------------------ CPU Manager publishers
    function _trimStr(v) {
        return String(v === undefined || v === null ? "" : v).trim()
    }

    function _copyObj(src) {
        var out = {}
        if (!src)
            return out
        for (var k in src) {
            if (Object.prototype.hasOwnProperty.call(src, k))
                out[k] = src[k]
        }
        return out
    }

    function _parseLscpuCacheBytes(v) {
        var s = _trimStr(v)
        var m = s.match(/(\d+(?:\.\d+)?)\s*([KMGTP]?i?B)/i)
        if (!m)
            return 0
        var n = parseFloat(m[1])
        if (isNaN(n))
            return 0
        var u = String(m[2] || "").toUpperCase()
        var mult = 1
        if (u.indexOf("K") === 0) mult = 1024
        else if (u.indexOf("M") === 0) mult = 1048576
        else if (u.indexOf("G") === 0) mult = 1073741824
        else if (u.indexOf("T") === 0) mult = 1099511627776
        return n * mult
    }

    function _parseLscpuCacheInstances(v) {
        var m = _trimStr(v).match(/\((\d+)/)
        return m ? parseInt(m[1], 10) || 0 : 0
    }

    function _coreTypeOrder(t) {
        if (t === "p" || t === "performance") return 0
        if (t === "standard") return 1
        return 2
    }

    function _classifyCoreTypes(cores, hybrid, vendor) {
        var pMap = {}
        var eMap = {}
        var hp = (hybrid && hybrid.p) || []
        var he = (hybrid && hybrid.e) || []
        for (var i = 0; i < hp.length; ++i) pMap[hp[i]] = true
        for (var j = 0; j < he.length; ++j) eMap[he[j]] = true
        var anyHybrid = hp.length > 0 || he.length > 0
        var capMin = null, capMax = null
        var freqMin = null, freqMax = null
        for (var c = 0; c < cores.length; ++c) {
            var core = cores[c]
            if (core.capacity !== null && core.capacity !== undefined && core.capacity > 0) {
                if (capMin === null || core.capacity < capMin) capMin = core.capacity
                if (capMax === null || core.capacity > capMax) capMax = core.capacity
            }
            if (core.maxFreqMhz !== null && core.maxFreqMhz !== undefined && core.maxFreqMhz > 0) {
                if (freqMin === null || core.maxFreqMhz < freqMin) freqMin = core.maxFreqMhz
                if (freqMax === null || core.maxFreqMhz > freqMax) freqMax = core.maxFreqMhz
            }
        }
        var useCap = !anyHybrid && capMin !== null && capMax !== null && capMin > 0
                && capMax / capMin >= 1.08
        var useFreq = !anyHybrid && !useCap && freqMin !== null && freqMax !== null && freqMin > 0
                && freqMax / freqMin >= 1.12
        var intel = _trimStr(vendor).toLowerCase().indexOf("intel") >= 0
        for (var k = 0; k < cores.length; ++k) {
            var co = cores[k]
            co.type = "standard"
            if (anyHybrid) {
                var isP = false, isE = false
                for (var t = 0; t < co.cpus.length; ++t) {
                    if (pMap[co.cpus[t]]) isP = true
                    if (eMap[co.cpus[t]]) isE = true
                }
                if (isP)
                    co.type = "p"
                else if (isE)
                    co.type = "e"
            } else if (useCap) {
                if (co.capacity >= capMax * 0.97)
                    co.type = intel ? "p" : "performance"
                else if (co.capacity <= capMin * 1.03)
                    co.type = intel ? "e" : "efficiency"
            } else if (useFreq) {
                if (co.maxFreqMhz >= freqMax * 0.97)
                    co.type = intel ? "p" : "performance"
                else if (co.maxFreqMhz <= freqMin * 1.03)
                    co.type = intel ? "e" : "efficiency"
            }
        }
    }

    function _publishCpuStatic() {
        var info = root._cpuInfoStatic || {}
        var lscpu = root._lscpuStatic || {}
        var topo = (root._cpuTopoStatic || []).slice()
        var hwCount = root.cpuCount > 0 ? root.cpuCount : (info.cores || 0)

        if (topo.length === 0 && (hwCount > 0 || (info.perProcessor && info.perProcessor.length > 0))) {
            var per = info.perProcessor || []
            var count = Math.max(hwCount, per.length)
            for (var fi = 0; fi < count; ++fi) {
                var pp = null, pc = null
                for (var pj = 0; pj < per.length; ++pj) {
                    if (per[pj].processor === fi) {
                        if (per[pj].physicalId !== undefined)
                            pp = parseInt(per[pj].physicalId, 10)
                        if (per[pj].coreId !== undefined)
                            pc = parseInt(per[pj].coreId, 10)
                        break
                    }
                }
                topo.push({
                    cpu: fi,
                    packageId: isNaN(pp) || pp === null ? 0 : pp,
                    coreId: isNaN(pc) || pc === null ? fi : pc,
                    dieId: 0, clusterId: 0,
                    siblings: [fi], coreCpus: [fi],
                    coreTypeRaw: "", capacity: null, online: true
                })
            }
        }
        topo.sort(function(a, b) { return a.cpu - b.cpu })

        var vendorRaw = info.vendor || P.normalizeCpuVendor(lscpu["Vendor ID"] || "", info.implementer || "")
        var vendor = P.normalizeCpuVendor(vendorRaw, info.implementer || "")
        if (vendor === "Unknown" && lscpu["Vendor ID"])
            vendor = P.normalizeCpuVendor(lscpu["Vendor ID"], "")

        var coreMap = {}
        var coreList = []
        for (var ti = 0; ti < topo.length; ++ti) {
            var tp = topo[ti]
            var key = tp.packageId + ":" + tp.dieId + ":" + tp.coreId
            var core = coreMap[key]
            if (!core) {
                core = {
                    key: key,
                    packageId: tp.packageId,
                    dieId: tp.dieId,
                    clusterId: tp.clusterId,
                    coreId: tp.coreId,
                    cpus: [],
                    online: false,
                    capacity: null,
                    maxFreqMhz: null,
                    minFreqMhz: null,
                    baseFreqMhz: null,
                    type: "standard"
                }
                coreMap[key] = core
                coreList.push(core)
            }
            core.cpus.push(tp.cpu)
            core.online = core.online || tp.online
            if (tp.capacity !== null && tp.capacity !== undefined && !isNaN(tp.capacity))
                core.capacity = (core.capacity === null) ? tp.capacity : Math.max(core.capacity, tp.capacity)
            var fb = root._cpuFreqByCpuStatic[tp.cpu]
            if (fb) {
                if (fb.maxMhz !== null && fb.maxMhz !== undefined)
                    core.maxFreqMhz = (core.maxFreqMhz === null) ? fb.maxMhz : Math.max(core.maxFreqMhz, fb.maxMhz)
                if (fb.minMhz !== null && fb.minMhz !== undefined)
                    core.minFreqMhz = (core.minFreqMhz === null) ? fb.minMhz : Math.min(core.minFreqMhz, fb.minMhz)
                if (fb.baseMhz !== null && fb.baseMhz !== undefined)
                    core.baseFreqMhz = (core.baseFreqMhz === null) ? fb.baseMhz : Math.max(core.baseFreqMhz, fb.baseMhz)
            }
        }
        for (var ci = 0; ci < coreList.length; ++ci)
            coreList[ci].cpus.sort(function(a, b) { return a - b })

        _classifyCoreTypes(coreList, root._cpuHybridStatic || { p: [], e: [] }, vendor)

        var pkgIds = {}
        for (var pk = 0; pk < coreList.length; ++pk)
            pkgIds[coreList[pk].packageId] = true
        var pkgIdList = []
        for (var pkId in pkgIds) {
            if (Object.prototype.hasOwnProperty.call(pkgIds, pkId))
                pkgIdList.push(parseInt(pkId, 10))
        }
        pkgIdList.sort(function(a, b) { return a - b })

        var coresBase = []
        var packagesBase = []
        var globalIndex = 0
        for (var pi2 = 0; pi2 < pkgIdList.length; ++pi2) {
            var pid = pkgIdList[pi2]
            var pkgCores = []
            for (var pc2 = 0; pc2 < coreList.length; ++pc2) {
                if (coreList[pc2].packageId === pid)
                    pkgCores.push(coreList[pc2])
            }
            pkgCores.sort(function(a, b) {
                var ao = _coreTypeOrder(a.type)
                var bo = _coreTypeOrder(b.type)
                if (ao !== bo) return ao - bo
                return a.coreId - b.coreId
            })
            var pkgCpuList = []
            var pkgCoreIds = []
            for (var pci = 0; pci < pkgCores.length; ++pci) {
                var c2 = pkgCores[pci]
                c2.index = globalIndex++
                c2.packageCoreIndex = pci
                c2.id = "cpu-pkg" + pid + "-core" + c2.coreId
                c2.threadCount = c2.cpus.length
                c2.coreLabel = (c2.type === "p" || c2.type === "performance" ? "P"
                        : (c2.type === "e" || c2.type === "efficiency" ? "E" : "C")) + pci
                coresBase.push(c2)
                pkgCoreIds.push(c2.id)
                for (var pcj = 0; pcj < c2.cpus.length; ++pcj)
                    pkgCpuList.push(c2.cpus[pcj])
            }
            pkgCpuList.sort(function(a, b) { return a - b })
            packagesBase.push({
                id: pid,
                index: pi2,
                name: "Package " + pid,
                coreIds: pkgCoreIds,
                coreCount: pkgCores.length,
                threadCount: pkgCpuList.length,
                cpus: pkgCpuList,
                online: true,
                model: _trimStr(info.model || lscpu["Model name"]) || root.cpuModel || ""
            })
        }
        root._cpuCoresBase = coresBase
        root._cpuPackagesBase = packagesBase

        var summary = {
            l1dBytes: 0, l1iBytes: 0, l2Bytes: 0, l3Bytes: 0, l4Bytes: 0,
            l1dInstances: 0, l1iInstances: 0, l2Instances: 0, l3Instances: 0
        }
        var caches = root._cpuCachesStatic || []
        for (var ca = 0; ca < caches.length; ++ca) {
            var cc = caches[ca]
            var lvl = Number(cc.level) || 0
            var typ = _trimStr(cc.type).toLowerCase()
            var sz = Number(cc.sizeBytes) || 0
            if (lvl === 1 && typ.indexOf("data") >= 0) {
                summary.l1dBytes += sz; summary.l1dInstances++
            } else if (lvl === 1 && typ.indexOf("inst") >= 0) {
                summary.l1iBytes += sz; summary.l1iInstances++
            } else if (lvl === 2) {
                summary.l2Bytes += sz; summary.l2Instances++
            } else if (lvl === 3) {
                summary.l3Bytes += sz; summary.l3Instances++
            } else if (lvl >= 4) {
                summary.l4Bytes += sz
            }
        }
        if (summary.l1dBytes + summary.l1iBytes + summary.l2Bytes + summary.l3Bytes === 0) {
            summary.l1dBytes = _parseLscpuCacheBytes(lscpu["L1d cache"])
            summary.l1dInstances = _parseLscpuCacheInstances(lscpu["L1d cache"])
            summary.l1iBytes = _parseLscpuCacheBytes(lscpu["L1i cache"])
            summary.l1iInstances = _parseLscpuCacheInstances(lscpu["L1i cache"])
            summary.l2Bytes = _parseLscpuCacheBytes(lscpu["L2 cache"])
            summary.l2Instances = _parseLscpuCacheInstances(lscpu["L2 cache"])
            summary.l3Bytes = _parseLscpuCacheBytes(lscpu["L3 cache"])
            summary.l3Instances = _parseLscpuCacheInstances(lscpu["L3 cache"])
        }
        root.cpuCaches = caches
        root.cpuCacheSummary = summary

        var flags = info.flags || []
        if ((!flags || flags.length === 0) && lscpu["Flags"])
            flags = _trimStr(lscpu["Flags"]).split(/\s+/)
        var onlineThreads = 0
        for (var ot2 = 0; ot2 < topo.length; ++ot2)
            if (topo[ot2].online) onlineThreads++

        var cacheLscpuText = []
        if (lscpu["L1d cache"]) cacheLscpuText.push("L1d " + _trimStr(lscpu["L1d cache"]))
        if (lscpu["L1i cache"]) cacheLscpuText.push("L1i " + _trimStr(lscpu["L1i cache"]))
        if (lscpu["L2 cache"]) cacheLscpuText.push("L2 " + _trimStr(lscpu["L2 cache"]))
        if (lscpu["L3 cache"]) cacheLscpuText.push("L3 " + _trimStr(lscpu["L3 cache"]))

        var cpuInfoObj = {
            model: _trimStr(info.model || lscpu["Model name"]) || root.cpuModel || "",
            vendor: vendor === "Unknown" ? "" : vendor,
            vendorId: _trimStr(info.vendorId || lscpu["Vendor ID"]),
            architecture: _trimStr(root._archStatic || lscpu["Architecture"] || info.architecture),
            family: _trimStr(info.family || lscpu["CPU family"]),
            modelId: _trimStr(info.modelId || lscpu["Model"]),
            stepping: _trimStr(info.stepping || lscpu["Stepping"]),
            microcode: _trimStr(info.microcode),
            generation: "",
            packageCount: packagesBase.length,
            physicalCores: coresBase.length,
            logicalThreads: onlineThreads > 0 ? onlineThreads : topo.length,
            threadsPerCore: coresBase.length > 0 ? (topo.length / coresBase.length) : 0,
            flags: flags,
            flagsText: flags.join(" "),
            virtualization: "",
            socketText: "",
            lscpuCacheText: cacheLscpuText.join(" · "),
            numaNodes: root._numaStatic || [],
            lscpu: lscpu
        }
        cpuInfoObj.virtualization = root._cpuInfoVirtualizationText(cpuInfoObj)
        cpuInfoObj.socketText = root._cpuInfoSocketText(cpuInfoObj)
        root.cpuInfo = cpuInfoObj
        root._cpuInfoPublished = true
        root.cpuTopology = topo
        root.cpuBoostState = root._cpuBoostStatic || { enabled: null, source: "" }
        root.cpuThrottle = root._cpuThrottleStatic || {
            packages: [], cores: {}, maxCoreCount: 0, totalCoreTimeMs: 0, available: false
        }

        // Prefill current frequencies from discovery snapshot when runtime map is empty.
        for (var fkey in root._cpuFreqByCpuStatic) {
            if (!Object.prototype.hasOwnProperty.call(root._cpuFreqByCpuStatic, fkey))
                continue
            var fobj = root._cpuFreqByCpuStatic[fkey]
            if ((root._cpuFreqMhz[Number(fkey)] === undefined || root._cpuFreqMhz[Number(fkey)] === null)
                    && fobj && fobj.curMhz !== null && fobj.curMhz !== undefined)
                root._cpuFreqMhz[Number(fkey)] = fobj.curMhz
        }
        root._publishCpuDetails()
    }

    function _cpuInfoVirtualizationText(info) {
        var flags = (info && info.flags) || []
        var flagsLower = flags.join(" ").toLowerCase()
        var virtParts = []
        if (flagsLower.indexOf("vmx") >= 0) virtParts.push("Intel VT-x")
        if (flagsLower.indexOf("svm") >= 0) virtParts.push("AMD-V")
        if (flagsLower.indexOf("hypervisor") >= 0)
            virtParts.push(I18n.t("system.systemmonitor.hypervisor_vm"))
        var lscpuMap = (info && info.lscpu) || ({})
        var lvirt = _trimStr(lscpuMap["Virtualization"] || "")
        if (lvirt && virtParts.join(" ").indexOf(lvirt) < 0)
            virtParts.push(lvirt)
        return virtParts.length > 0 ? virtParts.join(" · ")
            : I18n.t("audiocontrolpopup.unavailable")
    }

    function _cpuInfoSocketText(info) {
        var lscpuMap = (info && info.lscpu) || ({})
        if (lscpuMap["Socket(s)"])
            return I18n.t("system.systemmonitor.socket_count", {
                value: String(_trimStr(lscpuMap["Socket(s)"]))
            })
        return I18n.t("system.systemmonitor.package_count", {
            value: Number(info && info.packageCount) || 0
        })
    }

    function _publishCpuDetails() {
        var coresBase = root._cpuCoresBase || []
        var sensors = root._tempList || []
        var coreSensorByCoreId = {}
        var coreIdCounts = {}
        for (var cbc = 0; cbc < coresBase.length; ++cbc) {
            var cidKey = coresBase[cbc].coreId
            coreIdCounts[cidKey] = (coreIdCounts[cidKey] || 0) + 1
        }
        var pkgSensorById = {}
        for (var si = 0; si < sensors.length; ++si) {
            var s = sensors[si]
            if (!s || s.isCpuSensor !== true)
                continue
            if (s.sensorKind === "core") {
                var m = _trimStr(s.label).match(/(?:core|ядро)\s*#?\s*(\d+)/i)
                if (!m) m = _trimStr(s.label).match(/(\d+)/)
                if (m) {
                    var num = parseInt(m[1], 10)
                    if (!isNaN(num) && coreSensorByCoreId[num] === undefined
                            && coreIdCounts[num] === 1)
                        coreSensorByCoreId[num] = s
                }
            } else if (s.sensorKind === "package") {
                var mp = _trimStr(s.label).match(/(?:package|пакет)(?:\s*id)?\s*(\d+)/i)
                if (mp) {
                    var pid = parseInt(mp[1], 10)
                    if (!isNaN(pid) && pkgSensorById[pid] === undefined)
                        pkgSensorById[pid] = s
                }
            }
        }
        var usageMap = root._cpuUsageMap || {}
        var freqMap = root._cpuFreqMhz || {}
        var coresOut = []
        for (var ci = 0; ci < coresBase.length; ++ci) {
            var cb = coresBase[ci]
            var c = {
                id: cb.id, key: cb.key, index: cb.index, packageCoreIndex: cb.packageCoreIndex,
                packageId: cb.packageId, dieId: cb.dieId, clusterId: cb.clusterId, coreId: cb.coreId,
                coreLabel: cb.coreLabel, type: cb.type,
                cpus: cb.cpus.slice(), threadCount: cb.cpus.length, online: cb.online,
                capacity: cb.capacity, maxFreqMhz: cb.maxFreqMhz, minFreqMhz: cb.minFreqMhz,
                baseFreqMhz: cb.baseFreqMhz,
                usage: null, frequencyMhz: null, frequencyMaxMhz: null,
                temperatureC: null, temperatureLabel: "", temperatureCritC: null,
                threads: []
            }
            var sumUse = 0, useCount = 0
            var sumFreq = 0, freqCount = 0, maxFreq = null
            for (var ti = 0; ti < cb.cpus.length; ++ti) {
                var cpuId = cb.cpus[ti]
                var u = usageMap[cpuId]
                if (u === undefined || u === null || u < 0) u = null
                var f = freqMap[cpuId]
                if (f === undefined || f === null || !(f > 0)) f = null
                c.threads.push({ cpu: cpuId, usage: u, frequencyMhz: f })
                if (u !== null) { sumUse += u; useCount++ }
                if (f !== null) {
                    sumFreq += f; freqCount++
                    if (maxFreq === null || f > maxFreq) maxFreq = f
                }
            }
            c.usage = useCount > 0 ? sumUse / useCount : null
            c.frequencyMhz = freqCount > 0 ? sumFreq / freqCount : null
            c.frequencyMaxMhz = maxFreq
            var cs = coreSensorByCoreId[cb.coreId]
            if (cs && cs.value !== null && cs.value !== undefined) {
                c.temperatureC = cs.value
                c.temperatureLabel = root._sensorDisplayLabel(cs)
                c.temperatureCritC = cs.critC !== undefined ? cs.critC : null
            }
            coresOut.push(c)
        }

        var polsIn = root._cpuFreqPoliciesStatic || []
        var policiesOut = []
        for (var pi = 0; pi < polsIn.length; ++pi) {
            var ps = polsIn[pi]
            var pol = _copyObj(ps)
            pol.cpus = (ps.cpus || []).slice()
            var fsum = 0, fcnt = 0
            for (var pf = 0; pf < pol.cpus.length; ++pf) {
                var cfv = freqMap[pol.cpus[pf]]
                if (cfv !== undefined && cfv !== null && cfv > 0) { fsum += cfv; fcnt++ }
            }
            if (fcnt > 0)
                pol.currentMhz = fsum / fcnt
            else
                pol.currentMhz = ps.curMhz !== undefined ? ps.curMhz : null
            policiesOut.push(pol)
        }

        var pkgsBase = root._cpuPackagesBase || []
        var pkgsOut = []
        for (var pbi = 0; pbi < pkgsBase.length; ++pbi) {
            var pb = pkgsBase[pbi]
            var pkg = _copyObj(pb)
            pkg.name = I18n.t("system.cpumanagertab.package_value", { id: pb.id })
            pkg.coreIds = (pb.coreIds || []).slice()
            pkg.cpus = (pb.cpus || []).slice()
            var pkgCores = coresOut.filter(function(co) { return co.packageId === pb.id })
            var pUseSum = 0, pUseCnt = 0
            var pFsum = 0, pFcnt = 0
            var pMaxFreq = null
            var pMinFreq = null
            var typeCounts = { p: 0, e: 0, performance: 0, efficiency: 0, standard: 0 }
            for (var pc = 0; pc < pkgCores.length; ++pc) {
                var co = pkgCores[pc]
                if (typeCounts[co.type] !== undefined) typeCounts[co.type]++
                if (co.usage !== null) { pUseSum += co.usage; pUseCnt++ }
                if (co.frequencyMhz !== null) { pFsum += co.frequencyMhz; pFcnt++ }
                if (co.frequencyMaxMhz !== null && (pMaxFreq === null || co.frequencyMaxMhz > pMaxFreq))
                    pMaxFreq = co.frequencyMaxMhz
                if (co.minFreqMhz !== null && co.minFreqMhz !== undefined
                        && (pMinFreq === null || co.minFreqMhz < pMinFreq))
                    pMinFreq = co.minFreqMhz
            }
            pkg.usage = pUseCnt > 0 ? pUseSum / pUseCnt : null
            pkg.frequencyMhz = pFcnt > 0 ? pFsum / pFcnt : null
            pkg.frequencyMaxMhz = pMaxFreq
            pkg.minFreqMhz = pMinFreq
            pkg.typeCounts = typeCounts
            var firstPol = null
            for (var ppi = 0; ppi < policiesOut.length; ++ppi) {
                if (policiesOut[ppi].cpus.indexOf(pb.cpus[0]) >= 0) { firstPol = policiesOut[ppi]; break }
            }
            if (!firstPol && policiesOut.length > 0)
                firstPol = policiesOut[0]
            pkg.governor = firstPol ? firstPol.governor : ""
            pkg.driver = firstPol ? firstPol.driver : ""
            pkg.minLimitMhz = firstPol ? firstPol.scalingMinMhz : (firstPol ? firstPol.minMhz : null)
            pkg.maxLimitMhz = firstPol ? firstPol.scalingMaxMhz : (firstPol ? firstPol.maxMhz : null)
            var pTempSensor = pkgSensorById[pb.id]
            if (!pTempSensor && pkgsBase.length === 1) {
                for (var ts = 0; ts < sensors.length; ++ts) {
                    if (sensors[ts].isCpuSensor === true && sensors[ts].sensorKind === "package") {
                        pTempSensor = sensors[ts]; break
                    }
                }
            }
            pkg.temperatureC = pTempSensor && pTempSensor.value !== null && pTempSensor.value !== undefined
                    ? pTempSensor.value : null
            pkg.temperatureCritC = pTempSensor && pTempSensor.critC !== undefined ? pTempSensor.critC : null
            pkgsOut.push(pkg)
        }

        var sensOut = []
        var maxTemp = null
        for (var sj = 0; sj < sensors.length; ++sj) {
            var ss = sensors[sj]
            if (!ss || ss.isCpuSensor !== true)
                continue
            var val = (ss.value === undefined ? null : ss.value)
            if (val !== null && (maxTemp === null || val > maxTemp))
                maxTemp = val
            sensOut.push({
                path: ss.path, label: root._sensorDisplayLabel(ss), value: val,
                kind: ss.sensorKind || "other",
                hwmonName: ss.hwmonName || "", source: ss.source || "",
                critC: (ss.critC === undefined ? null : ss.critC)
            })
        }
        var kindOrder = { package: 0, ccd: 1, core: 2, soc: 3, other: 4 }
        sensOut.sort(function(a, b) {
            var ao = kindOrder[a.kind] !== undefined ? kindOrder[a.kind] : 9
            var bo = kindOrder[b.kind] !== undefined ? kindOrder[b.kind] : 9
            if (ao !== bo) return ao - bo
            return String(a.label) < String(b.label) ? -1 : (String(a.label) > String(b.label) ? 1 : 0)
        })

        // ---- Power / voltage / limits / throttle
        var domainsOut = []
        var limitsOut = []
        var pkgBest = {}
        var rapl = root._raplDomains || []
        for (var ri = 0; ri < rapl.length; ++ri) {
            var rd = rapl[ri]
            var dd = {
                id: rd.id, name: rd.name, readable: rd.readable === true,
                energyPath: rd.energyPath, watts: (rd.watts === undefined ? null : rd.watts),
                powerLimitW: (rd.powerLimitW === undefined ? null : rd.powerLimitW),
                maxPowerW: (rd.maxPowerW === undefined ? null : rd.maxPowerW),
                constraint: rd.constraint || ""
            }
            domainsOut.push(dd)
            if (dd.powerLimitW !== null || dd.maxPowerW !== null || dd.readable) {
                limitsOut.push({
                    id: dd.id, name: dd.name, readable: dd.readable,
                    powerLimitW: dd.powerLimitW, maxPowerW: dd.maxPowerW,
                    constraint: dd.constraint
                })
            }
            if (/^package/i.test(_trimStr(rd.name))) {
                var isMmio = _trimStr(rd.id).toLowerCase().indexOf("mmio") >= 0
                var curBest = pkgBest[rd.name]
                if (!curBest || (!isMmio && curBest.isMmio))
                    pkgBest[rd.name] = { isMmio: isMmio, watts: rd.watts }
            }
        }
        var raplPkgWatts = null
        var raplSum = 0
        var raplCnt = 0
        for (var pn in pkgBest) {
            if (!Object.prototype.hasOwnProperty.call(pkgBest, pn))
                continue
            var pbv = pkgBest[pn]
            if (pbv && pbv.watts !== null && pbv.watts !== undefined && isFinite(pbv.watts)) {
                raplSum += pbv.watts
                raplCnt++
            }
        }
        if (raplCnt > 0)
            raplPkgWatts = raplSum
        var hwmonWatts = null
        var powerList = root._powerList || []
        for (var pw = 0; pw < powerList.length; ++pw) {
            var pws = powerList[pw]
            if (pws.isCpuSensor === true && pws.value !== null && pws.value !== undefined) {
                hwmonWatts = pws.value
                break
            }
        }
        var totalWatts = raplPkgWatts !== null ? raplPkgWatts : hwmonWatts
        var voltageV = null
        var insList = root._inList || []
        for (var vi = 0; vi < insList.length; ++vi) {
            var vin = insList[vi]
            if (vin.isCpu === true && vin.value !== null && vin.value !== undefined && vin.value > 0) {
                voltageV = vin.value / 1000
                break
            }
        }
        var powerInfo = {
            watts: totalWatts,
            hwmonWatts: hwmonWatts,
            voltageV: voltageV,
            domains: domainsOut,
            limits: limitsOut
        }

        // ---- Capabilities (based on real discovered paths / sources)
        var capFrequency = false
        var capPerCoreFreq = false
        for (var piF = 0; piF < policiesOut.length; ++piF) {
            if (policiesOut[piF].curPath) {
                capFrequency = true
                capPerCoreFreq = true
                break
            }
        }
        if (!capFrequency) {
            for (var fk2 in freqMap) {
                if (Object.prototype.hasOwnProperty.call(freqMap, fk2)
                        && freqMap[fk2] !== null && freqMap[fk2] !== undefined) {
                    capFrequency = true
                    break
                }
            }
        }
        var capTemp = sensOut.length > 0
        var capCoreTemp = false
        for (var ct = 0; ct < sensOut.length; ++ct) {
            if (sensOut[ct].kind === "core") { capCoreTemp = true; break }
        }
        var capPower = false
        for (var rp = 0; rp < rapl.length; ++rp) {
            if (rapl[rp].readable === true) { capPower = true; break }
        }
        if (!capPower) {
            for (var ppw = 0; ppw < powerList.length; ++ppw) {
                if (powerList[ppw].isCpuSensor === true && powerList[ppw].path) {
                    capPower = true; break
                }
            }
        }
        var capVoltage = _trimStr(root._cpuVoltagePath).length > 0
        if (!capVoltage) {
            for (var vin2 = 0; vin2 < insList.length; ++vin2) {
                if (insList[vin2].isCpu === true && insList[vin2].path) { capVoltage = true; break }
            }
        }
        var anyHybridCore = false
        for (var hc2 = 0; hc2 < coresOut.length; ++hc2) {
            var ct2 = coresOut[hc2].type
            if (ct2 === "p" || ct2 === "e" || ct2 === "performance" || ct2 === "efficiency") {
                anyHybridCore = true; break
            }
        }
        var caps = {
            frequency: capFrequency,
            perCoreFrequency: capPerCoreFreq,
            temperature: capTemp,
            perCoreTemperature: capCoreTemp,
            power: capPower,
            voltage: capVoltage,
            throttle: !!(root._cpuThrottleStatic && root._cpuThrottleStatic.available),
            boost: !!(root._cpuBoostStatic && root._cpuBoostStatic.enabled !== null),
            numa: (root._numaStatic || []).length > 0,
            hybrid: anyHybridCore
        }

        if (root._cpuInfoPublished && root.cpuInfo && typeof root.cpuInfo === "object") {
            var ci = _copyObj(root.cpuInfo)
            ci.virtualization = root._cpuInfoVirtualizationText(ci)
            ci.socketText = root._cpuInfoSocketText(ci)
            root.cpuInfo = ci
        }
        root.cpuCores = coresOut
        root.cpuPackages = pkgsOut
        root.cpuFreqPolicies = policiesOut
        root.cpuSensors = sensOut
        root.cpuPowerInfo = powerInfo
        root.cpuCapabilities = caps
    }

    // ------------------------------------------------------------------ Publish helpers
    function _blankGpu() {
        return {
            id: "", cardId: "", vendor: "none", vendorId: "", deviceId: "", driver: "",
            busId: "", devPath: "", name: "", pciModel: "", architecture: "",
            vendorLabel: "", source: "none", sharedMemory: false, gpuType: "unknown",
            driverVersion: "", gpuUsage: null, utilizationMemory: null, memoryBusy: null,
            vramUsedMiB: null, vramTotalMiB: null, vramFreeMiB: null, vramUsage: null,
            gttUsedMiB: null, gttTotalMiB: null, temperatureC: null, temperatureCritC: null,
            powerWatts: null, powerLimitW: null, powerMaxLimitW: null,
            powerMinLimitW: null, powerDefaultLimitW: null, voltageV: null,
            frequencyMhz: null, frequencyMinMhz: null, frequencyMaxMhz: null, frequencyBoostMhz: null,
            memoryFrequencyMhz: null, memoryFrequencyMaxMhz: null,
            fanRpm: null, fanPercent: null, telemetryError: "",
            pciClass: "", revision: "", subsystemVendorId: "", subsystemDeviceId: "",
            bootVga: false, numaNode: null, runtimeStatus: "", powerState: "",
            linkSpeed: "", linkWidth: null, maxLinkSpeed: "", maxLinkWidth: null,
            pcieGeneration: null, maxPcieGeneration: null, vramVendor: "",
            uuid: "", vbios: "", nvidiaIndex: -1, engineUsage: ({}), processes: [], apis: [],
            capabilities: { utilization: false, temperature: false, power: false, frequency: false,
                            memoryFrequency: false, vram: false, vramUsage: false, fan: false,
                            voltage: false, pcie: false, driverVersion: false, processes: false, apis: false }
        }
    }

    function _computeGpuCapabilities(g, procs) {
        var f = function(v) { return v !== null && v !== undefined && isFinite(Number(v)) }
        var paths = g.paths || ({})
        var hasVramPath = paths.vramTotal !== undefined && paths.vramTotal !== ""
        var hasVram = (f(g.vramTotalMiB) && Number(g.vramTotalMiB) > 0) || hasVramPath
        var hasFan = (f(g.fanRpm) && g.fanRpm > 0) || f(g.fanPercent)
                || (paths.fan !== undefined && paths.fan !== "")
        var hasPcie = (_trimStr(g.linkSpeed).length > 0 && _trimStr(g.linkSpeed).toLowerCase() !== "unknown")
                || (g.pcieGeneration !== null && g.pcieGeneration !== undefined)
        return {
            utilization: f(g.gpuUsage) || (paths.busy !== undefined && paths.busy !== ""),
            memoryUtilization: f(g.utilizationMemory) || f(g.memoryBusy)
                    || (paths.memBusy !== undefined && paths.memBusy !== ""),
            temperature: f(g.temperatureC)
                    || (g.tempPath !== undefined && g.tempPath !== ""),
            power: f(g.powerWatts)
                    || (g.powerPath !== undefined && g.powerPath !== ""),
            frequency: (f(g.frequencyMhz) && Number(g.frequencyMhz) > 0)
                    || (paths.freq !== undefined && paths.freq !== "")
                    || (paths.sclk !== undefined && paths.sclk !== ""),
            memoryFrequency: (f(g.memoryFrequencyMhz) && Number(g.memoryFrequencyMhz) > 0)
                    || (paths.mclk !== undefined && paths.mclk !== ""),
            vram: hasVram,
            vramUsage: hasVram && (f(g.vramUsedMiB) || (paths.vramUsed !== undefined && paths.vramUsed !== "")),
            sharedMemory: g.sharedMemory === true,
            fan: hasFan,
            voltage: f(g.voltageV) || (g.voltagePath !== undefined && g.voltagePath !== ""),
            pcie: hasPcie,
            driverVersion: _trimStr(g.driverVersion).length > 0,
            processes: (procs && procs.length > 0)
                    || (g.vendor === "nvidia" && root._toolsStatic["nvidia-smi"] === true),
            apis: (g.apis || []).length > 0
        }
    }

    function _copyGpu(g) {
        var vramUsed = (g.vramUsedMiB === undefined ? null : g.vramUsedMiB)
        var vramTotal = (g.vramTotalMiB === undefined ? null : g.vramTotalMiB)
        var vramFree = (g.vramFreeMiB === undefined ? null : g.vramFreeMiB)
        if (vramFree === null && vramUsed !== null && vramTotal !== null && vramTotal > 0)
            vramFree = Math.max(0, vramTotal - vramUsed)
        var vramUsage = null
        if (vramTotal !== null && vramTotal > 0 && vramUsed !== null)
            vramUsage = P.clamp(vramUsed / vramTotal, 0, 1)
        var procs = []
        if (g.vendor === "nvidia") {
            for (var gi = 0; gi < root.gpuProcesses.length; ++gi) {
                if (root.gpuProcesses[gi].gpuIndex === g.nvidiaIndex
                        || g.nvidiaIndex < 0)
                    procs.push(root.gpuProcesses[gi])
            }
        } else {
            procs = (g.processes || []).slice()
        }
        var out = {
            id: g.id, cardId: g.cardId, vendor: g.vendor, vendorId: g.vendorId,
            deviceId: g.deviceId, driver: g.driver, busId: g.busId, devPath: g.devPath,
            name: g.name, pciModel: g.pciModel || g.name,
            architecture: g.architecture || "", vendorLabel: g.vendorLabel || P.cleanVendorLabel(g.vendorId, g.vendor),
            source: g.source, sharedMemory: g.sharedMemory === true,
            gpuType: g.gpuType || "unknown",
            driverVersion: _trimStr(g.driverVersion),
            gpuUsage: (g.gpuUsage === undefined ? null : g.gpuUsage),
            utilizationMemory: (g.utilizationMemory === undefined ? null : g.utilizationMemory),
            memoryBusy: (g.memoryBusy === undefined ? null : g.memoryBusy),
            vramUsedMiB: vramUsed, vramTotalMiB: vramTotal, vramFreeMiB: vramFree,
            vramUsage: vramUsage,
            gttUsedMiB: (g.gttUsedMiB === undefined ? null : g.gttUsedMiB),
            gttTotalMiB: (g.gttTotalMiB === undefined ? null : g.gttTotalMiB),
            temperatureC: (g.temperatureC === undefined ? null : g.temperatureC),
            temperatureCritC: (g.temperatureCritC === undefined ? null : g.temperatureCritC),
            powerWatts: (g.powerWatts === undefined ? null : g.powerWatts),
            powerLimitW: (g.powerLimitW === undefined ? null : g.powerLimitW),
            powerMaxLimitW: (g.powerMaxLimitW === undefined ? null : g.powerMaxLimitW),
            powerMinLimitW: (g.powerMinLimitW === undefined ? null : g.powerMinLimitW),
            powerDefaultLimitW: (g.powerDefaultLimitW === undefined ? null : g.powerDefaultLimitW),
            voltageV: (g.voltageV === undefined ? null : g.voltageV),
            frequencyMhz: (g.frequencyMhz === undefined ? null : g.frequencyMhz),
            frequencyMinMhz: (g.frequencyMinMhz === undefined ? null : g.frequencyMinMhz),
            frequencyMaxMhz: (g.frequencyMaxMhz === undefined ? null : g.frequencyMaxMhz),
            frequencyBoostMhz: (g.frequencyBoostMhz === undefined ? null : g.frequencyBoostMhz),
            memoryFrequencyMhz: (g.memoryFrequencyMhz === undefined ? null : g.memoryFrequencyMhz),
            memoryFrequencyMaxMhz: (g.memoryFrequencyMaxMhz === undefined ? null : g.memoryFrequencyMaxMhz),
            fanRpm: (g.fanRpm === undefined ? null : g.fanRpm),
            fanPercent: (g.fanPercent === undefined ? null : g.fanPercent),
            telemetryError: String(g.telemetryError || ""),
            pciClass: g.pciClass || "", revision: g.revision || "",
            subsystemVendorId: g.subsystemVendorId || "", subsystemDeviceId: g.subsystemDeviceId || "",
            bootVga: g.bootVga === true,
            numaNode: (g.numaNode === undefined ? null : g.numaNode),
            runtimeStatus: g.runtimeStatus || "", powerState: g.powerState || "",
            linkSpeed: _trimStr(g.linkSpeed), linkWidth: (g.linkWidth === undefined ? null : g.linkWidth),
            maxLinkSpeed: _trimStr(g.maxLinkSpeed), maxLinkWidth: (g.maxLinkWidth === undefined ? null : g.maxLinkWidth),
            pcieGeneration: (g.pcieGeneration === undefined ? null : g.pcieGeneration),
            maxPcieGeneration: (g.maxPcieGeneration === undefined ? null : g.maxPcieGeneration),
            vramVendor: _trimStr(g.vramVendor),
            uuid: g.uuid || "", vbios: g.vbios || "", nvidiaIndex: g.nvidiaIndex === undefined ? -1 : g.nvidiaIndex,
            engineUsage: g.engineUsage ? _copyObj(g.engineUsage) : ({}),
            processes: procs, apis: (g.apis || []).slice()
        }
        out.capabilities = _computeGpuCapabilities(g, procs)
        return out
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
            return I18n.t("system.systemmonitor.detecting_gpu")
        if (!primary || !primary.id) {
            if (root._nvidiaKernel && root._nvidiaError)
                return root._nvidiaError
            return I18n.t("system.systemmonitor.no_gpu_detected")
        }
        if (primary.gpuUsage !== null && primary.gpuUsage !== undefined)
            return ""
        if (primary.vendor === "nvidia") {
            if (root._nvidiaError)
                return root._nvidiaError
            if (!root._nvidiaTried)
                return I18n.t("system.systemmonitor.waiting_for_nvidia_data")
            return I18n.t("system.systemmonitor.no_nvidia_data")
        }
        if (primary.vendor === "amd")
            return I18n.t("system.systemmonitor.gpu_load_not_available_amdgpu")
        if (primary.vendor === "intel")
            return I18n.t("system.systemmonitor.gpu_load_unavailable_driver", {
                driver: primary.driver || "i915/xe"
            })
        return I18n.t("system.systemmonitor.gpu_load_unavailable_2")
    }

    function _sensorDisplayLabel(sensor) {
        if (!sensor)
            return ""
        if (sensor.labelKey)
            return I18n.t(sensor.labelKey, sensor.labelParams || ({}))
        return String(sensor.label || "")
    }

    property Connections _i18nConnections: Connections {
        target: I18n
        function onLanguageChanged() {
            if (!root.discoveryReady)
                return
            root._publishTemps()
            root._publishCpuDetails()
        }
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
            let label = root._sensorDisplayLabel(s)
            out.push({
                path: s.path, label: label, source: s.source,
                value: val, isCpu: s.isCpu === true,
                isCpuSensor: s.isCpuSensor === true,
                sensorKind: s.sensorKind || "other",
                hwmonName: s.hwmonName || "",
                critC: (s.critC === undefined ? null : s.critC),
                gpuId: s.gpuId || "", diskId: s.diskId || ""
            })
            if (s.isCpu && val !== null) {
                cpu = val
                cpuLabel = label
            }
            if (val !== null && (max === null || val > max)) {
                max = val
                maxLabel = label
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
            root.tempPrimaryLabel = maxLabel || I18n.t("system.cpumanagertab.sensor")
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

        var len = root.detailHistoryLength

        if (root.cpuManagerActive) {
            var cores = root.cpuCores || []
            var fsum = 0, fcnt = 0, fmax = -1
            for (var ci = 0; ci < cores.length; ++ci) {
                var cf = cores[ci].frequencyMhz
                if (cf !== null && cf !== undefined && cf > 0) {
                    fsum += cf; fcnt++
                    if (cf > fmax) fmax = cf
                }
            }
            var prev = root.cpuDetailHistory || {}
            var prevPer = prev.perCore || {}
            var perCore = {}
            for (var cj = 0; cj < cores.length; ++cj) {
                var core = cores[cj]
                var loadPct = (core.usage === null || core.usage === undefined) ? -1 : core.usage * 100
                perCore[core.id] = P.pushHistoryGap(prevPer[core.id], loadPct, len)
            }
            var sensors = root.cpuSensors || []
            var maxT = -1
            for (var si = 0; si < sensors.length; ++si) {
                var sv = sensors[si].value
                if (sv !== null && sv !== undefined && sv > maxT) maxT = sv
            }
            root.cpuDetailHistory = {
                load: P.pushHistoryGap(prev.load, root.cpuUsage * 100, len),
                avgFreq: P.pushHistoryGap(prev.avgFreq, fcnt > 0 ? fsum / fcnt : -1, len),
                maxFreq: P.pushHistoryGap(prev.maxFreq, fmax, len),
                temp: P.pushHistoryGap(prev.temp, root.cpuTempC, len),
                maxTemp: P.pushHistoryGap(prev.maxTemp, maxT, len),
                power: P.pushHistoryGap(prev.power,
                        root.cpuPowerInfo && root.cpuPowerInfo.watts !== null
                        ? root.cpuPowerInfo.watts : -1, len),
                voltage: P.pushHistoryGap(prev.voltage,
                        root.cpuPowerInfo && root.cpuPowerInfo.voltageV !== null
                        ? root.cpuPowerInfo.voltageV : -1, len),
                perCore: perCore
            }
        }

        if (root.gpuManagerActive) {
            var gpus = root.gpus || []
            var prevG = root.gpuDetailHistory || {}
            var nextG = {}
            for (var gi = 0; gi < gpus.length; ++gi) {
                var g = gpus[gi]
                var pg = prevG[g.id] || {}
                var vramUsed = (g.vramUsedMiB === null || g.vramUsedMiB === undefined) ? -1 : g.vramUsedMiB
                var vramPct = (g.vramTotalMiB !== null && g.vramTotalMiB !== undefined && g.vramTotalMiB > 0
                        && g.vramUsedMiB !== null && g.vramUsedMiB !== undefined)
                        ? P.clamp(g.vramUsedMiB / g.vramTotalMiB * 100, 0, 100) : -1
                var load = (g.gpuUsage === null || g.gpuUsage === undefined) ? -1 : g.gpuUsage * 100
                nextG[g.id] = {
                    load: P.pushHistoryGap(pg.load, load, len),
                    memUtil: P.pushHistoryGap(pg.memUtil,
                            g.utilizationMemory !== null && g.utilizationMemory !== undefined
                            ? g.utilizationMemory * 100 : -1, len),
                    temp: P.pushHistoryGap(pg.temp, g.temperatureC, len),
                    freq: P.pushHistoryGap(pg.freq, g.frequencyMhz, len),
                    memFreq: P.pushHistoryGap(pg.memFreq, g.memoryFrequencyMhz, len),
                    vramUsed: P.pushHistoryGap(pg.vramUsed, vramUsed, len),
                    vramPct: P.pushHistoryGap(pg.vramPct, vramPct, len),
                    power: P.pushHistoryGap(pg.power, g.powerWatts, len),
                    fanPercent: P.pushHistoryGap(pg.fanPercent, g.fanPercent, len),
                    fanRpm: P.pushHistoryGap(pg.fanRpm, g.fanRpm, len)
                }
            }
            root.gpuDetailHistory = nextG
        }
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
            root._cpuUsageMap = P.computePerCoreUsageMap(root._prevCpu, cur)
        }
        root._prevCpu = cur
        if (root.cpuManagerActive)
            root._publishCpuDetails()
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
        root._cpuInfoStatic = info
        root._cpuInfoLoaded = true
        if (info.model)
            root.cpuModel = info.model
        if (info.cores > 0 && root.cpuCount <= 0)
            root.cpuCount = info.cores
        if (root.discoveryReady)
            root._publishCpuStatic()
        else if (info.model)
            root.cpuModel = info.model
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
        root.routeFile.reload()
    }

    function _onRouteFile(text) {
        if (!root.active) return
        var iface = P.parseProcRoute(text)
        root._procRouteIface = iface
        if (!root._metadataRoute && iface)
            root._setActiveInterface(iface)
    }

    function _applyNativeGpus(items) {
        if (!Array.isArray(items) || items.length === 0)
            return
        var changed = false
        for (var i = 0; i < items.length; ++i) {
            var it = items[i]
            if (!it || typeof it !== "object")
                continue
            var busKey = P.normalizeBusId(it.busId || "")
            var gpu = null
            for (var j = 0; j < root._gpuList.length; ++j) {
                var g = root._gpuList[j]
                if ((busKey && P.normalizeBusId(g.busId) === busKey)
                        || (it.cardId && (g.id === it.cardId || g.cardId === it.cardId))) {
                    gpu = g
                    break
                }
            }
            if (!gpu) {
                gpu = root._blankGpu()
                gpu.id = it.cardId || ("gpu" + i)
                gpu.cardId = it.cardId || ""
                gpu.vendor = it.vendor || "other"
                gpu.busId = it.busId || ""
                gpu.name = it.name || "GPU"
                gpu.vendorLabel = P.cleanVendorLabel("", gpu.vendor)
                gpu.gpuType = gpu.vendor === "nvidia" ? "dedicated" : "integrated"
                gpu.sharedMemory = gpu.vendor !== "nvidia"
                gpu.paths = { busy: "", memBusy: "", vramUsed: "", vramTotal: "",
                              gttUsed: "", gttTotal: "", freq: "", sclk: "", mclk: "", fan: "" }
                root._gpuList.push(gpu)
            }
            if (it.name && String(it.name).length > 0)
                gpu.name = String(it.name)
            if (it.driverVersion && String(it.driverVersion).length > 0)
                gpu.driverVersion = String(it.driverVersion)
            if (it.runtimeStatus && String(it.runtimeStatus).length > 0)
                gpu.runtimeStatus = String(it.runtimeStatus)
            if (it.source && String(it.source).length > 0)
                gpu.source = String(it.source)

            var isSleeping = (it.sleeping === true || it.suspended === true)
            if (gpu.vendor === "nvidia")
                root._nvidiaDgpuSleeping = isSleeping
            if (isSleeping) {
                gpu.powerState = "D3cold"
                gpu.telemetryError = "D3cold (suspended)"
            } else {
                gpu.powerState = "D0"
                if (gpu.telemetryError === "D3cold (suspended)")
                    gpu.telemetryError = ""
            }

            if (it.busyPct !== null && it.busyPct !== undefined && isFinite(Number(it.busyPct)))
                gpu.gpuUsage = P.clamp(Number(it.busyPct) / 100.0, 0, 1)
            if (it.memBusyPct !== null && it.memBusyPct !== undefined && isFinite(Number(it.memBusyPct)))
                gpu.utilizationMemory = P.clamp(Number(it.memBusyPct) / 100.0, 0, 1)
            if (it.tempC !== null && it.tempC !== undefined && isFinite(Number(it.tempC)))
                gpu.temperatureC = Number(it.tempC)
            if (it.vramUsedMib !== null && it.vramUsedMib !== undefined && isFinite(Number(it.vramUsedMib)))
                gpu.vramUsedMiB = Number(it.vramUsedMib)
            if (it.vramTotalMib !== null && it.vramTotalMib !== undefined && isFinite(Number(it.vramTotalMib)))
                gpu.vramTotalMiB = Number(it.vramTotalMib)
            if (it.powerWatts !== null && it.powerWatts !== undefined && isFinite(Number(it.powerWatts)))
                gpu.powerWatts = Number(it.powerWatts)
            if (it.powerLimitW !== null && it.powerLimitW !== undefined && isFinite(Number(it.powerLimitW)))
                gpu.powerLimitW = Number(it.powerLimitW)
            if (it.freqMhz !== null && it.freqMhz !== undefined && isFinite(Number(it.freqMhz)))
                gpu.frequencyMhz = Number(it.freqMhz)
            if (it.maxFreqMhz !== null && it.maxFreqMhz !== undefined && isFinite(Number(it.maxFreqMhz)))
                gpu.frequencyMaxMhz = Number(it.maxFreqMhz)
            if (it.memFreqMhz !== null && it.memFreqMhz !== undefined && isFinite(Number(it.memFreqMhz)))
                gpu.memoryFrequencyMhz = Number(it.memFreqMhz)
            if (it.fanPercent !== null && it.fanPercent !== undefined && isFinite(Number(it.fanPercent)))
                gpu.fanPercent = Number(it.fanPercent)
            changed = true
        }
        if (changed)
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
        if (root._tempBatchInFlight)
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
        for (let vin = 0; vin < root._inList.length; ++vin) {
            if (root._inList[vin].path)
                list.push({ path: root._inList[vin].path, apply: "voltage", index: vin, batch: "temp" })
        }
        if (root._cpuFreqPath)
            list.push({ path: root._cpuFreqPath, apply: "cpuFreq", batch: "temp" })
        if (list.length === 0)
            return
        root._tempBatchInFlight = true
        root._tempBatchRemaining = list.length
        root._enqueueSys(list)
    }

    function _enqueueCpuDetail() {
        if (!root.active || !root.discoveryReady || !root.cpuManagerActive)
            return
        if (root._cpuDetailInFlight || root._cpuDetailRemaining > 0)
            return
        var list = []
        for (let i = 0; i < root._cpuFreqPolicyDescs.length; ++i) {
            let fd = root._cpuFreqPolicyDescs[i]
            list.push({
                path: fd.path, apply: "cpuFreqPolicy",
                policyKey: fd.policyKey, cpus: (fd.cpus || []).slice(),
                batch: "cpuDetail"
            })
        }
        for (let t = 0; t < root._tempList.length; ++t) {
            let s = root._tempList[t]
            if (s.isCpuSensor === true && s.path)
                list.push({ path: s.path, apply: "temp", index: t, batch: "cpuDetail" })
        }
        for (let p = 0; p < root._powerList.length; ++p) {
            let pw = root._powerList[p]
            if (pw.isCpuSensor === true && pw.path)
                list.push({ path: pw.path, apply: "power", index: p, batch: "cpuDetail" })
        }
        for (let vin = 0; vin < root._inList.length; ++vin) {
            let vi = root._inList[vin]
            if (vi.isCpu === true && vi.path)
                list.push({ path: vi.path, apply: "voltage", index: vin, batch: "cpuDetail" })
        }
        for (let ri = 0; ri < root._raplDomains.length; ++ri) {
            let rd = root._raplDomains[ri]
            if (rd.readable === true && rd.energyPath)
                list.push({
                    path: rd.energyPath, apply: "rapl",
                    domainId: rd.id, batch: "cpuDetail"
                })
        }
        if (list.length === 0)
            return
        root._cpuDetailInFlight = true
        root._cpuDetailRemaining = list.length
        root._enqueueSys(list)
    }

    function _enqueueGpuSys() {
        if (!root.active || !root.discoveryReady)
            return
        if (root._gpuBatchInFlight)
            return
        var list = []
        for (let i = 0; i < root._gpuPathDescs.length; ++i) {
            let src = root._gpuPathDescs[i]
            list.push({
                path: src.path, apply: "gpu",
                gpuId: src.gpuId, field: src.field, batch: "gpu"
            })
        }
        for (let t = 0; t < root._tempList.length; ++t) {
            let ts = root._tempList[t]
            if (ts.gpuId && ts.path)
                list.push({ path: ts.path, apply: "temp", index: t, batch: "gpu" })
        }
        for (let p = 0; p < root._powerList.length; ++p) {
            let pw = root._powerList[p]
            if (pw.gpuId && pw.path)
                list.push({ path: pw.path, apply: "power", index: p, batch: "gpu" })
        }
        for (let vin = 0; vin < root._inList.length; ++vin) {
            let vi = root._inList[vin]
            if (vi.gpuId && vi.path)
                list.push({ path: vi.path, apply: "voltage", index: vin, batch: "gpu" })
        }
        if (list.length === 0)
            return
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
            if (root._tempBatchRemaining === 0) {
                root._tempBatchInFlight = false
                if (root.active) {
                    root._publishGpus()
                    root._publishDisks()
                    root._publishPower()
                    root._publishTemps()
                    if (root.cpuManagerActive)
                        root._publishCpuDetails()
                }
            }
        } else if (desc.batch === "gpu") {
            root._gpuBatchRemaining = Math.max(0, root._gpuBatchRemaining - 1)
            if (root._gpuBatchRemaining === 0) {
                root._gpuBatchInFlight = false
                if (root.active)
                    root._publishGpus()
            }
        } else if (desc.batch === "cpuDetail") {
            root._cpuDetailRemaining = Math.max(0, root._cpuDetailRemaining - 1)
            if (root._cpuDetailRemaining === 0) {
                root._cpuDetailInFlight = false
                if (root.cpuManagerActive) {
                    root._publishTemps()
                    root._publishPower()
                    root._publishCpuDetails()
                }
            }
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
            if (desc.batch === "temp" || desc.batch === "cpuDetail" || desc.batch === "gpu")
                return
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
            if (desc.field === "sclk" || desc.field === "mclk") {
                let pp = P.parsePpDpm(text)
                if (pp.current !== null && pp.current !== undefined && pp.current > 0) {
                    if (desc.field === "sclk") {
                        g.frequencyMhz = pp.current
                        if (g.frequencyMaxMhz === null || g.frequencyMaxMhz === undefined
                                || (pp.max !== null && pp.max > g.frequencyMaxMhz))
                            g.frequencyMaxMhz = pp.max
                    } else {
                        g.memoryFrequencyMhz = pp.current
                        if (g.memoryFrequencyMaxMhz === null || g.memoryFrequencyMaxMhz === undefined
                                || (pp.max !== null && pp.max > g.memoryFrequencyMaxMhz))
                            g.memoryFrequencyMaxMhz = pp.max
                    }
                }
                if (!desc.batch)
                    root._publishGpus()
                return
            }
            let n = P.parseSysfsNumber(text)
            if (isNaN(n))
                return
            if (desc.field === "busy") {
                g.gpuUsage = P.clamp(n / 100, 0, 1)
                g.source = "amdgpu"
                g.telemetryError = ""
            } else if (desc.field === "memBusy") {
                g.utilizationMemory = P.clamp(n / 100, 0, 1)
                g.memoryBusy = g.utilizationMemory
            } else if (desc.field === "vramUsed") {
                g.vramUsedMiB = Math.max(0, n / 1048576)
            } else if (desc.field === "vramTotal") {
                g.vramTotalMiB = Math.max(0, n / 1048576)
                if (n > 0) {
                    g.sharedMemory = false
                    g.gpuType = "dedicated"
                }
            } else if (desc.field === "gttUsed") {
                g.gttUsedMiB = Math.max(0, n / 1048576)
            } else if (desc.field === "gttTotal") {
                g.gttTotalMiB = Math.max(0, n / 1048576)
            } else if (desc.field === "freq") {
                let mhz = Math.max(0, n)
                if (String(desc.path || "").indexOf("freq1_input") >= 0 && n > 100000)
                    mhz = n / 1000000
                else if (n > 1000000)
                    mhz = n / 1000000
                if (mhz > 0)
                    g.frequencyMhz = mhz
            } else if (desc.field === "fan") {
                g.fanRpm = Math.max(0, n)
            } else {
                return
            }
            if (!desc.batch)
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
                    if (!desc.batch)
                        root._publishGpus()
                    return
                }
            }
            if (pw.isCpu)
                root._cpuPowerW = pw.value
            if (!desc.batch)
                root._publishPower()
        } else if (desc.apply === "cpuFreq") {
            let n = P.parseSysfsNumber(text)
            if (!isNaN(n) && n > 0)
                root.cpuFrequencyMhz = n / 1000
        } else if (desc.apply === "cpuFreqPolicy") {
            let n = P.parseSysfsNumber(text)
            if (isNaN(n) || n <= 0)
                return
            let mhz = n / 1000
            let cpus = desc.cpus || []
            for (let i = 0; i < cpus.length; ++i)
                root._cpuFreqMhz[cpus[i]] = mhz
        } else if (desc.apply === "voltage") {
            let sensor = root._inList[desc.index]
            if (!sensor)
                return
            let raw = P.parseSysfsNumber(text)
            if (isNaN(raw) || raw <= 0)
                return
            let volts = raw / 1000
            sensor.value = volts
            if (sensor.gpuId) {
                let g = root._findGpu(sensor.gpuId)
                if (g) {
                    g.voltageV = volts
                    if (!desc.batch)
                        root._publishGpus()
                    return
                }
            }
            if (sensor.isCpu && !desc.batch)
                root._publishCpuDetails()
        } else if (desc.apply === "rapl") {
            let domain = null
            for (let i = 0; i < root._raplDomains.length; ++i) {
                if (root._raplDomains[i].id === desc.domainId) {
                    domain = root._raplDomains[i]
                    break
                }
            }
            if (!domain)
                return
            let raw = P.parseSysfsNumber(text)
            if (isNaN(raw))
                return
            let now = Date.now()
            if (domain.lastEnergyUj !== null && domain.lastEnergyUj !== undefined
                    && domain.lastAt > 0) {
                let dt = (now - domain.lastAt) / 1000
                let delta = raw - domain.lastEnergyUj
                if (delta < 0 && domain.maxRangeUj > 0)
                    delta += domain.maxRangeUj
                if (dt > 0.1 && delta >= 0) {
                    let watts = delta / 1000000 / dt
                    if (isFinite(watts))
                        domain.watts = watts
                }
            }
            domain.lastEnergyUj = raw
            domain.lastAt = now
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
        if (root.cpuManagerActive)
            root._enqueueCpuDetail()
    }

    function refreshGpu() {
        if (!root.active || !root.discoveryReady)
            return
        root._enqueueGpuSys()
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
    property bool _nvidiaDgpuSleeping: false

    // ------------------------------------------------------------------ Native sysmon-d daemon
    readonly property string sysmonDaemonPath: Quickshell.shellDir + "/bin/qsua"
    property bool _daemonUnavailable: false
    property bool _daemonActive: false
    property string _daemonLastMode: ""
    property int _daemonLastInterval: 0
    property bool _daemonLastPaused: true
    property bool _daemonLastProcesses: false

    property Process discoveryOnceProc: Process {
        command: [root.sysmonDaemonPath, "sysmon", "--once-discovery"]
        stdout: StdioCollector { id: discoveryOnceOut; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            root._discoveryInFlight = false
            if (!root.active || exitCode !== 0)
                return
            try {
                var disc = JSON.parse(String(discoveryOnceOut.text || "").trim())
                if (disc && typeof disc === "object")
                    root._applyDiscovery(disc)
            } catch (e) {}
            if (root._rediscoveryRequested && !root._discoveryInFlight)
                root._startRediscovery()
        }
    }

    function _needsFullDaemonMode() {
        return root._consumers["cc-monitoring"] === true
            || root._consumers["dashboard-monitor"] === true
            || root.cpuManagerActive
            || root.gpuManagerActive
            || root.processesActive
    }

    function _sendDaemonCmd(cmd) {
        if (!root.sysmonDaemonProc.running)
            return
        try {
            root.sysmonDaemonProc.write(cmd + "\n")
        } catch (e) {}
    }

    function _ensureDaemonStarted() {
        if (root._daemonUnavailable || root.sysmonDaemonProc.running)
            return
        root.sysmonDaemonProc.command = [
            root.sysmonDaemonPath, "sysmon", "--mode", "bar", "--interval", "2500", "--paused"
        ]
        root._daemonLastMode = "bar"
        root._daemonLastInterval = 2500
        root._daemonLastPaused = true
        root._daemonLastProcesses = false
        root.sysmonDaemonProc.running = true
    }

    function _syncDaemonMode() {
        if (root._daemonUnavailable)
            return
        if (root.active && !root.sysmonDaemonProc.running) {
            root._ensureDaemonStarted()
        }
        if (!root.sysmonDaemonProc.running)
            return
        if (!root.active) {
            if (root._daemonLastProcesses) {
                root._sendDaemonCmd("processes off")
                root._daemonLastProcesses = false
            }
            if (!root._daemonLastPaused) {
                root._sendDaemonCmd("pause")
                root._daemonLastPaused = true
            }
            return
        }
        var wantMode = root._needsFullDaemonMode() ? "full" : "bar"
        var wantInterval = wantMode === "full" ? 1000 : 2500
        var wantProcs = root.processesActive && wantMode === "full"
        if (wantMode !== root._daemonLastMode) {
            root._sendDaemonCmd("mode " + wantMode)
            root._daemonLastMode = wantMode
        }
        if (wantInterval !== root._daemonLastInterval) {
            root._sendDaemonCmd("interval " + wantInterval)
            root._daemonLastInterval = wantInterval
        }
        if (wantProcs !== root._daemonLastProcesses) {
            root._sendDaemonCmd(wantProcs ? "processes on" : "processes off")
            root._daemonLastProcesses = wantProcs
        }
        if (root._daemonLastPaused) {
            root._sendDaemonCmd("resume")
            root._daemonLastPaused = false
        }
        if (!root.discoveryReady && !root._discoveryInFlight) {
            root._startDiscovery()
        }
    }

    function _onDaemonLine(raw) {
        var line = String(raw || "").trim()
        if (line.length === 0 || line.charAt(0) !== "{")
            return
        if (!root._daemonActive)
            root._daemonActive = true
        var d
        try {
            d = JSON.parse(line)
        } catch (e) {
            return
        }
        if (!d || typeof d !== "object")
            return

        if (d.type === "discovery") {
            root._discoveryInFlight = false
            root._applyDiscovery(d)
            if (root._rediscoveryRequested && !root._discoveryInFlight)
                root._startRediscovery()
            return
        }

        if (d.uptimeSec !== undefined)
            root.uptimeSeconds = Number(d.uptimeSec) || 0

        if (d.cpu) {
            if (d.cpu.usage !== undefined)
                root._cpuUsage = P.clamp(Number(d.cpu.usage) || 0, 0, 1)
            if (Array.isArray(d.cpu.perCore) && d.cpu.perCore.length > 0) {
                root._cpuPerCore = d.cpu.perCore
                var uMap = {}
                for (var ci = 0; ci < d.cpu.perCore.length; ++ci)
                    uMap[ci] = P.clamp(Number(d.cpu.perCore[ci]) || 0, 0, 1)
                root._cpuUsageMap = uMap
                if (root.cpuCount === 0)
                    root.cpuCount = d.cpu.perCore.length
            }
            if (Array.isArray(d.cpu.perCoreFreqMhz) && d.cpu.perCoreFreqMhz.length > 0) {
                var fMap = {}
                for (var fi = 0; fi < d.cpu.perCoreFreqMhz.length; ++fi) {
                    var fv = Number(d.cpu.perCoreFreqMhz[fi])
                    if (isFinite(fv) && fv > 0)
                        fMap[fi] = fv
                }
                root._cpuFreqMhz = fMap
            }
            if (d.cpu.freqMhz !== null && d.cpu.freqMhz !== undefined)
                root.cpuFrequencyMhz = Number(d.cpu.freqMhz)
            if (d.cpu.powerWatts !== null && d.cpu.powerWatts !== undefined && isFinite(Number(d.cpu.powerWatts))) {
                var pw = Number(d.cpu.powerWatts)
                root.cpuPowerInfo = {
                    watts: pw,
                    hwmonWatts: pw,
                    voltageV: root.cpuPowerInfo ? root.cpuPowerInfo.voltageV : null,
                    domains: root.cpuPowerInfo ? (root.cpuPowerInfo.domains || []) : [],
                    limits: root.cpuPowerInfo ? (root.cpuPowerInfo.limits || []) : []
                }
            }
            if (d.cpu.load1 !== undefined) root.load1 = Number(d.cpu.load1) || 0
            if (d.cpu.load5 !== undefined) root.load5 = Number(d.cpu.load5) || 0
            if (d.cpu.load15 !== undefined) root.load15 = Number(d.cpu.load15) || 0
            if (d.cpu.tempC !== null && d.cpu.tempC !== undefined) {
                var tc = Number(d.cpu.tempC)
                root.cpuTempC = tc
                root._cpuTempLabel = String(d.cpu.tempLabel || "CPU")
                root.tempPrimaryC = tc
                root.tempPrimaryLabel = root._cpuTempLabel
            }
        }

        if (d.mem && Number(d.mem.totalBytes) > 0) {
            root.memory = {
                totalBytes: Number(d.mem.totalBytes) || 0,
                availableBytes: Number(d.mem.availableBytes) || 0,
                usedBytes: Number(d.mem.usedBytes) || 0,
                usage: P.clamp(Number(d.mem.usage) || 0, 0, 1),
                totalGiB: Number(d.mem.totalGiB) || 0,
                usedGiB: Number(d.mem.usedGiB) || 0,
                availableGiB: Number(d.mem.availableGiB) || 0,
                cacheGiB: Number(d.mem.cacheGiB) || 0,
                buffersGiB: Number(d.mem.buffersGiB) || 0,
                sharedGiB: Number(d.mem.sharedGiB) || 0,
                swapTotalGiB: Number(d.mem.swapTotalGiB) || 0,
                swapUsedGiB: Number(d.mem.swapUsedGiB) || 0,
                swapUsage: P.clamp(Number(d.mem.swapUsage) || 0, 0, 1)
            }
        }

        if (d.net) {
            if (d.net.iface !== undefined) {
                var nif = String(d.net.iface || "")
                if (nif !== root.activeInterface)
                    root.activeInterface = nif
            }
            if (d.net.ipAddress !== undefined)
                root.ipAddress = String(d.net.ipAddress || "")
            if (d.net.connectionType !== undefined && String(d.net.connectionType).length > 0)
                root.connectionType = String(d.net.connectionType)
            if (d.net.vpnActive !== undefined)
                root.vpnActive = d.net.vpnActive === true
            root.downloadSpeed = Math.max(0, Number(d.net.rxBps) || 0)
            root.uploadSpeed = Math.max(0, Number(d.net.txBps) || 0)
            if (Array.isArray(d.net.interfaces))
                root.interfaces = d.net.interfaces
        }

        if (Array.isArray(d.temps) && d.temps.length > 0) {
            var tempByPath = {}
            var tempByLabel = {}
            for (var ti = 0; ti < d.temps.length; ++ti) {
                var tItem = d.temps[ti]
                var val = Number(tItem.tempC)
                if (!isFinite(val)) continue
                if (tItem.path) tempByPath[String(tItem.path)] = val
                if (tItem.label) tempByLabel[String(tItem.label)] = val
            }
            var updatedTempList = false
            for (var tl = 0; tl < root._tempList.length; ++tl) {
                var sItem = root._tempList[tl]
                if (!sItem) continue
                if (sItem.path && tempByPath[sItem.path] !== undefined) {
                    sItem.value = tempByPath[sItem.path]
                    updatedTempList = true
                } else if (sItem.label && tempByLabel[sItem.label] !== undefined) {
                    sItem.value = tempByLabel[sItem.label]
                    updatedTempList = true
                }
            }
            if (updatedTempList) {
                root._publishTemps()
            } else {
                var maxT = null
                var maxLbl = ""
                var tList = []
                for (var ti2 = 0; ti2 < d.temps.length; ++ti2) {
                    var tItem2 = d.temps[ti2]
                    var val2 = Number(tItem2.tempC)
                    if (!isFinite(val2)) continue
                    tList.push({ label: String(tItem2.label || ""), value: val2, tempC: val2, chip: String(tItem2.chip || "") })
                    if (maxT === null || val2 > maxT) {
                        maxT = val2
                        maxLbl = String(tItem2.label || "")
                    }
                }
                if (tList.length > 0) {
                    root.temperatures = tList
                    root.maxTempC = maxT
                    root._maxTempLabel = maxLbl
                }
            }
        }

        if (Array.isArray(d.diskIo) && d.diskIo.length > 0) {
            var ioMap = {}
            for (var di = 0; di < d.diskIo.length; ++di) {
                var dio = d.diskIo[di]
                if (dio && dio.name)
                    ioMap[String(dio.name)] = dio
            }
            var diskChanged = false
            for (var dl = 0; dl < root._diskList.length; ++dl) {
                var dk = root._diskList[dl]
                var m = ioMap[dk.name]
                if (m) {
                    dk.readBps = Number(m.readBytesPerSec) || 0
                    dk.writeBps = Number(m.writeBytesPerSec) || 0
                    dk.readIops = Number(m.readIops) || 0
                    dk.writeIops = Number(m.writeIops) || 0
                    dk.busyPct = Number(m.busyPct) || 0
                    diskChanged = true
                }
            }
            if (diskChanged)
                root._publishDisks()
            var auxChanged = false
            for (var al = 0; al < root._auxList.length; ++al) {
                var ax = root._auxList[al]
                var am = ioMap[ax.name]
                if (am) {
                    ax.readBps = Number(am.readBytesPerSec) || 0
                    ax.writeBps = Number(am.writeBytesPerSec) || 0
                    ax.busyPct = Number(am.busyPct) || 0
                    auxChanged = true
                }
            }
            if (auxChanged)
                root._publishAuxDisks()
        }

        if (Array.isArray(d.gpus) && d.gpus.length > 0) {
            root._applyNativeGpus(d.gpus)
        }

        if (Array.isArray(d.processes)) {
            root.processes = d.processes
            root.processCount = d.processes.length
            root.processesReady = true
        }

        if (root.discoveryReady && (root.cpuManagerActive || d.mode === "full")) {
            root._publishCpuDetails()
        }

        if (root.active)
            root._pushHistories()
    }

    property Process sysmonDaemonProc: Process {
        stdinEnabled: true
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(data) { root._onDaemonLine(data) }
        }
        onStarted: {
            root._syncDaemonMode()
        }
        onExited: function(code, status) {
            root._daemonActive = false
            root._daemonLastPaused = true
            root._daemonLastProcesses = false
            if (code === 127 || code === 126) {
                // Binary absent: permanently fall back to legacy QML FileView timers.
                root._daemonUnavailable = true
            }
        }
    }

    // ------------------------------------------------------------------ Timers (all stop when inactive)
    property Timer fastTimer: Timer {
        interval: 1000
        repeat: true
        running: root.active && root.discoveryReady && !root._daemonActive
        triggeredOnStart: true
        onTriggered: root._onFastTick()
    }
    property Timer sysTimer: Timer {
        interval: 2000
        repeat: true
        running: root.active && root.discoveryReady && !root._daemonActive
        triggeredOnStart: true
        onTriggered: root._enqueueTemps()
    }
    property Timer gpuSysTimer: Timer {
        interval: root.gpuManagerActive ? 1000 : 5000
        repeat: true
        running: root.active && root.discoveryReady && root._gpuSysRequired && !root._daemonActive
        triggeredOnStart: true
        onTriggered: root._enqueueGpuSys()
    }
    property Timer cpuDetailTimer: Timer {
        interval: 1000
        repeat: true
        running: root.active && root.discoveryReady && root.cpuManagerActive
        triggeredOnStart: true
        onTriggered: root._enqueueCpuDetail()
    }
    property Timer hwHotplugTimer: Timer {
        interval: 15000
        repeat: true
        running: root.active && root.discoveryReady
                 && (root.cpuManagerActive || root.gpuManagerActive)
        onTriggered: root._startRediscovery()
    }
    property Timer routeTimer: Timer {
        interval: 15000
        repeat: true
        running: root.active && root.discoveryReady
        triggeredOnStart: true
        onTriggered: root._refreshRoute()
    }
}
