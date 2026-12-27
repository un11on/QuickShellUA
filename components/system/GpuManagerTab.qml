import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "."
import "MonitorParsers.js" as P

Item {
    id: root
    anchors.fill: parent

    property bool active: false
    property string selectedGpuId: ""
    property string selectedPart: "chip"
    property int period: 60

    readonly property var gpus: SystemMonitor.gpus || []
    readonly property var selectedGpu: {
        for (var i = 0; i < gpus.length; ++i)
            if (gpus[i].id === selectedGpuId)
                return gpus[i]
        return gpus.length > 0 ? gpus[0] : null
    }
    readonly property int selectedIndex: {
        if (!selectedGpu) return -1
        for (var i = 0; i < gpus.length; ++i)
            if (gpus[i].id === selectedGpu.id) return i
        return -1
    }
    readonly property var caps: selectedGpu && selectedGpu.capabilities
                                     ? selectedGpu.capabilities : ({})
    readonly property var gpuHistory: selectedGpu
                                     ? ((SystemMonitor.gpuDetailHistory || {})[selectedGpu.id] || ({})) : ({})
    readonly property var memory: SystemMonitor.memory || ({ totalBytes: 0, usedBytes: 0, usage: 0, totalGiB: 0, usedGiB: 0, availableGiB: 0 })
    readonly property int columnCount: contentCol.width >= 760 ? 3 : 2
    readonly property int chartColumns: contentCol.width >= 720 ? 2 : 1
    readonly property int schematicColumns: contentCol.width >= 680 ? 3 : 2

    readonly property var periodOptions: [
        { value: 60, label: I18n.t("settings.systemmonitorpage.60_p") },
        { value: 180, label: I18n.t("system.cpumanagertab.3_min") },
        { value: 300, label: I18n.t("system.cpumanagertab.5_min") }
    ]

    readonly property var capabilityKeys: [
        { key: "utilization", label: I18n.t("system.cpumanagertab.download") },
        { key: "memoryUtilization", label: I18n.t("system.gpumanagertab.memory_controller") },
        { key: "temperature", label: I18n.t("settings.systemmonitorpage.temperature") },
        { key: "power", label: I18n.t("system.gpumanagertab.power") },
        { key: "frequency", label: I18n.t("system.gpumanagertab.core_frequency") },
        { key: "memoryFrequency", label: I18n.t("system.gpumanagertab.memory_frequency") },
        { key: "vram", label: I18n.t("system.gpumanagertab.dedicated_vram") },
        { key: "vramUsage", label: I18n.t("system.gpumanagertab.vram_usage") },
        { key: "sharedMemory", label: I18n.t("system.gpumanagertab.shared_memory") },
        { key: "fan", label: I18n.t("system.gpumanagertab.fan") },
        { key: "voltage", label: I18n.t("system.cpumanagertab.voltage") },
        { key: "pcie", label: I18n.t("system.gpumanagertab.pcie_link") },
        { key: "driverVersion", label: I18n.t("system.gpumanagertab.driver_version") },
        { key: "processes", label: I18n.t("settings.systemmonitorpage.processes") },
        { key: "apis", label: I18n.t("system.gpumanagertab.graphics_apis") }
    ]

    function syncSelection() {
        var list = SystemMonitor.gpus || []
        if (list.length === 0) {
            if (root.selectedGpuId !== "")
                root.selectedGpuId = ""
            return
        }
        var found = false
        for (var i = 0; i < list.length; ++i)
            if (list[i].id === root.selectedGpuId)
                found = true
        if (!found) {
            var pg = SystemMonitor.primaryGpu
            var pick = (pg && pg.id) ? pg.id : list[0].id
            var exists = false
            for (var j = 0; j < list.length; ++j)
                if (list[j].id === pick) exists = true
            root.selectedGpuId = exists ? pick : list[0].id
            root.selectedPart = "chip"
        }
    }

    Component.onCompleted: syncSelection()
    onActiveChanged: if (active) syncSelection()

    Connections {
        target: SystemMonitor
        function onGpusChanged() { root.syncSelection() }
    }

    // ------------------------------------------------------------ Helpers
    function rgba(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a)
    }

    function gpuTypeLabel(gpu) {
        if (!gpu)
            return ""
        if (gpu.gpuType === "dedicated")
            return I18n.t("system.systemmonitor.discrete")
        if (gpu.gpuType === "integrated")
            return I18n.t("system.gpumanagertab.integrated")
        return "GPU"
    }

    function _trim(v) {
        return String(v === undefined || v === null ? "" : v).trim()
    }

    function vendorColor(vendor) {
        if (vendor === "nvidia") return Theme.accentTeal
        if (vendor === "amd") return Theme.accentRed
        if (vendor === "intel") return Theme.accentSapphire
        return Theme.accentSecondary
    }

    function fmtPct(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return I18n.t("audiocontrolpopup.unavailable")
        return Math.round(Number(v) * 100) + "%"
    }

    function fmtPct100(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return I18n.t("audiocontrolpopup.unavailable")
        return Math.round(Number(v)) + "%"
    }

    function fmtFreq(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return I18n.t("audiocontrolpopup.unavailable")
        var n = Number(v)
        if (n === 0)
            return I18n.t("system.cpumanagertab.0_mhz")
        if (n < 0)
            return I18n.t("audiocontrolpopup.unavailable")
        if (n >= 1000)
            return I18n.t("monitorpage.freq_ghz_value", {
                value: (n / 1000).toFixed(2)
            })
        return I18n.t("monitorpage.freq_mhz_value", { value: Math.round(n) })
    }

    function fmtTemp(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return I18n.t("audiocontrolpopup.unavailable")
        return Math.round(Number(v)) + "°C"
    }

    function fmtPower(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return I18n.t("audiocontrolpopup.unavailable")
        return I18n.t("monitorpage.power_w_value", {
            value: Number(v).toFixed(1)
        })
    }

    function fmtVoltage(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return I18n.t("audiocontrolpopup.unavailable")
        return I18n.t("system.cpumanagertab.voltage_v_value", {
            value: Number(v).toFixed(2)
        })
    }

    function fmtMiB(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return I18n.t("audiocontrolpopup.unavailable")
        var n = Number(v)
        if (n >= 1024)
            return (n / 1024).toFixed(2) + " GiB"
        return Math.round(n) + " MiB"
    }

    function fmtBytes(v) {
        var b = Number(v) || 0
        if (b <= 0) return "0 B"
        var units = ["B", "KiB", "MiB", "GiB", "TiB"]
        var i = 0
        while (b >= 1024 && i < units.length - 1) { b /= 1024; i++ }
        return (i === 0 ? Math.round(b) : b.toFixed(b >= 100 ? 0 : 1)) + " " + units[i]
    }

    function fmtFan(gpu) {
        if (!gpu) return I18n.t("audiocontrolpopup.unavailable")
        if (gpu.fanPercent !== null && gpu.fanPercent !== undefined)
            return Math.round(gpu.fanPercent) + "%"
        if (gpu.fanRpm !== null && gpu.fanRpm !== undefined)
            return I18n.t("system.gpumanagertab.rpm_value", {
                value: Math.round(gpu.fanRpm)
            })
        return I18n.t("audiocontrolpopup.unavailable")
    }

    function memoryPairValue(used, total) {
        return I18n.t("system.gpumanagertab.memory_value_pair", {
            used: root.fmtMiB(used),
            total: root.fmtMiB(total)
        })
    }

    function versionedDriverText(gpu) {
        if (!gpu) return ""
        var driver = gpu.driver || I18n.t("audiocontrolpopup.unavailable")
        var version = _trim(gpu.driverVersion)
        return version.length > 0
            ? I18n.t("system.gpumanagertab.driver_version_value", {
                  driver: driver, version: version
              })
            : driver
    }

    function runtimePmText(gpu) {
        if (!gpu) return ""
        return I18n.t("system.gpumanagertab.runtime_pm_value", {
            runtime: gpu.runtimeStatus || "—",
            power: gpu.powerState || "—"
        })
    }

    function driverStatusText(gpu) {
        if (!gpu) return ""
        var base = root.versionedDriverText(gpu)
        var runtime = _trim(gpu.runtimeStatus)
        return runtime.length > 0
            ? I18n.t("system.gpumanagertab.runtime_status_value", {
                  driver: base, status: runtime
              })
            : base
    }

    function powerLimitsText(gpu) {
        if (!gpu) return I18n.t("audiocontrolpopup.unavailable")
        var limit = gpu.powerLimitW !== null && gpu.powerLimitW !== undefined
            ? I18n.t("system.gpumanagertab.power_limit_named", {
                  value: root.fmtPower(gpu.powerLimitW)
              })
            : I18n.t("system.cpumanagertab.limit_4")
        var max = gpu.powerMaxLimitW !== null && gpu.powerMaxLimitW !== undefined
            ? I18n.t("system.gpumanagertab.power_max_suffix", {
                  value: root.fmtPower(gpu.powerMaxLimitW)
              })
            : ""
        var min = gpu.powerMinLimitW !== null && gpu.powerMinLimitW !== undefined
            ? I18n.t("system.gpumanagertab.power_min_suffix", {
                  value: root.fmtPower(gpu.powerMinLimitW)
              })
            : ""
        return I18n.t("system.gpumanagertab.power_limits_summary", {
            limit: limit, max: max, min: min
        })
    }

    function partialLabel(key) {
        if (key === "chip") return I18n.t("system.gpumanagertab.partial_chip")
        if (key === "vram") return I18n.t("system.gpumanagertab.vram_memory")
        if (key === "memctl") return I18n.t("system.gpumanagertab.memory_controller")
        if (key === "power") return I18n.t("system.gpumanagertab.power")
        if (key === "cooling") return I18n.t("system.gpumanagertab.cooling")
        if (key === "pcie") return I18n.t("system.gpumanagertab.bus_pcie")
        return key
    }

    function pcieText(gpu) {
        if (!gpu) return I18n.t("audiocontrolpopup.unavailable")
        var gen = gpu.pcieGeneration
        var w = gpu.linkWidth
        var hasWidth = w !== null && w !== undefined && w > 0 && w < 250
        var cur = ""
        if (gen !== null && gen !== undefined)
            cur = hasWidth
                ? I18n.t("system.gpumanagertab.pcie_gen_width_value", {
                      gen: gen, width: w
                  })
                : I18n.t("system.gpumanagertab.pcie_gen_value", { gen: gen })
        else if (_trim(gpu.linkSpeed).length > 0 && _trim(gpu.linkSpeed).toLowerCase() !== "unknown")
            cur = hasWidth
                ? I18n.t("system.gpumanagertab.pcie_speed_width_value", {
                      speed: _trim(gpu.linkSpeed), width: w
                  })
                : _trim(gpu.linkSpeed)
        var extra = ""
        if (gpu.maxPcieGeneration !== null && gpu.maxPcieGeneration !== undefined) {
            extra = (gpu.maxLinkWidth !== null && gpu.maxLinkWidth !== undefined
                     && gpu.maxLinkWidth > 0 && gpu.maxLinkWidth < 250)
                ? I18n.t("system.gpumanagertab.pcie_max_width_value", {
                      gen: gpu.maxPcieGeneration, width: gpu.maxLinkWidth
                  })
                : I18n.t("system.gpumanagertab.pcie_max_value", {
                      gen: gpu.maxPcieGeneration
                  })
        }
        if (cur.length === 0) {
            if (gpu.gpuType === "integrated")
                return I18n.t("system.gpumanagertab.integrated_graphics_pcie_link_not_used")
            return I18n.t("audiocontrolpopup.unavailable")
        }
        return extra.length > 0
            ? I18n.t("system.gpumanagertab.pcie_with_max", {
                  current: cur, max: extra
              })
            : cur
    }

    function pcieShort(gpu) {
        if (!gpu) return I18n.t("audiocontrolpopup.unavailable")
        var gen = gpu.pcieGeneration
        var w = gpu.linkWidth
        if ((gen === null || gen === undefined) && (w === null || w === undefined || w <= 0 || w > 250))
            return gpu.gpuType === "integrated" ? I18n.t("system.gpumanagertab.integrated") : I18n.t("audiocontrolpopup.unavailable")
        var hasWidth = w !== null && w !== undefined && w > 0 && w < 250
        if (gen !== null && gen !== undefined)
            return hasWidth
                ? I18n.t("system.gpumanagertab.pcie_gen_width_value", {
                      gen: gen, width: w
                  })
                : I18n.t("system.gpumanagertab.pcie_gen_value", { gen: gen })
        return hasWidth
            ? I18n.t("system.gpumanagertab.pcie_speed_width_value", {
                  speed: _trim(gpu.linkSpeed), width: w
              })
            : _trim(gpu.linkSpeed)
    }

    function hasMemoryVram(gpu) {
        return gpu && gpu.capabilities && gpu.capabilities.vram === true
    }

    function memoryTitle(gpu) {
        if (!gpu) return I18n.t("system.gpumanagertab.memory")
        if (hasMemoryVram(gpu)) return "VRAM"
        if (gpu.sharedMemory) return I18n.t("system.gpumanagertab.shared_memory")
        return I18n.t("system.gpumanagertab.gpu_memory")
    }

    function memoryValueText(gpu) {
        if (!gpu) return I18n.t("audiocontrolpopup.unavailable")
        if (hasMemoryVram(gpu))
            return root.memoryPairValue(gpu.vramUsedMiB, gpu.vramTotalMiB)
        if (gpu.sharedMemory)
            return I18n.t("system.gpumanagertab.ram_percent_value", {
                value: Math.round(root.memory.usage * 100)
            })
        return I18n.t("audiocontrolpopup.unavailable")
    }

    function memorySubtitle(gpu) {
        if (!gpu) return ""
        if (hasMemoryVram(gpu)) {
            var parts = [fmtPct(gpu.vramUsage)]
            if (gpu.memoryFrequencyMhz !== null && gpu.memoryFrequencyMhz !== undefined)
                parts.push(root.fmtFreq(gpu.memoryFrequencyMhz))
            return parts.join(" · ")
        }
        if (gpu.sharedMemory) {
            var m = root.memory
            return I18n.t("system.gpumanagertab.shared_memory_subtitle", {
                used: (m.usedGiB || 0).toFixed(1),
                total: (m.totalGiB || 0).toFixed(1)
            })
        }
        return I18n.t("system.gpumanagertab.no_vram_data")
    }

    function memoryFraction(gpu) {
        if (!gpu) return -1
        if (hasMemoryVram(gpu) && gpu.vramUsage !== null && gpu.vramUsage !== undefined)
            return gpu.vramUsage
        if (gpu.sharedMemory)
            return root.memory.usage || 0
        return -1
    }

    function hasAnyCharts() {
        var c = root.caps || {}
        return c.utilization === true || c.memoryUtilization === true || c.temperature === true
                || c.frequency === true || c.memoryFrequency === true || c.vramUsage === true
                || c.power === true || c.fan === true
    }

    function seriesFor(key) {
        if (key === "load") {
            var out = []
            if (root.caps.utilization === true)
                out.push({ name: "GPU", color: root.vendorColor(root.selectedGpu ? root.selectedGpu.vendor : ""), values: root.gpuHistory.load || [] })
            if (root.caps.memoryUtilization === true)
                out.push({ name: I18n.t("system.gpumanagertab.memory_controller"), color: Theme.accentSapphire, values: root.gpuHistory.memUtil || [], fill: out.length === 0 })
            return out
        }
        if (key === "freq")
            return [{ name: I18n.t("system.cpumanagertab.core"), color: Theme.accentTeal, values: root.gpuHistory.freq || [] }]
        if (key === "memFreq")
            return [{ name: I18n.t("system.gpumanagertab.memory"), color: Theme.accentSecondary, values: root.gpuHistory.memFreq || [] }]
        if (key === "temp")
            return [{ name: "GPU", color: Theme.accentPeach, values: root.gpuHistory.temp || [] }]
        if (key === "vram")
            return [{ name: "VRAM", color: Theme.accentSecondary, values: root.gpuHistory.vramPct || [] }]
        if (key === "power")
            return [{ name: "GPU", color: Theme.accentYellow, values: root.gpuHistory.power || [] }]
        if (key === "fan") {
            if (root.selectedGpu && root.selectedGpu.fanPercent !== null && root.selectedGpu.fanPercent !== undefined)
                return [{ name: I18n.t("system.gpumanagertab.fan_2"), color: Theme.accentGreen, values: root.gpuHistory.fanPercent || [] }]
            return [{ name: I18n.t("system.gpumanagertab.fan_rpm"), color: Theme.accentGreen, values: root.gpuHistory.fanRpm || [] }]
        }
        return []
    }

    function componentInfoText() {
        var g = root.selectedGpu
        if (!g) return ""
        var part = root.selectedPart
        if (part === "chip") {
            return I18n.t("system.gpumanagertab.gpu_chip_info", {
                name: g.name || "—",
                architecture: g.architecture || I18n.t("system.gpumanagertab.architecture_unavailable")
            })
        }
        if (part === "vram")
            return root.memoryTitle(g)
        if (part === "memctl")
            return I18n.t("system.gpumanagertab.memory_controller")
        if (part === "power")
            return I18n.t("system.gpumanagertab.power")
        if (part === "cooling")
            return I18n.t("system.gpumanagertab.cooling")
        if (part === "pcie")
            return I18n.t("system.gpumanagertab.bus_pcie")
        return root.partialLabel(part)
    }

    // ------------------------------------------------------------ Inline components
    component KV: RowLayout {
        id: kv
        property string label: ""
        property string value: ""
        Layout.fillWidth: true
        spacing: 10
        Text {
            Layout.preferredWidth: 150
            text: kv.label
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
        }
        Text {
            Layout.fillWidth: true
            text: kv.value && kv.value.length > 0 ? kv.value : "—"
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: 11
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
    }

    component PillButton: Rectangle {
        id: pill
        property string label: ""
        property bool selected: false
        property color accent: Theme.accent
        signal clicked()
        implicitWidth: pillText.implicitWidth + 18
        implicitHeight: 24
        radius: 12
        color: pill.selected
               ? Qt.rgba(pill.accent.r, pill.accent.g, pill.accent.b, 0.18)
               : (pillMa.containsMouse ? Theme.glassBgHover : Theme.glassBg)
        border.width: 1
        border.color: pill.selected ? pill.accent
                    : (pillMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Text {
            id: pillText
            anchors.centerIn: parent
            text: pill.label
            color: pill.selected ? Theme.text : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 9
            font.bold: pill.selected
        }
        MouseArea {
            id: pillMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.clicked()
        }
    }

    component GpuArt: Canvas {
        id: art
        property bool integrated: false
        property color accentColor: Theme.accent

        implicitWidth: 116
        implicitHeight: 72
        onIntegratedChanged: requestPaint()
        onAccentColorChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        function rgba(c, a) {
            return "rgba(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + ","
                    + Math.round(c.b * 255) + "," + a + ")"
        }

        function roundRect(ctx, x, y, w, h, r) {
            ctx.beginPath()
            ctx.moveTo(x + r, y)
            ctx.lineTo(x + w - r, y)
            ctx.quadraticCurveTo(x + w, y, x + w, y + r)
            ctx.lineTo(x + w, y + h - r)
            ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h)
            ctx.lineTo(x + r, y + h)
            ctx.quadraticCurveTo(x, y + h, x, y + h - r)
            ctx.lineTo(x, y + r)
            ctx.quadraticCurveTo(x, y, x + r, y)
            ctx.closePath()
        }

        onPaint: {
            var ctx = getContext("2d")
            var w = width
            var h = height
            ctx.clearRect(0, 0, w, h)
            ctx.lineWidth = 1.5
            var accent = art.accentColor
            var card = Theme.glassCard
            var border = Theme.glassBorder
            if (!integrated) {
                // Dedicated graphics card: PCB, GPU die, VRAM chips, fans, PCIe edge.
                ctx.fillStyle = rgba(card, 1)
                ctx.strokeStyle = rgba(accent, 0.55)
                roundRect(ctx, 5, 12, w - 10, h - 26, 5); ctx.fill(); ctx.stroke()
                // PCB traces
                ctx.strokeStyle = rgba(accent, 0.18)
                ctx.lineWidth = 1
                for (var t = 0; t < 4; ++t) {
                    ctx.beginPath()
                    ctx.moveTo(12, 20 + t * 8)
                    ctx.lineTo(w - 12, 20 + t * 8)
                    ctx.stroke()
                }
                // GPU die
                ctx.fillStyle = rgba(accent, 0.28)
                roundRect(ctx, 16, 20, 28, 24, 3); ctx.fill()
                ctx.strokeStyle = rgba(accent, 0.9)
                roundRect(ctx, 16, 20, 28, 24, 3); ctx.stroke()
                // VRAM chips
                ctx.fillStyle = rgba(border, 0.85)
                for (var i = 0; i < 3; ++i) {
                    ctx.fillRect(50 + i * 13, 19, 9, 10)
                    ctx.fillRect(50 + i * 13, 34, 9, 10)
                }
                // Fans
                ctx.strokeStyle = rgba(Theme.textSub, 0.7)
                ctx.lineWidth = 1.4
                ctx.beginPath(); ctx.arc(w - 22, h * 0.5, 13, 0, Math.PI * 2); ctx.stroke()
                ctx.beginPath(); ctx.arc(w - 22, h * 0.5, 4, 0, Math.PI * 2); ctx.stroke()
                // PCIe fingers
                ctx.fillStyle = rgba(Theme.accentYellow, 0.9)
                for (var p = 0; p < 7; ++p)
                    ctx.fillRect(22 + p * 5, h - 15, 3, 7)
            } else {
                // Integrated GPU: SoC die with iGPU block and shared memory bus.
                ctx.fillStyle = rgba(card, 1)
                ctx.strokeStyle = rgba(accent, 0.55)
                roundRect(ctx, 8, 10, w - 16, h - 20, 6); ctx.fill(); ctx.stroke()
                ctx.fillStyle = rgba(accent, 0.22)
                roundRect(ctx, 18, 20, 34, 30, 4); ctx.fill()
                ctx.strokeStyle = rgba(accent, 0.9)
                roundRect(ctx, 18, 20, 34, 30, 4); ctx.stroke()
                // shared memory blocks
                ctx.fillStyle = rgba(Theme.accentSecondary, 0.28)
                roundRect(ctx, w - 48, 18, 30, 14, 3); ctx.fill()
                roundRect(ctx, w - 48, 38, 30, 14, 3); ctx.fill()
                ctx.strokeStyle = rgba(Theme.accentSecondary, 0.8)
                for (var l = 0; l < 3; ++l) {
                    ctx.beginPath()
                    ctx.moveTo(52, 26 + l * 6)
                    ctx.lineTo(w - 48, 26 + l * 6)
                    ctx.stroke()
                }
                ctx.beginPath(); ctx.moveTo(40, 36); ctx.lineTo(40, 26); ctx.strokeStyle = rgba(accent, 0.6); ctx.stroke()
            }
        }
    }

    component PartTile: Rectangle {
        id: tile
        property string partKey: ""
        property string glyph: ""
        property string title: ""
        property string valueText: ""
        property string subtitle: ""
        property color accent: Theme.accent
        property bool selected: false
        signal activated()

        Layout.fillWidth: true
        implicitHeight: 88
        radius: Theme.radiusMd
        color: tile.selected
               ? Qt.rgba(tile.accent.r, tile.accent.g, tile.accent.b, 0.16)
               : (tileMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
        border.width: tile.selected ? 2 : 1
        border.color: tile.selected ? tile.accent
                    : (tileMa.containsMouse ? Qt.rgba(tile.accent.r, tile.accent.g, tile.accent.b, 0.65)
                                            : Theme.glassBorder)
        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 3
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Text {
                    text: tile.glyph
                    color: tile.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                }
                Text {
                    Layout.fillWidth: true
                    text: tile.title
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 0.6
                    elide: Text.ElideRight
                }
                Text {
                    text: tile.selected ? "●" : "›"
                    color: tile.selected ? tile.accent : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }
            }
            Text {
                Layout.fillWidth: true
                text: tile.valueText
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 12
                font.bold: true
                elide: Text.ElideRight
                maximumLineCount: 1
            }
            Text {
                Layout.fillWidth: true
                text: tile.subtitle
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 8
                elide: Text.ElideRight
                maximumLineCount: 2
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }
        }
        MouseArea {
            id: tileMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.selectedPart = tile.partKey
                tile.activated()
            }
        }
    }

    // ------------------------------------------------------------ Loading / empty
    ColumnLayout {
        anchors.centerIn: parent
        visible: !SystemMonitor.discoveryReady
        spacing: 10
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰢮"
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 42
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: I18n.t("system.gpumanagertab.detecting_gpus")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 13
        }
    }

    ColumnLayout {
        anchors.centerIn: parent
        width: Math.min(460, Math.max(200, root.width - 48))
        visible: SystemMonitor.discoveryReady && root.gpus.length === 0
        spacing: 10
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰢮"
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 42
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: I18n.t("system.gpumanagertab.no_gpu_detected")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 13
        }
        Text {
            Layout.fillWidth: true
            visible: SystemMonitor.gpuError && SystemMonitor.gpuError.length > 0
            horizontalAlignment: Text.AlignHCenter
            text: SystemMonitor.gpuError || ""
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            wrapMode: Text.WordWrap
        }
    }

    // ------------------------------------------------------------ Main content
    Flickable {
        id: flick
        anchors.fill: parent
        visible: SystemMonitor.discoveryReady && root.gpus.length > 0
        clip: true
        contentWidth: width
        contentHeight: contentCol.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: contentCol
            width: Math.max(0, flick.width - (flick.contentHeight > flick.height ? 10 : 0))
            spacing: 10

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("system.gpumanagertab.gpus")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 18
                        font.weight: Font.Bold
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.selectedGpu
                              ? I18n.t("system.gpumanagertab.device_summary", {
                                    devices: I18n.plural("system.gpumanagertab.device_count",
                                                         root.gpus.length),
                                    vendor: root.selectedGpu.vendorLabel
                                        || root.selectedGpu.vendor || "GPU",
                                    type: root.gpuTypeLabel(root.selectedGpu)
                                })
                              : I18n.plural("system.gpumanagertab.device_count",
                                            root.gpus.length)
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }
                PillButton {
                    label: I18n.t("wallpaperpicker.refresh")
                    accent: Theme.accent
                    onClicked: SystemMonitor.refreshHardware()
                }
            }

            // Device cards
            GridLayout {
                Layout.fillWidth: true
                columns: root.gpus.length === 1 ? 1 : (contentCol.width >= 720 ? 2 : 1)
                columnSpacing: 10
                rowSpacing: 10

                Repeater {
                    model: root.gpus.length
                    delegate: Rectangle {
                        id: gpuCard
                        required property int index
                        readonly property var gpu: root.gpus[index] || ({})
                        readonly property bool selected: root.selectedGpuId === gpu.id
                        readonly property var gcaps: gpu.capabilities || ({})
                        readonly property color vc: root.vendorColor(gpu.vendor)

                        Layout.fillWidth: true
                        implicitHeight: 118
                        radius: Theme.radiusLg
                        color: selected
                               ? Qt.rgba(vc.r, vc.g, vc.b, 0.07)
                               : (cardMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                        border.color: selected ? vc : Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                        border.width: selected ? 2 : 1
                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 12

                            GpuArt {
                                Layout.preferredWidth: 108
                                Layout.preferredHeight: 74
                                integrated: gpu.gpuType === "integrated"
                                accentColor: selected ? vc : Qt.rgba(vc.r, vc.g, vc.b, 0.75)
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Text {
                                        Layout.fillWidth: true
                                        text: gpu.name || "GPU"
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }
                                    Rectangle {
                                        implicitWidth: typeBadge.implicitWidth + 10
                                        implicitHeight: 17
                                        radius: 5
                                        color: Qt.rgba(vc.r, vc.g, vc.b, 0.14)
                                        Text {
                                            id: typeBadge
                                            anchors.centerIn: parent
                                            text: root.gpuTypeLabel(gpu)
                                            color: vc
                                            font.family: Theme.fontMono
                                            font.pixelSize: 8
                                            font.bold: true
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        text: gpu.vendorLabel || String(gpu.vendor || "").toUpperCase()
                                        color: vc
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        font.bold: true
                                    }
                                    Text {
                                        text: gpu.driver || "—"
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: gpu.architecture || ""
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }

                                Flow {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: childrenRect.height
                                    spacing: 5

                                    Rectangle {
                                        visible: gcaps.utilization === true
                                        implicitWidth: loadTxt.implicitWidth + 12
                                        implicitHeight: 20
                                        radius: 6
                                        color: Theme.glassBg
                                        border.width: 1
                                        border.color: Theme.glassBorder
                                        Text {
                                            id: loadTxt
                                            anchors.centerIn: parent
                                            text: I18n.t("system.gpumanagertab.load_chip", {
                                                value: root.fmtPct(gpu.gpuUsage)
                                            })
                                            color: gpu.gpuUsage !== null && gpu.gpuUsage >= 0.85
                                                   ? Theme.accentRed : Theme.text
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            font.bold: true
                                        }
                                    }
                                    Rectangle {
                                        visible: gcaps.temperature === true
                                        implicitWidth: tempTxt.implicitWidth + 12
                                        implicitHeight: 20
                                        radius: 6
                                        color: Theme.glassBg
                                        border.width: 1
                                        border.color: Theme.glassBorder
                                        Text {
                                            id: tempTxt
                                            anchors.centerIn: parent
                                            text: I18n.t("system.gpumanagertab.temp_chip", {
                                                value: root.fmtTemp(gpu.temperatureC)
                                            })
                                            color: gpu.temperatureC !== null
                                                   && gpu.temperatureCritC !== null
                                                   && gpu.temperatureC >= gpu.temperatureCritC - 10
                                                   ? Theme.accentRed : Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                    }
                                    Rectangle {
                                        visible: gcaps.frequency === true
                                        implicitWidth: freqTxt.implicitWidth + 12
                                        implicitHeight: 20
                                        radius: 6
                                        color: Theme.glassBg
                                        border.width: 1
                                        border.color: Theme.glassBorder
                                        Text {
                                            id: freqTxt
                                            anchors.centerIn: parent
                                            text: root.fmtFreq(gpu.frequencyMhz)
                                            color: Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                    }
                                    Rectangle {
                                        visible: gcaps.vram === true || gpu.sharedMemory === true
                                        implicitWidth: vramTxt.implicitWidth + 12
                                        implicitHeight: 20
                                        radius: 6
                                        color: Theme.glassBg
                                        border.width: 1
                                        border.color: Theme.glassBorder
                                        Text {
                                            id: vramTxt
                                            anchors.centerIn: parent
                                            text: gcaps.vram === true
                                                  ? I18n.t("system.gpumanagertab.vram_chip", {
                                                        used: root.fmtMiB(gpu.vramUsedMiB),
                                                        total: root.fmtMiB(gpu.vramTotalMiB)
                                                    })
                                                  : I18n.t("system.gpumanagertab.shared_ram")
                                            color: Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                    }
                                    Rectangle {
                                        visible: gcaps.power === true
                                        implicitWidth: powerTxt.implicitWidth + 12
                                        implicitHeight: 20
                                        radius: 6
                                        color: Theme.glassBg
                                        border.width: 1
                                        border.color: Theme.glassBorder
                                        Text {
                                            id: powerTxt
                                            anchors.centerIn: parent
                                            text: root.fmtPower(gpu.powerWatts)
                                            color: Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 4
                                    radius: 2
                                    visible: gcaps.utilization === true
                                    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                    Rectangle {
                                        height: parent.height
                                        radius: parent.radius
                                        width: parent.width * Math.max(0, Math.min(1, gpu.gpuUsage || 0))
                                        color: (gpu.gpuUsage || 0) >= 0.85 ? Theme.accentRed : vc
                                        Behavior on width { NumberAnimation { duration: Theme.animFast } }
                                    }
                                }
                            }
                        }

                        MouseArea {
                            id: cardMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.selectedGpuId !== gpuCard.gpu.id) {
                                    root.selectedGpuId = gpuCard.gpu.id
                                    root.selectedPart = "chip"
                                }
                            }
                        }
                    }
                }
            }

            // Selected GPU KPI cards
            GridLayout {
                Layout.fillWidth: true
                columns: root.columnCount
                columnSpacing: 10
                rowSpacing: 10

                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.gpumanagertab.gpu_load")
                    valueText: root.caps.utilization ? root.fmtPct(root.selectedGpu ? root.selectedGpu.gpuUsage : null) : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.selectedGpu
                              ? I18n.t("system.gpumanagertab.load_subtitle", {
                                    vendor: root.selectedGpu.vendorLabel || "",
                                    driver: root.selectedGpu.driver
                                        || I18n.t("system.gpumanagertab.driver")
                                })
                              : ""
                    accent: root.selectedGpu ? root.vendorColor(root.selectedGpu.vendor) : Theme.accent
                    fraction: root.caps.utilization && root.selectedGpu ? (root.selectedGpu.gpuUsage || 0) : -1
                    available: root.caps.utilization === true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("settings.systemmonitorpage.temperature")
                    valueText: root.caps.temperature ? root.fmtTemp(root.selectedGpu.temperatureC) : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.caps.temperature
                              ? (root.selectedGpu && root.selectedGpu.temperatureCritC !== null
                                 ? I18n.t("system.cpumanagertab.limit_temp_value", {
                                       value: root.fmtTemp(root.selectedGpu.temperatureCritC)
                                   }) : I18n.t("system.gpumanagertab.driver_sensor"))
                              : I18n.t("system.gpumanagertab.driver_does_not_provide_temperature")
                    accent: Theme.accentPeach
                    fraction: root.caps.temperature && root.selectedGpu && root.selectedGpu.temperatureC !== null
                              ? Math.max(0, Math.min(1, root.selectedGpu.temperatureC / 100)) : -1
                    available: root.caps.temperature === true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.gpumanagertab.core_frequency")
                    valueText: root.caps.frequency ? root.fmtFreq(root.selectedGpu.frequencyMhz) : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.caps.frequency && root.selectedGpu && root.selectedGpu.frequencyMaxMhz !== null
                              ? I18n.t("system.cpumanagertab.max_value", {
                                    value: root.fmtFreq(root.selectedGpu.frequencyMaxMhz)
                                }) : I18n.t("system.gpumanagertab.frequency_unavailable")
                    accent: Theme.accentTeal
                    fraction: root.caps.frequency && root.selectedGpu && root.selectedGpu.frequencyMaxMhz
                              ? Math.max(0, Math.min(1, (root.selectedGpu.frequencyMhz || 0) / root.selectedGpu.frequencyMaxMhz)) : -1
                    available: root.caps.frequency === true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: root.memoryTitle(root.selectedGpu)
                    valueText: root.memoryValueText(root.selectedGpu)
                    subtitle: root.memorySubtitle(root.selectedGpu)
                    accent: Theme.accentSecondary
                    fraction: root.memoryFraction(root.selectedGpu)
                    available: root.caps.vram === true || (root.selectedGpu && root.selectedGpu.sharedMemory === true)
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.batterytab.consumption")
                    valueText: root.caps.power ? root.fmtPower(root.selectedGpu.powerWatts) : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.caps.power && root.selectedGpu && root.selectedGpu.powerMaxLimitW !== null
                              ? I18n.t("system.gpumanagertab.max_limit_value", {
                                    value: root.fmtPower(root.selectedGpu.powerMaxLimitW)
                                })
                              : (root.caps.power ? I18n.t("system.gpumanagertab.current_consumption") : I18n.t("system.gpumanagertab.driver_does_not_provide_power"))
                    accent: Theme.accentYellow
                    fraction: root.caps.power && root.selectedGpu && root.selectedGpu.powerMaxLimitW
                              ? Math.max(0, Math.min(1, (root.selectedGpu.powerWatts || 0) / root.selectedGpu.powerMaxLimitW)) : -1
                    available: root.caps.power === true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.gpumanagertab.fan")
                    valueText: root.caps.fan ? root.fmtFan(root.selectedGpu) : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.caps.fan ? I18n.t("system.gpumanagertab.cooling_speed") : I18n.t("system.gpumanagertab.fan_data_unavailable")
                    accent: Theme.accentGreen
                    fraction: root.caps.fan && root.selectedGpu && root.selectedGpu.fanPercent !== null
                              ? Math.max(0, Math.min(1, root.selectedGpu.fanPercent / 100)) : -1
                    available: root.caps.fan === true
                }
            }

            // GPU schematic
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: gpuVisCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                border.width: 1

                ColumnLayout {
                    id: gpuVisCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 9

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            text: I18n.t("system.gpumanagertab.graphics_card_diagram")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            text: I18n.t("system.gpumanagertab.schematic_representation_of_components_not_a")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 9
                            elide: Text.ElideRight
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            text: root.selectedGpu
                                  ? I18n.t("system.gpumanagertab.selected_gpu_summary", {
                                        name: root.selectedGpu.name || "GPU",
                                        type: root.gpuTypeLabel(root.selectedGpu)
                                    })
                                  : ""
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.bold: true
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Text {
                            text: I18n.t("system.gpumanagertab.selected_value", {
                                component: root.componentInfoText()
                            })
                            color: root.selectedGpu ? root.vendorColor(root.selectedGpu.vendor) : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            elide: Text.ElideRight
                            Layout.maximumWidth: Math.min(320, contentCol.width * 0.45)
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: schemaCol.implicitHeight + 26
                        radius: Theme.radiusMd
                        color: Theme.glassBg
                        border.width: 1
                        border.color: Theme.glassBorder
                        clip: true

                        Canvas {
                            anchors.fill: parent
                            opacity: 0.55
                            onPaint: {
                                var ctx = getContext("2d")
                                var w = width
                                var h = height
                                ctx.clearRect(0, 0, w, h)
                                ctx.strokeStyle = root.rgba(Theme.accent, 0.10)
                                ctx.lineWidth = 1
                                for (var i = 0; i < 10; ++i) {
                                    var y = 14 + i * Math.max(12, h / 11)
                                    ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke()
                                }
                                for (var j = 0; j < 16; ++j) {
                                    var x = 18 + j * Math.max(14, w / 17)
                                    ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, h); ctx.stroke()
                                }
                            }
                        }

                        GridLayout {
                            id: schemaCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 13
                            columns: root.schematicColumns
                            columnSpacing: 9
                            rowSpacing: 9

                            PartTile {
                                partKey: "chip"
                                glyph: "󰢮"
                                title: root.selectedGpu && root.selectedGpu.gpuType === "integrated"
                                       ? I18n.t("system.gpumanagertab.gpu_chip_integrated")
                                       : I18n.t("system.gpumanagertab.gpu_chip_title")
                                valueText: root.selectedGpu
                                           ? (root.selectedGpu.name || "GPU")
                                           : I18n.t("audiocontrolpopup.unavailable")
                                subtitle: root.selectedGpu
                                          ? (root.caps.utilization
                                              ? I18n.t("system.gpumanagertab.chip_subtitle", {
                                                    architecture: root.selectedGpu.architecture
                                                        || I18n.t("system.gpumanagertab.architecture"),
                                                    load: root.fmtPct(root.selectedGpu.gpuUsage)
                                                })
                                              : (root.selectedGpu.architecture
                                                 || I18n.t("system.gpumanagertab.architecture")))
                                          : ""
                                accent: root.selectedGpu ? root.vendorColor(root.selectedGpu.vendor) : Theme.accent
                                selected: root.selectedPart === "chip"
                            }
                            PartTile {
                                partKey: "vram"
                                glyph: "󰍛"
                                title: root.selectedGpu && root.selectedGpu.sharedMemory
                                       && !root.caps.vram ? I18n.t("system.gpumanagertab.shared_memory_ram") : "VRAM"
                                valueText: root.memoryValueText(root.selectedGpu)
                                subtitle: root.memorySubtitle(root.selectedGpu)
                                accent: Theme.accentSecondary
                                selected: root.selectedPart === "vram"
                            }
                            PartTile {
                                partKey: "memctl"
                                glyph: "󰓅"
                                title: I18n.t("system.gpumanagertab.memory_controller_2")
                                valueText: root.caps.memoryUtilization
                                           ? root.fmtPct(root.selectedGpu.utilizationMemory !== null
                                                         ? root.selectedGpu.utilizationMemory
                                                         : root.selectedGpu.memoryBusy)
                                           : (root.caps.memoryFrequency
                                              ? root.fmtFreq(root.selectedGpu.memoryFrequencyMhz) : I18n.t("audiocontrolpopup.unavailable"))
                                subtitle: root.caps.memoryFrequency
                                          ? I18n.t("system.gpumanagertab.frequency_value", {
                                                value: root.fmtFreq(root.selectedGpu.memoryFrequencyMhz)
                                            }) : I18n.t("system.gpumanagertab.controller_telemetry")
                                accent: Theme.accentSapphire
                                selected: root.selectedPart === "memctl"
                            }
                            PartTile {
                                partKey: "power"
                                glyph: "󰚥"
                                title: I18n.t("system.gpumanagertab.power_2")
                                valueText: root.caps.power
                                           ? root.fmtPower(root.selectedGpu.powerWatts) : I18n.t("audiocontrolpopup.unavailable")
                                subtitle: root.caps.power && root.selectedGpu
                                          ? I18n.t("system.gpumanagertab.power_limit_max_line", {
                                                limit: root.selectedGpu.powerLimitW !== null
                                                    ? root.fmtPower(root.selectedGpu.powerLimitW) : "—",
                                                max: root.selectedGpu.powerMaxLimitW !== null
                                                    ? root.fmtPower(root.selectedGpu.powerMaxLimitW) : "—"
                                            })
                                          : I18n.t("system.gpumanagertab.power_sensor_unavailable")
                                accent: Theme.accentYellow
                                selected: root.selectedPart === "power"
                            }
                            PartTile {
                                partKey: "cooling"
                                glyph: "❄"
                                title: I18n.t("system.gpumanagertab.cooling_2")
                                valueText: root.caps.temperature
                                           ? root.fmtTemp(root.selectedGpu.temperatureC) : I18n.t("audiocontrolpopup.unavailable")
                                subtitle: root.caps.fan
                                          ? I18n.t("system.gpumanagertab.fan_speed_value", {
                                                value: root.fmtFan(root.selectedGpu)
                                            }) : I18n.t("system.gpumanagertab.fan_unavailable")
                                accent: Theme.accentPeach
                                selected: root.selectedPart === "cooling"
                            }
                            PartTile {
                                partKey: "pcie"
                                glyph: "󰈀"
                                title: I18n.t("system.gpumanagertab.bus_pcie_2")
                                valueText: root.pcieShort(root.selectedGpu)
                                subtitle: root.selectedGpu
                                          ? (root.selectedGpu.runtimeStatus
                                              ? I18n.t("system.gpumanagertab.component_bus_status", {
                                                    bus: root.selectedGpu.busId || "—",
                                                    status: root.selectedGpu.runtimeStatus
                                                })
                                              : I18n.t("system.gpumanagertab.component_bus", {
                                                    bus: root.selectedGpu.busId || "—"
                                                }))
                                          : ""
                                accent: Theme.accentTeal
                                selected: root.selectedPart === "pcie"
                            }
                        }
                    }

                    // Selected component detail
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: compCol.implicitHeight + 22
                        radius: Theme.radiusMd
                        color: Theme.glassBg
                        border.width: 1
                        border.color: Theme.glassBorder

                        ColumnLayout {
                            id: compCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 7
                                Rectangle {
                                    implicitWidth: 7
                                    implicitHeight: 7
                                    radius: 3.5
                                    color: root.selectedGpu ? root.vendorColor(root.selectedGpu.vendor) : Theme.accent
                                }
                                Text {
                                    text: I18n.t("system.gpumanagertab.component_heading", {
                                        name: root.partialLabel(root.selectedPart).toUpperCase()
                                    })
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                    font.letterSpacing: 0.6
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: root.componentInfoText()
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: contentCol.width * 0.55
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: contentCol.width >= 640 ? 2 : 1
                                columnSpacing: 18
                                rowSpacing: 2
                                visible: root.selectedPart === "chip"
                                KV { label: I18n.t("system.cpumanagertab.model"); value: root.selectedGpu ? (root.selectedGpu.name || "—") : "" }
                                KV { label: I18n.t("system.cpumanagertab.architecture"); value: root.selectedGpu ? (root.selectedGpu.architecture || I18n.t("audiocontrolpopup.unavailable")) : "" }
                                KV { label: I18n.t("system.gpumanagertab.gpu_type"); value: root.selectedGpu ? root.gpuTypeLabel(root.selectedGpu) : "" }
                                KV { label: I18n.t("system.cpumanagertab.manufacturer"); value: root.selectedGpu ? (root.selectedGpu.vendorLabel || root.selectedGpu.vendor || "—") : "" }
                                KV { label: I18n.t("system.cpumanagertab.driver_2"); value: root.selectedGpu ? root.versionedDriverText(root.selectedGpu) : "" }
                                KV { label: I18n.t("system.cpumanagertab.download"); value: root.caps.utilization ? root.fmtPct(root.selectedGpu.gpuUsage) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.core_frequency"); value: root.caps.frequency ? root.fmtFreq(root.selectedGpu.frequencyMhz) : I18n.t("audiocontrolpopup.unavailable") }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: contentCol.width >= 640 ? 2 : 1
                                columnSpacing: 18
                                rowSpacing: 2
                                visible: root.selectedPart === "vram"
                                KV { label: I18n.t("system.gpumanagertab.memory_type"); value: root.selectedGpu && root.caps.vram ? I18n.t("system.gpumanagertab.dedicated_vram_2") : (root.selectedGpu && root.selectedGpu.sharedMemory ? I18n.t("system.gpumanagertab.shared_system_ram") : I18n.t("audiocontrolpopup.unavailable")) }
                                KV { label: I18n.t("system.gpumanagertab.total_capacity"); value: root.selectedGpu && root.caps.vram ? root.fmtMiB(root.selectedGpu.vramTotalMiB) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.used"); value: root.selectedGpu && root.caps.vramUsage ? root.fmtMiB(root.selectedGpu.vramUsedMiB) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("monitorpage.free"); value: root.selectedGpu && root.caps.vram ? root.fmtMiB(root.selectedGpu.vramFreeMiB) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.usage"); value: root.selectedGpu && root.caps.vramUsage ? root.fmtPct(root.selectedGpu.vramUsage) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.memory_frequency"); value: root.caps.memoryFrequency ? root.fmtFreq(root.selectedGpu.memoryFrequencyMhz) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.memory_vendor"); value: root.selectedGpu && _trim(root.selectedGpu.vramVendor).length > 0 ? root.selectedGpu.vramVendor : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.shared_ram"); value: root.selectedGpu && root.selectedGpu.sharedMemory ? I18n.t("system.gpumanagertab.shared_ram_value", {
                                        used: (root.memory.usedGiB || 0).toFixed(1),
                                        total: (root.memory.totalGiB || 0).toFixed(1)
                                    }) : I18n.t("system.gpumanagertab.not_applicable") }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: contentCol.width >= 640 ? 2 : 1
                                columnSpacing: 18
                                rowSpacing: 2
                                visible: root.selectedPart === "memctl"
                                KV { label: I18n.t("system.gpumanagertab.controller_load"); value: root.caps.memoryUtilization ? root.fmtPct(root.selectedGpu.utilizationMemory !== null ? root.selectedGpu.utilizationMemory : root.selectedGpu.memoryBusy) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.memory_frequency"); value: root.caps.memoryFrequency ? root.fmtFreq(root.selectedGpu.memoryFrequencyMhz) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.max_memory_frequency"); value: root.selectedGpu && root.selectedGpu.memoryFrequencyMaxMhz !== null ? root.fmtFreq(root.selectedGpu.memoryFrequencyMaxMhz) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.gtt_shared"); value: root.selectedGpu && root.selectedGpu.gttTotalMiB !== null ? root.memoryPairValue(root.selectedGpu.gttUsedMiB, root.selectedGpu.gttTotalMiB) : I18n.t("audiocontrolpopup.unavailable") }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: contentCol.width >= 640 ? 2 : 1
                                columnSpacing: 18
                                rowSpacing: 2
                                visible: root.selectedPart === "power"
                                KV { label: I18n.t("system.gpumanagertab.current_power"); value: root.caps.power ? root.fmtPower(root.selectedGpu.powerWatts) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.current_limit"); value: root.selectedGpu && root.selectedGpu.powerLimitW !== null ? root.fmtPower(root.selectedGpu.powerLimitW) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.max_limit_2"); value: root.selectedGpu && root.selectedGpu.powerMaxLimitW !== null ? root.fmtPower(root.selectedGpu.powerMaxLimitW) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.min_limit"); value: root.selectedGpu && root.selectedGpu.powerMinLimitW !== null ? root.fmtPower(root.selectedGpu.powerMinLimitW) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.cpumanagertab.voltage"); value: root.caps.voltage ? root.fmtVoltage(root.selectedGpu.voltageV) : I18n.t("audiocontrolpopup.unavailable") }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: contentCol.width >= 640 ? 2 : 1
                                columnSpacing: 18
                                rowSpacing: 2
                                visible: root.selectedPart === "cooling"
                                KV { label: I18n.t("settings.systemmonitorpage.temperature"); value: root.caps.temperature ? root.fmtTemp(root.selectedGpu.temperatureC) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.cpumanagertab.critical_temperature"); value: root.selectedGpu && root.selectedGpu.temperatureCritC !== null ? root.fmtTemp(root.selectedGpu.temperatureCritC) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.fan"); value: root.caps.fan ? root.fmtFan(root.selectedGpu) : I18n.t("audiocontrolpopup.unavailable") }
                                KV { label: I18n.t("system.gpumanagertab.fan_speed"); value: root.selectedGpu && root.selectedGpu.fanRpm !== null ? I18n.t("system.gpumanagertab.rpm_value", {
                                        value: Math.round(root.selectedGpu.fanRpm)
                                    }) : (root.selectedGpu && root.selectedGpu.fanPercent !== null ? (Math.round(root.selectedGpu.fanPercent) + "%") : I18n.t("audiocontrolpopup.unavailable")) }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: contentCol.width >= 640 ? 2 : 1
                                columnSpacing: 18
                                rowSpacing: 2
                                visible: root.selectedPart === "pcie"
                                KV { label: I18n.t("system.diskmanagertab.interface"); value: root.pcieText(root.selectedGpu) }
                                KV { label: I18n.t("system.gpumanagertab.label_bus_id"); value: root.selectedGpu ? (root.selectedGpu.busId || I18n.t("audiocontrolpopup.unavailable")) : "" }
                                KV { label: I18n.t("system.gpumanagertab.speed_width"); value: root.selectedGpu ? I18n.t("system.gpumanagertab.speed_width_value", {
                                        speed: _trim(root.selectedGpu.linkSpeed) || "—",
                                        width: root.selectedGpu.linkWidth !== null ? root.selectedGpu.linkWidth : "—"
                                    }) : "" }
                                KV { label: I18n.t("system.gpumanagertab.label_runtime_pm"); value: root.selectedGpu ? root.runtimePmText(root.selectedGpu) : "" }
                            }
                        }
                    }
                }
            }

            // Charts section
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: I18n.t("system.cpumanagertab.charts")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 1.0
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: I18n.t("system.cpumanagertab.period")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 10
                }
                Repeater {
                    model: root.periodOptions
                    delegate: PillButton {
                        required property var modelData
                        label: modelData.label
                        selected: root.period === modelData.value
                        accent: Theme.accent
                        onClicked: root.period = modelData.value
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                visible: root.hasAnyCharts()
                columns: root.chartColumns
                columnSpacing: 10
                rowSpacing: 10

                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    visible: root.caps.utilization === true || root.caps.memoryUtilization === true
                    title: root.caps.utilization === true ? I18n.t("system.gpumanagertab.gpu_load") : I18n.t("system.gpumanagertab.memory_controller_load")
                    subtitle: root.caps.utilization && root.caps.memoryUtilization ? I18n.t("system.gpumanagertab.gpu_memory_controller") : ""
                    valueText: root.caps.utilization
                               ? root.fmtPct(root.selectedGpu ? root.selectedGpu.gpuUsage : null)
                               : root.fmtPct(root.selectedGpu
                                             ? (root.selectedGpu.utilizationMemory !== null
                                                ? root.selectedGpu.utilizationMemory : root.selectedGpu.memoryBusy)
                                             : null)
                    series: root.seriesFor("load")
                    period: root.period
                    maxValue: 100
                    accent: root.caps.utilization === true && root.selectedGpu
                            ? root.vendorColor(root.selectedGpu.vendor) : Theme.accentSapphire
                    formatter: function(v) { return Math.round(v) + "%" }
                    available: root.caps.utilization === true || root.caps.memoryUtilization === true
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    visible: root.caps.frequency === true
                    title: I18n.t("system.gpumanagertab.core_frequency")
                    subtitle: root.selectedGpu && root.selectedGpu.frequencyMaxMhz !== null
                              ? I18n.t("system.cpumanagertab.max_value", {
                                    value: root.fmtFreq(root.selectedGpu.frequencyMaxMhz)
                                }) : ""
                    valueText: root.fmtFreq(root.selectedGpu ? root.selectedGpu.frequencyMhz : null)
                    series: root.seriesFor("freq")
                    period: root.period
                    autoScale: true
                    minMax: 1000
                    accent: Theme.accentTeal
                    formatter: function(v) { return root.fmtFreq(v) }
                    available: root.caps.frequency === true
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    visible: root.caps.memoryFrequency === true
                    title: I18n.t("system.gpumanagertab.memory_frequency")
                    subtitle: root.selectedGpu && root.selectedGpu.memoryFrequencyMaxMhz !== null
                              ? I18n.t("system.cpumanagertab.max_value", {
                                    value: root.fmtFreq(root.selectedGpu.memoryFrequencyMaxMhz)
                                }) : ""
                    valueText: root.fmtFreq(root.selectedGpu ? root.selectedGpu.memoryFrequencyMhz : null)
                    series: root.seriesFor("memFreq")
                    period: root.period
                    autoScale: true
                    minMax: 1000
                    accent: Theme.accentSecondary
                    formatter: function(v) { return root.fmtFreq(v) }
                    available: root.caps.memoryFrequency === true
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    visible: root.caps.temperature === true
                    title: I18n.t("settings.systemmonitorpage.temperature")
                    subtitle: root.selectedGpu && root.selectedGpu.temperatureCritC !== null
                              ? I18n.t("system.cpumanagertab.limit_temp_value", {
                                    value: root.fmtTemp(root.selectedGpu.temperatureCritC)
                                }) : "GPU"
                    valueText: root.fmtTemp(root.selectedGpu ? root.selectedGpu.temperatureC : null)
                    series: root.seriesFor("temp")
                    period: root.period
                    autoScale: true
                    minMax: 100
                    thresholdValue: root.selectedGpu && root.selectedGpu.temperatureCritC !== null
                                    ? root.selectedGpu.temperatureCritC : -1
                    accent: Theme.accentPeach
                    formatter: function(v) { return Math.round(v) + "°C" }
                    available: root.caps.temperature === true
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    visible: root.caps.vramUsage === true
                    title: I18n.t("system.gpumanagertab.vram_usage")
                    subtitle: root.selectedGpu
                              ? root.memoryPairValue(root.selectedGpu.vramUsedMiB,
                                                     root.selectedGpu.vramTotalMiB)
                              : ""
                    valueText: root.selectedGpu ? root.fmtPct(root.selectedGpu.vramUsage) : ""
                    series: root.seriesFor("vram")
                    period: root.period
                    maxValue: 100
                    accent: Theme.accentSecondary
                    formatter: function(v) { return Math.round(v) + "%" }
                    available: root.caps.vramUsage === true
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    visible: root.caps.power === true
                    title: I18n.t("system.batterytab.consumption")
                    subtitle: root.selectedGpu && root.selectedGpu.powerMaxLimitW !== null
                              ? I18n.t("system.cpumanagertab.max_value", {
                                    value: root.fmtPower(root.selectedGpu.powerMaxLimitW)
                                }) : "GPU"
                    valueText: root.fmtPower(root.selectedGpu ? root.selectedGpu.powerWatts : null)
                    series: root.seriesFor("power")
                    period: root.period
                    autoScale: true
                    minMax: 10
                    accent: Theme.accentYellow
                    formatter: function(v) { return root.fmtPower(v) }
                    available: root.caps.power === true
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    visible: root.caps.fan === true
                    title: I18n.t("system.gpumanagertab.fan_speed")
                    subtitle: root.selectedGpu && root.selectedGpu.fanPercent !== null
                              ? I18n.t("system.gpumanagertab.pwm_percentage") : I18n.t("system.gpumanagertab.rpm_2")
                    valueText: root.fmtFan(root.selectedGpu)
                    series: root.seriesFor("fan")
                    period: root.period
                    maxValue: 100
                    autoScale: root.selectedGpu && root.selectedGpu.fanPercent === null
                    minMax: 1000
                    accent: Theme.accentGreen
                    formatter: function(v) {
                        if (root.selectedGpu && root.selectedGpu.fanPercent !== null
                                && root.selectedGpu.fanPercent !== undefined)
                            return Math.round(v) + "%"
                        return I18n.t("system.gpumanagertab.rpm_value", {
                                value: Math.round(v)
                            })
                    }
                    available: root.caps.fan === true
                }
            }

            Rectangle {
                Layout.fillWidth: true
                visible: !root.hasAnyCharts()
                implicitHeight: 64
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                border.width: 1
                Text {
                    anchors.centerIn: parent
                    width: parent.width - 32
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.t("system.gpumanagertab.the_driver_does_not_provide_numeric_metrics")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }
            }

            // Detailed sections
            GridLayout {
                Layout.fillWidth: true
                columns: contentCol.width >= 720 ? 2 : 1
                columnSpacing: 10
                rowSpacing: 10

                // Main characteristics
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: mainInfoCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: mainInfoCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        Text {
                            text: I18n.t("system.gpumanagertab.main_characteristics")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        KV { label: I18n.t("system.cpumanagertab.manufacturer"); value: root.selectedGpu ? (root.selectedGpu.vendorLabel || root.selectedGpu.vendor || I18n.t("system.batterytab.unknown")) : "" }
                        KV { label: I18n.t("system.cpumanagertab.model"); value: root.selectedGpu ? (root.selectedGpu.name || I18n.t("system.batterytab.unknown")) : "" }
                        KV { label: I18n.t("system.gpumanagertab.label_pci_vendor_id"); value: root.selectedGpu && _trim(root.selectedGpu.vendorId).length > 0 ? root.selectedGpu.vendorId : I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.gpumanagertab.label_pci_device_id"); value: root.selectedGpu && _trim(root.selectedGpu.deviceId).length > 0 ? root.selectedGpu.deviceId : I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            visible: root.selectedGpu !== null && _trim(root.selectedGpu.subsystemVendorId).length > 0
                            label: I18n.t("system.gpumanagertab.label_pci_subsystem")
                            value: root.selectedGpu
                                   ? (_trim(root.selectedGpu.subsystemVendorId) + ":" + _trim(root.selectedGpu.subsystemDeviceId)) : ""
                        }
                        KV { label: I18n.t("system.cpumanagertab.architecture"); value: root.selectedGpu ? (root.selectedGpu.architecture || I18n.t("audiocontrolpopup.unavailable")) : "" }
                        KV { label: I18n.t("system.gpumanagertab.gpu_type"); value: root.selectedGpu ? root.gpuTypeLabel(root.selectedGpu) : "" }
                        KV { label: I18n.t("system.gpumanagertab.pcie_interface"); value: root.pcieText(root.selectedGpu) }
                        KV { label: I18n.t("system.cpumanagertab.driver_2"); value: root.selectedGpu ? (root.selectedGpu.driver || I18n.t("audiocontrolpopup.unavailable")) : "" }
                        KV { label: I18n.t("system.gpumanagertab.driver_version"); value: root.selectedGpu && _trim(root.selectedGpu.driverVersion).length > 0 ? root.selectedGpu.driverVersion : I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.gpumanagertab.label_bus_id"); value: root.selectedGpu && _trim(root.selectedGpu.busId).length > 0 ? root.selectedGpu.busId : I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.gpumanagertab.label_pci_class"); value: root.selectedGpu && _trim(root.selectedGpu.pciClass).length > 0 ? root.selectedGpu.pciClass : I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.gpumanagertab.label_boot_vga"); value: root.selectedGpu ? (root.selectedGpu.bootVga ? I18n.t("system.gpumanagertab.yes") : I18n.t("system.gpumanagertab.no")) : "" }
                        KV { label: I18n.t("system.gpumanagertab.label_runtime_pm"); value: root.selectedGpu ? root.runtimePmText(root.selectedGpu) : "" }
                        KV { visible: root.selectedGpu !== null && _trim(root.selectedGpu.vbios).length > 0; label: I18n.t("system.gpumanagertab.label_vbios"); value: root.selectedGpu ? root.selectedGpu.vbios : "" }
                        KV { visible: root.selectedGpu !== null && _trim(root.selectedGpu.uuid).length > 0; label: I18n.t("system.gpumanagertab.label_uuid"); value: root.selectedGpu ? root.selectedGpu.uuid : "" }
                        KV { label: I18n.t("system.gpumanagertab.label_numa_node"); value: root.selectedGpu && root.selectedGpu.numaNode !== null ? String(root.selectedGpu.numaNode) : I18n.t("audiocontrolpopup.unavailable") }
                    }
                }

                // GPU Performance
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: perfInfoCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: perfInfoCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        Text {
                            text: I18n.t("system.gpumanagertab.gpu_performance")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        KV { label: I18n.t("system.gpumanagertab.gpu_load"); value: root.caps.utilization ? root.fmtPct(root.selectedGpu.gpuUsage) : I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            label: I18n.t("system.gpumanagertab.memory_controller")
                            value: root.caps.memoryUtilization
                                   ? root.fmtPct(root.selectedGpu.utilizationMemory !== null
                                                 ? root.selectedGpu.utilizationMemory
                                                 : root.selectedGpu.memoryBusy)
                                   : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV {
                            label: I18n.t("system.gpumanagertab.core_frequency")
                            value: root.caps.frequency
                                   ? (root.selectedGpu.frequencyMinMhz !== null
                                      ? I18n.t("system.gpumanagertab.frequency_range_value", {
                                            current: root.fmtFreq(root.selectedGpu.frequencyMhz),
                                            min: root.fmtFreq(root.selectedGpu.frequencyMinMhz),
                                            max: root.fmtFreq(root.selectedGpu.frequencyMaxMhz)
                                        })
                                      : root.fmtFreq(root.selectedGpu.frequencyMhz))
                                   : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV {
                            visible: root.selectedGpu !== null && root.selectedGpu.frequencyBoostMhz !== null
                            label: I18n.t("system.gpumanagertab.boost_frequency")
                            value: root.selectedGpu ? root.fmtFreq(root.selectedGpu.frequencyBoostMhz) : ""
                        }
                        KV {
                            label: I18n.t("system.gpumanagertab.memory_frequency")
                            value: root.caps.memoryFrequency
                                   ? (root.selectedGpu.memoryFrequencyMaxMhz !== null
                                      ? I18n.t("system.gpumanagertab.memory_frequency_max_value", {
                                            current: root.fmtFreq(root.selectedGpu.memoryFrequencyMhz),
                                            max: root.fmtFreq(root.selectedGpu.memoryFrequencyMaxMhz)
                                        })
                                      : root.fmtFreq(root.selectedGpu.memoryFrequencyMhz))
                                   : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV { label: I18n.t("settings.systemmonitorpage.temperature"); value: root.caps.temperature ? root.fmtTemp(root.selectedGpu.temperatureC) : I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            label: I18n.t("system.cpumanagertab.critical_temperature")
                            value: root.selectedGpu && root.selectedGpu.temperatureCritC !== null
                                   ? root.fmtTemp(root.selectedGpu.temperatureCritC) : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV { label: I18n.t("system.batterytab.consumption"); value: root.caps.power ? root.fmtPower(root.selectedGpu.powerWatts) : I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            label: I18n.t("system.gpumanagertab.power_limits")
                            value: root.selectedGpu
                                   ? root.powerLimitsText(root.selectedGpu)
                                   : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV {
                            label: I18n.t("system.cpumanagertab.voltage")
                            value: root.caps.voltage ? root.fmtVoltage(root.selectedGpu ? root.selectedGpu.voltageV : null) : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV { label: I18n.t("system.gpumanagertab.fan"); value: root.caps.fan ? root.fmtFan(root.selectedGpu) : I18n.t("audiocontrolpopup.unavailable") }
                        Text {
                            Layout.fillWidth: true
                            visible: root.selectedGpu !== null && !!root.selectedGpu.engineUsage
                                     && Object.keys(root.selectedGpu.engineUsage || ({})).length > 0
                            text: I18n.t("system.gpumanagertab.block_load_value", {
                                blocks: root.selectedGpu && root.selectedGpu.engineUsage
                                    ? Object.keys(root.selectedGpu.engineUsage).map(function(k) {
                                          return k + " " + Math.round(root.selectedGpu.engineUsage[k]) + "%"
                                      }).join(" · ")
                                    : ""
                            })
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: root.selectedGpu !== null && !!root.selectedGpu.telemetryError
                                     && String(root.selectedGpu.telemetryError).length > 0
                            text: I18n.t("system.gpumanagertab.telemetry_error_value", {
                                error: root.selectedGpu ? root.selectedGpu.telemetryError : ""
                            })
                            color: Theme.accentYellow
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                    }
                }

                // VRAM / memory
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: vramCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: vramCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        Text {
                            text: I18n.t("system.gpumanagertab.gpu_memory_2")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        KV {
                            visible: root.selectedGpu !== null && root.selectedGpu.sharedMemory === true && root.caps.vram !== true
                            label: I18n.t("system.diskmanagertab.type")
                            value: I18n.t("system.gpumanagertab.shared_system_memory_not_dedicated_vram")
                        }
                        KV {
                            visible: root.caps.vram === true
                            label: I18n.t("system.gpumanagertab.total_vram")
                            value: root.selectedGpu ? root.fmtMiB(root.selectedGpu.vramTotalMiB) : ""
                        }
                        KV {
                            visible: root.caps.vram === true
                            label: I18n.t("system.gpumanagertab.used_free")
                            value: root.selectedGpu
                                   ? root.memoryPairValue(root.selectedGpu.vramUsedMiB,
                                                          root.selectedGpu.vramFreeMiB) : ""
                        }
                        KV {
                            visible: root.caps.vram === true
                            label: I18n.t("system.gpumanagertab.vram_usage")
                            value: root.selectedGpu ? root.fmtPct(root.selectedGpu.vramUsage) : ""
                        }
                        KV {
                            label: I18n.t("system.gpumanagertab.memory_frequency")
                            value: root.caps.memoryFrequency
                                   ? (root.selectedGpu.memoryFrequencyMaxMhz !== null
                                      ? I18n.t("system.gpumanagertab.memory_frequency_max_value", {
                                            current: root.fmtFreq(root.selectedGpu.memoryFrequencyMhz),
                                            max: root.fmtFreq(root.selectedGpu.memoryFrequencyMaxMhz)
                                        })
                                      : root.fmtFreq(root.selectedGpu.memoryFrequencyMhz))
                                   : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV {
                            label: I18n.t("system.gpumanagertab.memory_vendor")
                            value: root.selectedGpu && _trim(root.selectedGpu.vramVendor).length > 0
                                   ? root.selectedGpu.vramVendor : I18n.t("audiocontrolpopup.unavailable")
                        }
                        KV {
                            label: I18n.t("system.gpumanagertab.memory_type")
                            value: root.caps.vram
                                   ? I18n.t("system.gpumanagertab.not_available_driver_does_not_provide_memory")
                                   : I18n.t("system.gpumanagertab.not_applicable")
                        }
                        KV {
                            visible: root.selectedGpu !== null && root.selectedGpu.gttTotalMiB !== null
                            label: I18n.t("system.gpumanagertab.gtt_shared")
                            value: root.selectedGpu
                                   ? root.memoryPairValue(root.selectedGpu.gttUsedMiB,
                                                          root.selectedGpu.gttTotalMiB) : ""
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3
                            visible: root.selectedGpu !== null && root.selectedGpu.sharedMemory === true
                                     && root.caps.vram !== true
                            Text {
                                text: I18n.t("system.gpumanagertab.shared_system_memory_ram")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                                font.letterSpacing: 0.8
                            }
                            KV {
                                label: I18n.t("system.gpumanagertab.total_ram")
                                value: I18n.t("system.gpumanagertab.gigabytes_value", {
                                    value: (root.memory.totalGiB || 0).toFixed(1)
                                })
                            }
                            KV {
                                label: I18n.t("system.gpumanagertab.ram_used")
                                value: I18n.t("system.gpumanagertab.ram_used_value", {
                                    used: (root.memory.usedGiB || 0).toFixed(1),
                                    percent: Math.round((root.memory.usage || 0) * 100)
                                })
                            }
                            KV {
                                label: I18n.t("system.gpumanagertab.free_ram")
                                value: I18n.t("system.gpumanagertab.gigabytes_value", {
                                    value: (root.memory.availableGiB || 0).toFixed(1)
                                })
                            }
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("system.gpumanagertab.integrated_graphics_use_system_memory_these")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 9
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !root.caps.vram && !(root.selectedGpu && root.selectedGpu.sharedMemory === true)
                            text: I18n.t("system.gpumanagertab.vram_capacity_data_is_unavailable_for_this_d")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                    }
                }

                // Additional info
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: addInfoCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: addInfoCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        Text {
                            text: I18n.t("system.gpumanagertab.additional_information")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("system.gpumanagertab.active_graphics_processes")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 3
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: root.selectedGpu !== null && (root.selectedGpu.processes || []).length === 0
                            text: root.selectedGpu && root.selectedGpu.vendor === "nvidia"
                                  ? (root.caps.processes ? I18n.t("system.gpumanagertab.no_active_compute_processes_nvidia_smi") : I18n.t("system.gpumanagertab.process_list_unavailable"))
                                  : I18n.t("system.gpumanagertab.the_driver_does_not_provide_a_list_of_active")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3
                            visible: root.selectedGpu !== null && (root.selectedGpu.processes || []).length > 0
                            Repeater {
                                model: root.selectedGpu ? (root.selectedGpu.processes || []).length : 0
                                delegate: RowLayout {
                                    required property int index
                                    readonly property var proc: root.selectedGpu
                                        ? ((root.selectedGpu.processes || [])[index] || ({})) : ({})
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        text: I18n.t("system.gpumanagertab.pid_value", {
                                            pid: proc.pid !== undefined ? proc.pid : "—"
                                        })
                                        color: Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: proc.name || "—"
                                        color: Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: proc.usedMiB !== null && proc.usedMiB !== undefined
                                              ? root.fmtMiB(proc.usedMiB) : "—"
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("system.gpumanagertab.graphics_api")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 4
                        }
                        Flow {
                            Layout.fillWidth: true
                            Layout.preferredHeight: childrenRect.height
                            spacing: 5
                            visible: root.selectedGpu !== null && (root.selectedGpu.apis || []).length > 0
                            Repeater {
                                model: root.selectedGpu ? (root.selectedGpu.apis || []).length : 0
                                delegate: Rectangle {
                                    required property int index
                                    readonly property string apiName: root.selectedGpu
                                        ? ((root.selectedGpu.apis || [])[index] || "") : ""
                                    implicitWidth: apiTxt.implicitWidth + 14
                                    implicitHeight: 22
                                    radius: 7
                                    color: Theme.glassBg
                                    border.width: 1
                                    border.color: Theme.glassBorder
                                    Text {
                                        id: apiTxt
                                        anchors.centerIn: parent
                                        text: apiName
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        font.bold: true
                                    }
                                }
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !root.selectedGpu || (root.selectedGpu.apis || []).length === 0
                            text: I18n.t("system.gpumanagertab.available_graphics_apis_not_detected")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("system.gpumanagertab.cooling_and_driver_status")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 4
                        }
                        KV { label: I18n.t("system.gpumanagertab.temperature_limit"); value: root.caps.temperature ? (root.selectedGpu.temperatureCritC !== null
                                ? I18n.t("system.gpumanagertab.temperature_limit_value", {
                                      temp: root.fmtTemp(root.selectedGpu.temperatureC),
                                      limit: root.fmtTemp(root.selectedGpu.temperatureCritC)
                                  })
                                : root.fmtTemp(root.selectedGpu.temperatureC)) : I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.gpumanagertab.fan"); value: root.caps.fan ? root.fmtFan(root.selectedGpu) : I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.gpumanagertab.driver_status"); value: root.selectedGpu ? root.driverStatusText(root.selectedGpu) : "" }
                        KV { label: I18n.t("system.gpumanagertab.label_power_state"); value: root.selectedGpu && _trim(root.selectedGpu.powerState).length > 0 ? root.selectedGpu.powerState : I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            label: I18n.t("system.gpumanagertab.telemetry")
                            value: root.selectedGpu ? (root.selectedGpu.source || "—") : ""
                        }

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("system.gpumanagertab.available_capabilities")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 4
                        }
                        Flow {
                            Layout.fillWidth: true
                            Layout.preferredHeight: childrenRect.height
                            spacing: 5
                            Repeater {
                                model: root.capabilityKeys
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool ok: root.caps && root.caps[modelData.key] === true
                                    implicitWidth: capRow.implicitWidth + 14
                                    implicitHeight: 22
                                    radius: 7
                                    color: ok
                                           ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.10)
                                           : Theme.glassBg
                                    border.width: 1
                                    border.color: ok
                                                  ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.35)
                                                  : Theme.glassBorder
                                    RowLayout {
                                        id: capRow
                                        anchors.centerIn: parent
                                        spacing: 5
                                        Text {
                                            text: ok ? "●" : "○"
                                            color: ok ? Theme.accentGreen : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 8
                                        }
                                        Text {
                                            text: modelData.label
                                            color: ok ? Theme.textSub : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 8
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }
        }
    }
}
