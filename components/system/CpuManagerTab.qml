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
    property string selectedCoreId: ""
    property int selectedPackageId: -1
    property int period: 60
    property bool showAllCoreHistories: false

    readonly property var info: SystemMonitor.cpuInfo || ({})
    readonly property var caps: SystemMonitor.cpuCapabilities || ({})
    readonly property var cores: SystemMonitor.cpuCores || []
    readonly property var packages: SystemMonitor.cpuPackages || []
    readonly property var policies: SystemMonitor.cpuFreqPolicies || []
    readonly property var sensors: SystemMonitor.cpuSensors || []
    readonly property var powerInfo: SystemMonitor.cpuPowerInfo || ({ watts: null, hwmonWatts: null, voltageV: null, domains: [], limits: [] })
    readonly property var history: SystemMonitor.cpuDetailHistory || ({ load: [], avgFreq: [], maxFreq: [], temp: [], maxTemp: [], power: [], voltage: [], perCore: {} })

    readonly property var visibleCores: {
        if (packages.length <= 1 || selectedPackageId < 0)
            return cores
        var out = []
        for (var i = 0; i < cores.length; ++i)
            if (cores[i].packageId === selectedPackageId)
                out.push(cores[i])
        return out.length > 0 ? out : cores
    }

    readonly property var selectedCore: {
        for (var i = 0; i < cores.length; ++i)
            if (cores[i].id === selectedCoreId)
                return cores[i]
        return coreAt(visibleCores, 0)
    }

    readonly property int columnCount: contentCol.width >= 760 ? 3 : 2
    readonly property int chartColumns: contentCol.width >= 720 ? 2 : 1
    readonly property int coreGridColumns: Math.max(2, Math.min(8, Math.floor(contentCol.width / 150)))
    readonly property bool compactCores: cores.length > 64
    readonly property bool coreHistoryGridVisible: visibleCores.length > 0
            && visibleCores.length <= 64
            && (visibleCores.length <= 16 || showAllCoreHistories)

    readonly property var periodOptions: [
        { value: 60, label: I18n.t("settings.systemmonitorpage.60_p") },
        { value: 180, label: I18n.t("system.cpumanagertab.3_min") },
        { value: 300, label: I18n.t("system.cpumanagertab.5_min") }
    ]

    function coreAt(list, idx) {
        return (list && list.length > idx && idx >= 0) ? list[idx] : null
    }

    function syncSelection() {
        var pkgs = SystemMonitor.cpuPackages || []
        var pkgOk = false
        for (var i = 0; i < pkgs.length; ++i) {
            if (pkgs[i].id === root.selectedPackageId)
                pkgOk = true
        }
        if (!pkgOk && pkgs.length > 0) {
            root.selectedPackageId = pkgs[0].id
            root.selectedCoreId = ""
        }
        var list = root.visibleCores
        var found = false
        for (var j = 0; j < list.length; ++j) {
            if (list[j].id === root.selectedCoreId)
                found = true
        }
        if (!found)
            root.selectedCoreId = list.length > 0 ? list[0].id : ""
    }

    function selectPackage(id) {
        if (root.selectedPackageId === id)
            return
        root.selectedPackageId = id
        root.selectedCoreId = ""
        root.syncSelection()
    }

    Component.onCompleted: syncSelection()
    onActiveChanged: if (active) syncSelection()

    Connections {
        target: SystemMonitor
        function onCpuCoresChanged() { root.syncSelection() }
        function onCpuPackagesChanged() { root.syncSelection() }
    }

    // ------------------------------------------------------------ Formatting helpers
    function rgba(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a)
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

    function fmtFreqMhz(v) {
        if (v === null || v === undefined || !isFinite(Number(v)) || Number(v) <= 0)
            return "—"
        return I18n.t("monitorpage.freq_mhz_value", {
            value: Math.round(Number(v))
        })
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

    function fmtBytes(v) {
        var b = Number(v) || 0
        if (b <= 0)
            return "0 B"
        var units = ["B", "KiB", "MiB", "GiB", "TiB"]
        var i = 0
        while (b >= 1024 && i < units.length - 1) { b /= 1024; i++ }
        return (i === 0 ? Math.round(b) : b.toFixed(b >= 100 ? 0 : 1)) + " " + units[i]
    }

    function fmtMs(ms) {
        var n = Number(ms)
        if (!isFinite(n))
            return "—"
        if (n >= 1000)
            return I18n.t("system.cpumanagertab.seconds_value", {
                value: (n / 1000).toFixed(1)
            })
        return I18n.t("system.cpumanagertab.ms_value", {
            value: Math.round(n)
        })
    }

    function compressCpuList(list) {
        var arr = (list || []).slice().sort(function(a, b) { return a - b })
        if (arr.length === 0)
            return "—"
        var out = []
        var start = arr[0]
        var prev = arr[0]
        for (var i = 1; i <= arr.length; ++i) {
            var v = arr[i]
            if (i < arr.length && v === prev + 1) {
                prev = v
                continue
            }
            out.push(start === prev ? String(start) : (start + "-" + prev))
            start = v
            prev = v
        }
        return out.join(", ")
    }

    function coreTypeColor(type) {
        if (type === "p" || type === "performance")
            return Theme.accent
        if (type === "e" || type === "efficiency")
            return Theme.accentTeal
        return Theme.accentSecondary
    }

    function usageColor(usage) {
        if (usage === null || usage === undefined || usage < 0)
            return Theme.textMuted
        if (usage >= 0.85)
            return Theme.accentRed
        if (usage >= 0.6)
            return Theme.accentYellow
        return Theme.accentGreen
    }

    function typeShortLabel(type) {
        if (type === "p") return I18n.t("system.cpumanagertab.core_type_p")
        if (type === "e") return I18n.t("system.cpumanagertab.core_type_e")
        if (type === "performance") return I18n.t("system.cpumanagertab.core_type_performance")
        if (type === "efficiency") return I18n.t("system.cpumanagertab.core_type_efficiency")
        return I18n.t("system.cpumanagertab.core")
    }

    function typeBadgeText(type) {
        if (type === "p") return I18n.t("system.cpumanagertab.type_badge_p")
        if (type === "e") return I18n.t("system.cpumanagertab.type_badge_e")
        if (type === "performance") return I18n.t("system.cpumanagertab.type_badge_performance")
        if (type === "efficiency") return I18n.t("system.cpumanagertab.type_badge_efficiency")
        return I18n.t("system.cpumanagertab.type_badge_core")
    }

    function typeSummary(type) {
        return I18n.t("system.cpumanagertab.type_count", {
            label: root.typeShortLabel(type),
            count: root.typeCount(type)
        })
    }

    function coreLabelText(label) {
        return I18n.t("system.cpumanagertab.core_label", { label: label })
    }

    function raplDomainLimitsText(dom) {
        var limit = dom.powerLimitW !== null && dom.powerLimitW !== undefined
            ? I18n.t("system.cpumanagertab.power_limit_value", {
                value: root.fmtPower(dom.powerLimitW)
            })
            : I18n.t("system.cpumanagertab.limit_4")
        var max = dom.maxPowerW !== null && dom.maxPowerW !== undefined
            ? I18n.t("system.cpumanagertab.power_max_value", {
                value: root.fmtPower(dom.maxPowerW)
            })
            : ""
        var constraint = dom.constraint
            ? I18n.t("system.cpumanagertab.constraint_suffix", { value: dom.constraint })
            : ""
        return I18n.t("system.cpumanagertab.rapl_domain_limits", {
            limit: limit, max: max, constraint: constraint
        })
    }

    function typeCount(type) {
        var n = 0
        for (var i = 0; i < cores.length; ++i)
            if (cores[i].type === type) n++
        return n
    }

    function hybridSummary() {
        var parts = []
        if (typeCount("p") > 0) parts.push(root.typeSummary("p"))
        if (typeCount("e") > 0) parts.push(root.typeSummary("e"))
        if (typeCount("performance") > 0) parts.push(root.typeSummary("performance"))
        if (typeCount("efficiency") > 0) parts.push(root.typeSummary("efficiency"))
        if (parts.length === 0) return I18n.t("system.cpumanagertab.homogeneous_nuclei")
        return parts.join(" · ")
    }

    function avgFreqNow() {
        var sum = 0, cnt = 0
        for (var i = 0; i < cores.length; ++i) {
            var f = cores[i].frequencyMhz
            if (f !== null && f !== undefined && f > 0) { sum += f; cnt++ }
        }
        return cnt > 0 ? sum / cnt : null
    }

    function maxFreqNow() {
        var m = null
        for (var i = 0; i < cores.length; ++i) {
            var f = cores[i].frequencyMhz
            if (f !== null && f !== undefined && f > 0 && (m === null || f > m))
                m = f
        }
        return m
    }

    function limitsSummary() {
        var mn = null, mx = null, base = null, smin = null, smax = null
        for (var i = 0; i < policies.length; ++i) {
            var p = policies[i]
            if (p.minMhz !== null && p.minMhz !== undefined && (mn === null || p.minMhz < mn)) mn = p.minMhz
            if (p.maxMhz !== null && p.maxMhz !== undefined && (mx === null || p.maxMhz > mx)) mx = p.maxMhz
            if (p.baseMhz !== null && p.baseMhz !== undefined && (base === null || p.baseMhz > base)) base = p.baseMhz
            if (p.scalingMinMhz !== null && p.scalingMinMhz !== undefined && (smin === null || p.scalingMinMhz < smin)) smin = p.scalingMinMhz
            if (p.scalingMaxMhz !== null && p.scalingMaxMhz !== undefined && (smax === null || p.scalingMaxMhz > smax)) smax = p.scalingMaxMhz
        }
        return { min: mn, max: mx, base: base, scalingMin: smin, scalingMax: smax }
    }

    function policySummary() {
        if (policies.length === 0)
            return I18n.t("system.cpumanagertab.no_frequency_policies_detected")
        var groups = {}
        var order = []
        for (var i = 0; i < policies.length; ++i) {
            var p = policies[i]
            var key = (p.minMhz || 0) + "-" + (p.maxMhz || 0) + "-" + (p.scalingMinMhz || 0) + "-" + (p.scalingMaxMhz || 0)
            if (!groups[key]) {
                groups[key] = { min: p.minMhz, max: p.maxMhz, smin: p.scalingMinMhz, smax: p.scalingMaxMhz, cpus: [] }
                order.push(key)
            }
            for (var j = 0; j < (p.cpus || []).length; ++j)
                groups[key].cpus.push(p.cpus[j])
        }
        var out = []
        for (var k = 0; k < order.length; ++k) {
            var g = groups[order[k]]
            var limit = (g.smin !== g.min || g.smax !== g.max)
                ? I18n.t("system.cpumanagertab.policy_limit", {
                    min: fmtFreqMhz(g.smin), max: fmtFreqMhz(g.smax)
                })
                : ""
            out.push(I18n.t("system.cpumanagertab.policy_line", {
                cpus: compressCpuList(g.cpus),
                min: fmtFreqMhz(g.min),
                max: fmtFreqMhz(g.max),
                limit: limit
            }))
        }
        return out.join("\n")
    }

    function governorsText() {
        var vals = []
        for (var i = 0; i < policies.length; ++i) {
            var g = _trim(policies[i].governor)
            if (g && vals.indexOf(g) < 0) vals.push(g)
        }
        return vals.length > 0 ? vals.join(", ") : I18n.t("audiocontrolpopup.unavailable")
    }

    function firstPolicyValue(key) {
        for (var i = 0; i < policies.length; ++i) {
            var v = policies[i][key]
            if (v !== undefined && v !== null && String(v).length > 0)
                return String(v)
        }
        return ""
    }

    function _trim(v) {
        return String(v === undefined || v === null ? "" : v).trim()
    }

    function boostText() {
        var b = SystemMonitor.cpuBoostState || {}
        if (b.enabled === true)
            return b.source
                ? I18n.t("system.cpumanagertab.boost_enabled_value", { source: b.source })
                : I18n.t("palette.commandpalette.enabled")
        if (b.enabled === false)
            return b.source
                ? I18n.t("system.cpumanagertab.boost_disabled_value", { source: b.source })
                : I18n.t("palette.commandpalette.disabled")
        if (b.intelStatus)
            return I18n.t("system.cpumanagertab.state_value", {
                state: _trim(b.intelStatus)
            })
        return I18n.t("audiocontrolpopup.unavailable")
    }

    function cacheText() {
        var c = SystemMonitor.cpuCacheSummary || {}
        var parts = []
        if (c.l1dBytes > 0)
            parts.push("L1d " + fmtBytes(c.l1dBytes) + (c.l1dInstances ? " ×" + c.l1dInstances : ""))
        if (c.l1iBytes > 0)
            parts.push("L1i " + fmtBytes(c.l1iBytes) + (c.l1iInstances ? " ×" + c.l1iInstances : ""))
        if (c.l2Bytes > 0)
            parts.push("L2 " + fmtBytes(c.l2Bytes) + (c.l2Instances ? " ×" + c.l2Instances : ""))
        if (c.l3Bytes > 0)
            parts.push("L3 " + fmtBytes(c.l3Bytes) + (c.l3Instances ? " ×" + c.l3Instances : ""))
        if (c.l4Bytes > 0)
            parts.push("L4 " + fmtBytes(c.l4Bytes))
        return parts.length > 0 ? parts.join(" · ") : I18n.t("audiocontrolpopup.unavailable")
    }

    function numaText() {
        var nodes = root.info.numaNodes || []
        if (nodes.length === 0)
            return I18n.t("audiocontrolpopup.unavailable")
        var out = []
        for (var i = 0; i < nodes.length; ++i)
            out.push(I18n.t("system.cpumanagertab.numa_node_value", {
                node: nodes[i].node,
                cpus: compressCpuList(nodes[i].cpus)
            }))
        return out.join(" · ")
    }

    function coreTileWidth(type) {
        var base = cores.length <= 16 ? 132
                : cores.length <= 32 ? 116
                : cores.length <= 64 ? 98 : 82
        if (type === "p" || type === "performance") return Math.round(base * 1.1)
        if (type === "e" || type === "efficiency") return Math.round(base * 0.92)
        return base
    }

    function coreTileHeight() {
        if (cores.length <= 16) return 92
        if (cores.length <= 32) return 82
        if (cores.length <= 64) return 72
        return 62
    }

    function tempCritMax() {
        var m = null
        for (var i = 0; i < sensors.length; ++i) {
            var c = sensors[i].critC
            if (c !== null && c !== undefined && (m === null || c > m)) m = c
        }
        return m
    }

    function selectedCoreTimeline() {
        var sc = root.selectedCore
        if (!sc) return []
        return (SystemMonitor.cpuDetailHistory.perCore || {})[sc.id] || []
    }

    function selectedCoreSeries() {
        var list = []
        var sc = root.selectedCore
        var load = root.history.load || []
        list.push({ name: "CPU", color: Theme.accent, values: load })
        if (sc) {
            var coreHist = selectedCoreTimeline()
            if (coreHist && coreHist.length > 0)
                list.push({ name: root.coreLabelText(sc.coreLabel), color: root.coreTypeColor(sc.type), values: coreHist })
        }
        return list
    }

    property Timer republishTimer: Timer {
        interval: 250
        repeat: false
        running: false
        onTriggered: root.syncSelection()
    }

    // ------------------------------------------------------------ Inline components
    component KV: RowLayout {
        id: kv
        property string label: ""
        property string value: ""
        Layout.fillWidth: true
        spacing: 10
        Text {
            Layout.preferredWidth: 142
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

    component CoreTile: Rectangle {
        id: tile
        property var coreData: ({})
        property bool selected: false
        property bool compact: false
        readonly property color typeColor: root.coreTypeColor(coreData.type)
        readonly property color uColor: root.usageColor(coreData.usage)
        readonly property bool hovered: tileMa.containsMouse

        radius: Theme.radiusMd
        color: selected
               ? Qt.rgba(typeColor.r, typeColor.g, typeColor.b, 0.18)
               : (hovered ? Theme.glassCardHover : Theme.glassCard)
        border.width: selected ? 2 : 1
        border.color: selected ? typeColor
                    : (hovered ? Qt.rgba(typeColor.r, typeColor.g, typeColor.b, 0.75)
                               : Qt.rgba(typeColor.r, typeColor.g, typeColor.b, 0.32))
        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 7
            spacing: 3

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                Text {
                    text: tile.coreData.coreLabel || ("C" + (tile.coreData.index || 0))
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.bold: true
                }
                Rectangle {
                    implicitWidth: typeBadge.implicitWidth + 8
                    implicitHeight: 15
                    radius: 4
                    color: Qt.rgba(tile.typeColor.r, tile.typeColor.g, tile.typeColor.b, 0.16)
                    Text {
                        id: typeBadge
                        anchors.centerIn: parent
                        text: tile.coreData.type === "p" ? "P"
                              : tile.coreData.type === "e" ? "E"
                              : root.typeBadgeText(tile.coreData.type)
                        color: tile.typeColor
                        font.family: Theme.fontMono
                        font.pixelSize: 8
                        font.bold: true
                    }
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: tile.coreData.usage !== null && tile.coreData.usage !== undefined
                          ? root.fmtPct(tile.coreData.usage) : "—"
                    color: tile.coreData.usage !== null && tile.coreData.usage !== undefined
                           ? tile.uColor : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 4
                radius: 2
                color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                Rectangle {
                    height: parent.height
                    radius: parent.radius
                    width: parent.width * Math.max(0, Math.min(1,
                                   tile.coreData.usage || 0))
                    color: tile.uColor
                    Behavior on width { NumberAnimation { duration: Theme.animFast } }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                Text {
                    Layout.fillWidth: true
                    text: tile.coreData.frequencyMhz !== null
                          && tile.coreData.frequencyMhz !== undefined
                          ? root.fmtFreq(tile.coreData.frequencyMhz) : "—"
                    color: tile.coreData.frequencyMhz !== null && tile.coreData.frequencyMhz !== undefined
                           ? Theme.textSub : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }
                Text {
                    visible: !tile.compact
                    text: tile.coreData.temperatureC !== null
                          && tile.coreData.temperatureC !== undefined
                          ? root.fmtTemp(tile.coreData.temperatureC) : "—"
                    color: tile.coreData.temperatureC !== null && tile.coreData.temperatureC !== undefined
                           ? (tile.coreData.temperatureCritC !== null
                              && tile.coreData.temperatureC >= tile.coreData.temperatureCritC - 10
                              ? Theme.accentRed : Theme.textSub)
                           : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
            }

            Text {
                Layout.fillWidth: true
                visible: !tile.compact
                text: "CPU " + ((tile.coreData.cpus || []).join(", "))
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 8
                elide: Text.ElideRight
            }
        }

        MouseArea {
            id: tileMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.selectedCoreId = tile.coreData.id
        }
    }

    // ------------------------------------------------------------ Loading / empty
    ColumnLayout {
        anchors.centerIn: parent
        visible: !SystemMonitor.discoveryReady
        spacing: 10
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰻠"
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 42
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: I18n.t("system.cpumanagertab.detecting_processor")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 13
        }
    }

    // ------------------------------------------------------------ Main content
    Flickable {
        id: flick
        anchors.fill: parent
        visible: SystemMonitor.discoveryReady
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
                    RowLayout {
                        spacing: 8
                        Text {
                            text: root.info.model || I18n.t("settings.overviewpage.processor")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 18
                            font.weight: Font.Bold
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Rectangle {
                            visible: root.caps.hybrid === true
                            implicitWidth: hybridTag.implicitWidth + 14
                            implicitHeight: 20
                            radius: 10
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                            border.width: 1
                            border.color: Theme.glassBorderFocus
                            Text {
                                id: hybridTag
                                anchors.centerIn: parent
                                text: I18n.t("system.cpumanagertab.hybrid")
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                font.bold: true
                            }
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        text: [root.info.vendor, root.info.architecture, root.info.socketText]
                              .filter(function(x) { return x && x.length > 0 }).join(" · ")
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

            // Main KPI cards
            GridLayout {
                Layout.fillWidth: true
                columns: root.columnCount
                columnSpacing: 10
                rowSpacing: 10

                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.cpumanagertab.overall_load")
                    valueText: Math.round(SystemMonitor.cpuUsage * 100) + "%"
                    subtitle: I18n.t("system.cpumanagertab.load_values", {
                        one: SystemMonitor.load1.toFixed(2),
                        five: SystemMonitor.load5.toFixed(2),
                        fifteen: SystemMonitor.load15.toFixed(2)
                    })
                    accent: Theme.accent
                    fraction: SystemMonitor.cpuUsage
                    available: true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.cpumanagertab.current_frequency")
                    valueText: root.caps.frequency ? root.fmtFreq(root.avgFreqNow()) : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.caps.frequency
                              ? I18n.t("system.cpumanagertab.max_value", {
                                    value: root.fmtFreq(root.maxFreqNow())
                                })
                              : I18n.t("system.cpumanagertab.no_cpufreq_frequency_data")
                    accent: Theme.accentTeal
                    fraction: {
                        var lim = root.limitsSummary()
                        var avg = root.avgFreqNow()
                        if (!root.caps.frequency || avg === null || !lim.max)
                            return -1
                        return Math.max(0, Math.min(1, avg / lim.max))
                    }
                    available: root.caps.frequency === true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.cpumanagertab.cores_threads")
                    valueText: (root.info.physicalCores || root.cores.length) + " / " + (root.info.logicalThreads || 0)
                    subtitle: I18n.t("system.cpumanagertab.packages_with_hybrid", {
                        packages: I18n.plural("system.cpumanagertab.package_count",
                                              root.info.packageCount || 1),
                        hybrid: root.hybridSummary()
                    })
                    accent: Theme.accentSecondary
                    fraction: -1
                    available: true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("settings.systemmonitorpage.temperature")
                    valueText: root.caps.temperature
                               ? (SystemMonitor.cpuTempC !== null ? root.fmtTemp(SystemMonitor.cpuTempC) : I18n.t("system.cpumanagertab.waiting"))
                               : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.caps.temperature
                              ? (SystemMonitor.tempPrimaryLabel || I18n.t("system.cpumanagertab.cpu_sensor"))
                              : I18n.t("system.cpumanagertab.no_cpu_temperature_sensors_found")
                    accent: Theme.accentPeach
                    fraction: root.caps.temperature && SystemMonitor.cpuTempC !== null
                              ? Math.max(0, Math.min(1, SystemMonitor.cpuTempC / 100)) : -1
                    available: root.caps.temperature === true
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.batterytab.consumption")
                    valueText: root.caps.power ? root.fmtPower(root.powerInfo.watts) : I18n.t("audiocontrolpopup.unavailable")
                    subtitle: root.caps.power && root.powerInfo.watts === null
                              ? I18n.t("system.cpumanagertab.waiting_for_measurement")
                              : (!root.caps.power ? I18n.t("system.cpumanagertab.rapl_hwmon_not_available") : I18n.t("system.cpumanagertab.current_package_consumption"))
                    accent: Theme.accentYellow
                    fraction: -1
                    available: root.caps.power === true && root.powerInfo.watts !== null
                }
                MetricCard {
                    Layout.fillWidth: true
                    title: I18n.t("system.cpumanagertab.frequency_mode")
                    valueText: root.governorsText()
                    subtitle: I18n.t("system.cpumanagertab.driver_boost_line", {
                        driver: root.firstPolicyValue("driver") || I18n.t("audiocontrolpopup.unavailable"),
                        boost: root.boostText()
                    })
                    accent: Theme.accentGreen
                    fraction: -1
                    available: root.governorsText() !== I18n.t("audiocontrolpopup.unavailable")
                }
            }

            // CPU schematic
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: procVisCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                border.width: 1

                ColumnLayout {
                    id: procVisCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 9

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            text: I18n.t("system.cpumanagertab.processor_diagram")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: I18n.t("system.cpumanagertab.cores_threads_summary", {
                                physical: root.cores.length,
                                logical: root.info.logicalThreads
                            })
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                        }
                    }

                    Flow {
                        Layout.fillWidth: true
                        Layout.preferredHeight: childrenRect.height
                        spacing: 6
                        visible: root.packages.length > 1
                        Repeater {
                            model: root.packages.length
                            delegate: PillButton {
                                required property int index
                                readonly property var pkg: root.packages[index] || ({})
                                label: I18n.t("system.cpumanagertab.package_pill_label", {
                                    name: pkg.name || I18n.t("system.cpumanagertab.package_value", { id: index }),
                                    cores: I18n.plural("system.cpumanagertab.core_count", pkg.coreCount || 0)
                                })
                                selected: root.selectedPackageId === pkg.id
                                accent: Theme.accent
                                onClicked: root.selectPackage(pkg.id)
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        visible: root.cores.length > 0

                        Rectangle { implicitWidth: 9; implicitHeight: 9; radius: 4.5; color: root.coreTypeColor("p"); visible: root.typeCount("p") > 0 }
                        Text { text: root.typeSummary("p"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; visible: root.typeCount("p") > 0 }
                        Rectangle { implicitWidth: 9; implicitHeight: 9; radius: 4.5; color: root.coreTypeColor("e"); visible: root.typeCount("e") > 0 }
                        Text { text: root.typeSummary("e"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; visible: root.typeCount("e") > 0 }
                        Rectangle { implicitWidth: 9; implicitHeight: 9; radius: 4.5; color: root.coreTypeColor("performance"); visible: root.typeCount("performance") > 0 }
                        Text { text: root.typeSummary("performance"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; visible: root.typeCount("performance") > 0 }
                        Rectangle { implicitWidth: 9; implicitHeight: 9; radius: 4.5; color: root.coreTypeColor("efficiency"); visible: root.typeCount("efficiency") > 0 }
                        Text { text: root.typeSummary("efficiency"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; visible: root.typeCount("efficiency") > 0 }
                        Rectangle { implicitWidth: 9; implicitHeight: 9; radius: 4.5; color: root.coreTypeColor("standard"); visible: root.typeCount("standard") > 0 }
                        Text { text: root.typeSummary("standard"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; visible: root.typeCount("standard") > 0 }
                        Item { Layout.fillWidth: true }
                        Text { text: I18n.t("system.cpumanagertab.click_on_core_for_details"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 10 }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: packageCol.implicitHeight + 26
                        radius: Theme.radiusMd
                        color: Theme.glassBg
                        border.width: 1
                        border.color: Theme.glassBorder
                        clip: true

                        Canvas {
                            anchors.fill: parent
                            opacity: 0.5
                            onPaint: {
                                var ctx = getContext("2d")
                                var w = width
                                var h = height
                                ctx.clearRect(0, 0, w, h)
                                ctx.strokeStyle = root.rgba(Theme.accent, 0.10)
                                ctx.lineWidth = 1
                                for (var i = 0; i < 8; ++i) {
                                    var y = 16 + i * Math.max(14, h / 9)
                                    ctx.beginPath()
                                    ctx.moveTo(0, y)
                                    ctx.lineTo(w, y)
                                    ctx.stroke()
                                }
                                for (var j = 0; j < 12; ++j) {
                                    var x = 20 + j * Math.max(18, w / 13)
                                    ctx.beginPath()
                                    ctx.moveTo(x, 0)
                                    ctx.lineTo(x, h)
                                    ctx.stroke()
                                }
                            }
                        }

                        ColumnLayout {
                            id: packageCol
                            anchors.fill: parent
                            anchors.margins: 13
                            spacing: 9

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Text {
                                    text: root.selectedCore && root.packages.length > 1
                                          ? I18n.t("system.cpumanagertab.package_schematic_value", {
                                                package: root.selectedCore.packageId
                                            })
                                          : I18n.t("system.cpumanagertab.processor_schematic")
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                    font.letterSpacing: 0.8
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: root.info.vendor + " " + (root.info.model || "")
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }
                            }

                            Flow {
                                Layout.fillWidth: true
                                Layout.preferredHeight: childrenRect.height
                                spacing: 8

                                Repeater {
                                    model: root.visibleCores.length
                                    delegate: CoreTile {
                                        required property int index
                                        coreData: root.visibleCores[index] || ({})
                                        width: root.coreTileWidth(coreData.type)
                                        height: root.coreTileHeight()
                                        compact: root.compactCores
                                        selected: root.selectedCoreId === coreData.id
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Selected core details
            Rectangle {
                id: coreCard
                Layout.fillWidth: true
                visible: root.selectedCore !== null
                implicitHeight: coreDetailsCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: root.selectedCore
                             ? Qt.rgba(root.coreTypeColor(root.selectedCore.type).r,
                                       root.coreTypeColor(root.selectedCore.type).g,
                                       root.coreTypeColor(root.selectedCore.type).b, 0.42)
                             : Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                border.width: 1

                readonly property var core: root.selectedCore

                ColumnLayout {
                    id: coreDetailsCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Rectangle {
                            implicitWidth: 10
                            implicitHeight: 10
                            radius: 5
                            color: coreCard.core ? root.coreTypeColor(coreCard.core.type) : Theme.accent
                        }
                        Text {
                            text: I18n.t("system.cpumanagertab.core_title_value", {
                                label: (coreCard.core && coreCard.core.coreLabel) || "—"
                            })
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.bold: true
                        }
                        Text {
                            text: coreCard.core ? root.typeShortLabel(coreCard.core.type) : ""
                            color: coreCard.core ? root.coreTypeColor(coreCard.core.type) : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: coreCard.core
                                  ? I18n.t("system.cpumanagertab.core_package_details_value", {
                                        package: coreCard.core.packageId,
                                        core: coreCard.core.coreId
                                    })
                                  : ""
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: contentCol.width >= 680 ? 2 : 1
                        columnSpacing: 18
                        rowSpacing: 4

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            KV { label: I18n.t("system.cpumanagertab.download"); value: root.selectedCore ? root.fmtPct(root.selectedCore.usage) : "—" }
                            KV { label: I18n.t("system.cpumanagertab.current_frequency"); value: root.selectedCore ? root.fmtFreq(root.selectedCore.frequencyMhz) : "—" }
                            KV {
                                label: I18n.t("system.cpumanagertab.max_frequency_now")
                                value: root.selectedCore ? root.fmtFreq(root.selectedCore.frequencyMaxMhz) : "—"
                            }
                            KV {
                                label: I18n.t("settings.systemmonitorpage.temperature")
                                value: root.selectedCore && root.selectedCore.temperatureC !== null
                                       ? root.fmtTemp(root.selectedCore.temperatureC) : I18n.t("audiocontrolpopup.unavailable")
                            }
                            KV {
                                label: I18n.t("system.cpumanagertab.critical_temperature")
                                value: root.selectedCore && root.selectedCore.temperatureCritC !== null
                                       ? root.fmtTemp(root.selectedCore.temperatureCritC) : I18n.t("audiocontrolpopup.unavailable")
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            KV {
                                label: I18n.t("system.cpumanagertab.frequency_range")
                                value: root.selectedCore
                                       ? root.fmtFreq(root.selectedCore.minFreqMhz) + " – "
                                         + root.fmtFreq(root.selectedCore.maxFreqMhz)
                                       : I18n.t("audiocontrolpopup.unavailable")
                            }
                            KV {
                                label: I18n.t("system.cpumanagertab.base_frequency")
                                value: root.selectedCore ? root.fmtFreq(root.selectedCore.baseFreqMhz) : I18n.t("audiocontrolpopup.unavailable")
                            }
                            KV {
                                label: I18n.t("system.cpumanagertab.logical_threads")
                                value: root.selectedCore ? ("CPU " + root.selectedCore.cpus.join(", ")) : "—"
                            }
                            KV {
                                label: I18n.t("system.cpumanagertab.core_capacity")
                                value: root.selectedCore && root.selectedCore.capacity !== null
                                       ? String(root.selectedCore.capacity) : I18n.t("audiocontrolpopup.unavailable")
                            }
                            KV {
                                label: I18n.t("system.cpumanagertab.package_die_cluster")
                                value: root.selectedCore
                                       ? (root.selectedCore.packageId + " / " + root.selectedCore.dieId + " / " + root.selectedCore.clusterId)
                                       : "—"
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        visible: root.selectedCore !== null && (root.selectedCore.threads || []).length > 0
                        Text {
                            text: I18n.t("system.cpumanagertab.core_logical_threads")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                        }
                        Flow {
                            Layout.fillWidth: true
                            Layout.preferredHeight: childrenRect.height
                            spacing: 6
                            Repeater {
                                model: root.selectedCore ? root.selectedCore.threads.length : 0
                                delegate: Rectangle {
                                    required property int index
                                    readonly property var th: root.selectedCore
                                        ? (root.selectedCore.threads[index] || ({})) : ({})
                                    implicitWidth: thRow.implicitWidth + 16
                                    implicitHeight: 26
                                    radius: 8
                                    color: Theme.glassBg
                                    border.width: 1
                                    border.color: Theme.glassBorder
                                    RowLayout {
                                        id: thRow
                                        anchors.centerIn: parent
                                        spacing: 8
                                        Text {
                                            text: "CPU " + (th.cpu !== undefined ? th.cpu : index)
                                            color: Theme.text
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            font.bold: true
                                        }
                                        Text {
                                            text: root.fmtPct(th.usage)
                                            color: root.usageColor(th.usage)
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                        Text {
                                            text: root.fmtFreqMhz(th.frequencyMhz)
                                            color: Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                    }
                                }
                            }
                        }
                    }

                    HardwareChart {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 128
                        title: I18n.t("system.cpumanagertab.core_load_history")
                        subtitle: root.selectedCore ? root.coreLabelText(root.selectedCore.coreLabel) : ""
                        valueText: root.selectedCore ? root.fmtPct(root.selectedCore.usage) : ""
                        series: root.selectedCore
                                ? [{ name: root.coreLabelText(root.selectedCore.coreLabel),
                                     color: root.coreTypeColor(root.selectedCore.type),
                                     values: root.selectedCoreTimeline() }]
                                : []
                        period: root.period
                        maxValue: 100
                        accent: root.selectedCore ? root.coreTypeColor(root.selectedCore.type) : Theme.accent
                        formatter: function(v) { return Math.round(v) + "%" }
                        available: root.selectedCore !== null && root.selectedCoreTimeline().length > 0
                        unavailableText: I18n.t("system.cpumanagertab.core_history_unavailable")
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
                columns: root.chartColumns
                columnSpacing: 10
                rowSpacing: 10

                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    title: I18n.t("system.cpumanagertab.cpu_load")
                    subtitle: root.selectedCore
                              ? I18n.t("system.cpumanagertab.core_subtitle_value", {
                                    label: root.selectedCore.coreLabel
                                })
                              : ""
                    valueText: Math.round(SystemMonitor.cpuUsage * 100) + "%"
                    series: root.selectedCoreSeries()
                    period: root.period
                    maxValue: 100
                    accent: Theme.accent
                    formatter: function(v) { return Math.round(v) + "%" }
                    available: true
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    title: I18n.t("system.cpumanagertab.frequency")
                    subtitle: I18n.t("system.cpumanagertab.average_maximum")
                    valueText: root.fmtFreq(root.avgFreqNow())
                    series: [
                        { name: I18n.t("system.cpumanagertab.average"), color: Theme.accentTeal, values: root.history.avgFreq || [] },
                        { name: I18n.t("system.cpumanagertab.maximum"), color: Theme.accent, values: root.history.maxFreq || [] }
                    ]
                    period: root.period
                    autoScale: true
                    minMax: 1000
                    accent: Theme.accentTeal
                    formatter: function(v) { return root.fmtFreq(v) }
                    available: root.caps.frequency === true
                    unavailableText: I18n.t("system.cpumanagertab.frequency_data_unavailable")
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    title: I18n.t("settings.systemmonitorpage.temperature")
                    subtitle: root.tempCritMax() !== null
                              ? I18n.t("system.cpumanagertab.limit_temp_value", {
                                    value: root.fmtTemp(root.tempCritMax())
                                }) : ""
                    valueText: root.fmtTemp(SystemMonitor.cpuTempC)
                    series: [
                        { name: I18n.t("settings.keyboardpage.primary"), color: Theme.accentPeach, values: root.history.temp || [] },
                        { name: I18n.t("system.cpumanagertab.max_sensor"), color: Theme.accentRed, values: root.history.maxTemp || [], fill: false }
                    ]
                    period: root.period
                    autoScale: true
                    minMax: 100
                    thresholdValue: root.tempCritMax() !== null ? root.tempCritMax() : -1
                    accent: Theme.accentPeach
                    formatter: function(v) { return Math.round(v) + "°C" }
                    available: root.caps.temperature === true
                    unavailableText: I18n.t("system.cpumanagertab.temperature_sensors_unavailable")
                }
                HardwareChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 158
                    title: I18n.t("system.batterytab.consumption")
                    subtitle: root.powerInfo.voltageV !== null
                              ? I18n.t("system.cpumanagertab.high_voltage_value", {
                                    value: root.fmtVoltage(root.powerInfo.voltageV)
                                }) : "RAPL / hwmon"
                    valueText: root.fmtPower(root.powerInfo.watts)
                    series: [
                        { name: I18n.t("system.cpumanagertab.package_4"), color: Theme.accentYellow, values: root.history.power || [] }
                    ]
                    period: root.period
                    autoScale: true
                    minMax: 10
                    accent: Theme.accentYellow
                    formatter: function(v) { return root.fmtPower(v) }
                    available: root.caps.power === true && root.history.power
                               && root.history.power.some(function(v) { return v >= 0 })
                    unavailableText: I18n.t("system.cpumanagertab.power_sensor_unavailable")
                }
            }

            // Per-core history sparklines (lazy: heavy grids are opt-in for >16 cores)
            RowLayout {
                Layout.fillWidth: true
                visible: root.visibleCores.length > 16 && root.visibleCores.length <= 64
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    text: I18n.t("system.cpumanagertab.mini_charts_count", {
                        count: root.visibleCores.length
                    })
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }
                PillButton {
                    label: root.showAllCoreHistories ? I18n.t("system.cpumanagertab.hide_mini_charts") : I18n.t("system.cpumanagertab.show_mini_charts")
                    selected: root.showAllCoreHistories
                    accent: Theme.accent
                    onClicked: root.showAllCoreHistories = !root.showAllCoreHistories
                }
            }

            Loader {
                Layout.fillWidth: true
                Layout.preferredHeight: active && item ? item.implicitHeight : 0
                active: root.coreHistoryGridVisible
                visible: active
                sourceComponent: coreHistoryComp
            }

            Text {
                Layout.fillWidth: true
                visible: root.visibleCores.length > 64
                text: I18n.t("system.cpumanagertab.too_many_cores_for_the_mini_chart_grid_histo")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
            }

            // Detailed sections
            GridLayout {
                Layout.fillWidth: true
                columns: contentCol.width >= 720 ? 2 : 1
                columnSpacing: 10
                rowSpacing: 10

                // Characteristics
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: charsCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: charsCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        Text {
                            text: I18n.t("system.cpumanagertab.specifications")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        KV { label: I18n.t("system.cpumanagertab.model"); value: root.info.model || I18n.t("system.batterytab.unknown") }
                        KV { label: I18n.t("system.cpumanagertab.manufacturer"); value: root.info.vendor || I18n.t("system.batterytab.unknown") }
                        KV { label: I18n.t("system.cpumanagertab.architecture"); value: root.info.architecture || I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            label: I18n.t("system.cpumanagertab.family_model_stepping")
                            value: (root.info.family || "—") + " / " + (root.info.modelId || "—")
                                   + " / " + (root.info.stepping || "—")
                        }
                        KV {
                            visible: !!(root.info.microcode && root.info.microcode.length > 0)
                            label: I18n.t("system.cpumanagertab.microcode")
                            value: root.info.microcode || ""
                        }
                        KV { label: I18n.t("system.cpumanagertab.socket_packages"); value: root.info.socketText || I18n.t("system.cpumanagertab.packages_count_value", { count: root.info.packageCount || 0 }) }
                        KV {
                            label: I18n.t("system.cpumanagertab.cores_threads_2")
                            value: I18n.t("system.cpumanagertab.cores_threads_detail", {
                                physical: root.info.physicalCores || 0,
                                logical: root.info.logicalThreads || 0,
                                ratio: root.info.threadsPerCore
                                    ? I18n.t("system.cpumanagertab.threads_per_core_value", {
                                        value: Number(root.info.threadsPerCore).toFixed(1)
                                    })
                                    : ""
                            })
                        }
                        KV { label: I18n.t("monitorpage.cache"); value: root.cacheText() }
                        KV {
                            visible: !!(root.info.lscpuCacheText && root.info.lscpuCacheText.length > 0)
                            label: I18n.t("system.cpumanagertab.cache_lscpu")
                            value: root.info.lscpuCacheText || ""
                        }
                        KV { label: I18n.t("system.cpumanagertab.virtualization"); value: root.info.virtualization || I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: "NUMA"; value: root.numaText() }
                        KV {
                            label: I18n.t("system.cpumanagertab.generation")
                            value: root.info.generation && root.info.generation.length > 0
                                   ? root.info.generation : I18n.t("system.cpumanagertab.not_determined_from_available_sources")
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("system.cpumanagertab.supported_instructions_and_extensions")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 4
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.info.flagsText && root.info.flagsText.length > 0
                                  ? root.info.flagsText : I18n.t("audiocontrolpopup.unavailable")
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            lineHeight: 1.25
                        }
                    }
                }

                // Frequencies
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: freqCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: freqCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        Text {
                            text: I18n.t("system.cpumanagertab.frequencies")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        KV { label: I18n.t("system.cpumanagertab.current_average"); value: root.caps.frequency ? root.fmtFreq(root.avgFreqNow()) : I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.cpumanagertab.current_maximum"); value: root.caps.frequency ? root.fmtFreq(root.maxFreqNow()) : I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            label: I18n.t("system.cpumanagertab.minimum_maximum")
                            value: (function() {
                                var l = root.limitsSummary()
                                return root.caps.frequency
                                    ? (root.fmtFreqMhz(l.min) + " – " + root.fmtFreqMhz(l.max))
                                    : I18n.t("audiocontrolpopup.unavailable")
                            })()
                        }
                        KV {
                            label: I18n.t("system.cpumanagertab.scaling_limits")
                            value: (function() {
                                var l = root.limitsSummary()
                                return l.scalingMin !== null || l.scalingMax !== null
                                    ? (root.fmtFreqMhz(l.scalingMin) + " – " + root.fmtFreqMhz(l.scalingMax))
                                    : I18n.t("audiocontrolpopup.unavailable")
                            })()
                        }
                        KV { label: I18n.t("system.cpumanagertab.base_frequency"); value: root.fmtFreqMhz(root.limitsSummary().base) }
                        KV { label: I18n.t("system.cpumanagertab.governor"); value: root.governorsText() }
                        KV { label: I18n.t("system.cpumanagertab.available_governors"); value: root.firstPolicyValue("governors") || I18n.t("audiocontrolpopup.unavailable") }
                        KV { label: I18n.t("system.cpumanagertab.driver_2"); value: root.firstPolicyValue("driver") || I18n.t("audiocontrolpopup.unavailable") }
                        KV {
                            visible: root.firstPolicyValue("epp").length > 0
                            label: "EPP"
                            value: root.firstPolicyValue("epp")
                        }
                        KV {
                            visible: root.firstPolicyValue("eppAvailable").length > 0
                            label: I18n.t("system.cpumanagertab.available_epps")
                            value: root.firstPolicyValue("eppAvailable")
                        }
                        KV { label: I18n.t("system.cpumanagertab.boost_turbo"); value: root.boostText() }
                        KV {
                            visible: (SystemMonitor.cpuBoostState || {}).intelStatus
                                     && String(SystemMonitor.cpuBoostState.intelStatus).length > 0
                            label: "intel_pstate"
                            value: SystemMonitor.cpuBoostState ? String(SystemMonitor.cpuBoostState.intelStatus) : ""
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: root.policySummary().length > 0
                            text: root.policySummary()
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("system.cpumanagertab.core_frequencies")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 4
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !root.caps.frequency
                            text: I18n.t("system.cpumanagertab.frequency_interface_cpufreq_unavailable")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                        Flow {
                            Layout.fillWidth: true
                            Layout.preferredHeight: childrenRect.height
                            spacing: 5
                            visible: root.caps.frequency === true
                            Repeater {
                                model: root.cores.length
                                delegate: Rectangle {
                                    required property int index
                                    readonly property var coreData: root.cores[index] || ({})
                                    implicitWidth: chipRow.implicitWidth + 12
                                    implicitHeight: 22
                                    radius: 7
                                    color: Theme.glassBg
                                    border.width: 1
                                    border.color: Theme.glassBorder
                                    RowLayout {
                                        id: chipRow
                                        anchors.centerIn: parent
                                        spacing: 5
                                        Rectangle {
                                            implicitWidth: 6
                                            implicitHeight: 6
                                            radius: 3
                                            color: root.coreTypeColor(coreData.type)
                                        }
                                        Text {
                                            text: (coreData.coreLabel || "C") + ": " + root.fmtFreqMhz(coreData.frequencyMhz)
                                            color: Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 8
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Temperatures
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: tempCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: tempCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: I18n.t("system.cpumanagertab.temperatures")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                                font.letterSpacing: 1.0
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                visible: root.sensors.length > 0
                                text: I18n.t("system.cpumanagertab.sensors_count", {
                                    count: root.sensors.length
                                })
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: root.sensors.length === 0
                            text: I18n.t("system.cpumanagertab.no_cpu_temperature_sensors_found_no_coretemp")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            wrapMode: Text.WordWrap
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            visible: root.sensors.length > 0
                            Repeater {
                                model: root.sensors.length
                                delegate: Rectangle {
                                    required property int index
                                    readonly property var sensor: root.sensors[index] || ({})
                                    Layout.fillWidth: true
                                    implicitHeight: 30
                                    radius: Theme.radiusSm
                                    color: Theme.glassBg
                                    border.width: 1
                                    border.color: Theme.glassBorder

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 9
                                        anchors.rightMargin: 9
                                        spacing: 8
                                        Rectangle {
                                            implicitWidth: 7
                                            implicitHeight: 7
                                            radius: 3.5
                                            color: sensor.kind === "package" ? Theme.accent
                                                   : sensor.kind === "ccd" ? Theme.accentSecondary
                                                   : sensor.kind === "core" ? Theme.accentTeal
                                                   : Theme.textMuted
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: I18n.t("system.cpumanagertab.sensor_line", {
                                                label: sensor.label || I18n.t("system.cpumanagertab.sensor"),
                                                kind: sensor.kind === "package" ? "Package"
                                                    : sensor.kind === "ccd" ? "CCD"
                                                    : sensor.kind === "core" ? "Core"
                                                    : sensor.kind === "soc" ? "SoC" : I18n.t("settings.systemmonitorpage.other")
                                            })
                                            color: Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            visible: sensor.critC !== null && sensor.critC !== undefined
                                            text: I18n.t("system.cpumanagertab.crit_value", {
                                                value: root.fmtTemp(sensor.critC)
                                            })
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                        Text {
                                            text: sensor.value !== null && sensor.value !== undefined
                                                  ? root.fmtTemp(sensor.value) : I18n.t("system.cpumanagertab.waiting")
                                            color: sensor.critC !== null && sensor.value >= sensor.critC - 10
                                                   ? Theme.accentRed : Theme.text
                                            font.family: Theme.fontMono
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Power / voltage / limits / throttling
                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: powerCol.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                    border.width: 1

                    ColumnLayout {
                        id: powerCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 5

                        Text {
                            text: I18n.t("system.cpumanagertab.power_consumption")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.0
                        }
                        KV {
                            label: I18n.t("system.cpumanagertab.power")
                            value: root.caps.power
                                   ? (root.powerInfo.watts !== null ? root.fmtPower(root.powerInfo.watts) : I18n.t("system.cpumanagertab.waiting_for_measurement"))
                                   : I18n.t("audiocontrolpopup.unavailable")
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !root.caps.power
                            text: root.powerInfo.domains && root.powerInfo.domains.length > 0
                                  ? I18n.t("system.cpumanagertab.rapl_domains_are_found_but_energy_saving_ene")
                                  : I18n.t("system.cpumanagertab.cpu_power_sensors_unavailable_no_rapl_hwmon")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                        KV {
                            label: I18n.t("system.cpumanagertab.voltage")
                            value: root.fmtVoltage(root.powerInfo.voltageV)
                        }
                        KV {
                            visible: root.powerInfo.hwmonWatts !== null && root.powerInfo.hwmonWatts !== undefined
                            label: I18n.t("system.cpumanagertab.hwmon_power")
                            value: root.fmtPower(root.powerInfo.hwmonWatts)
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: root.powerInfo.domains && root.powerInfo.domains.length > 0
                            text: I18n.t("system.cpumanagertab.rapl_domains")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 4
                        }
                        Repeater {
                            model: (root.powerInfo.domains || []).length
                            delegate: Rectangle {
                                required property int index
                                readonly property var dom: (root.powerInfo.domains || [])[index] || ({})
                                Layout.fillWidth: true
                                implicitHeight: domCol.implicitHeight + 12
                                radius: Theme.radiusSm
                                color: Theme.glassBg
                                border.width: 1
                                border.color: Theme.glassBorder

                                ColumnLayout {
                                    id: domCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 8
                                    spacing: 2
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        Text {
                                            text: dom.name || dom.id || "domain"
                                            color: Theme.text
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            font.bold: true
                                        }
                                        Text {
                                            text: dom.id || ""
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 8
                                        }
                                        Item { Layout.fillWidth: true }
                                        Text {
                                            text: dom.watts !== null && dom.watts !== undefined
                                                  ? root.fmtPower(dom.watts)
                                                  : (dom.readable ? I18n.t("system.cpumanagertab.waiting") : I18n.t("audiocontrolpopup.unavailable"))
                                            color: dom.watts !== null && dom.watts !== undefined
                                                   ? Theme.text : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.raplDomainLimitsText(dom)
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 8
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                }
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("system.cpumanagertab.thermal_throttling")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.8
                            Layout.topMargin: 4
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !(SystemMonitor.cpuThrottle && SystemMonitor.cpuThrottle.available)
                            text: I18n.t("system.cpumanagertab.thermal_throttle_counters_unavailable")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3
                            visible: SystemMonitor.cpuThrottle && SystemMonitor.cpuThrottle.available
                            Repeater {
                                model: (SystemMonitor.cpuThrottle && SystemMonitor.cpuThrottle.packages)
                                       ? SystemMonitor.cpuThrottle.packages.length : 0
                                delegate: Text {
                                    required property int index
                                    readonly property var pkg: SystemMonitor.cpuThrottle.packages[index] || ({})
                                    Layout.fillWidth: true
                                    text: I18n.t("system.cpumanagertab.throttle_package_value", {
                                        package: pkg.packageId,
                                        count: pkg.count,
                                        time: root.fmtMs(pkg.totalTimeMs)
                                    })
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("system.cpumanagertab.throttle_total_value", {
                                    max: SystemMonitor.cpuThrottle ? SystemMonitor.cpuThrottle.maxCoreCount : 0,
                                    time: root.fmtMs(SystemMonitor.cpuThrottle ? SystemMonitor.cpuThrottle.totalCoreTimeMs : 0)
                                })
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("system.cpumanagertab.counters_accumulate_since_boot_and_show_actu")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 9
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                        }
                    }
                }
            }

            // Performance summary card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: perfCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                border.width: 1

                ColumnLayout {
                    id: perfCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 5

                    Text {
                        text: I18n.t("system.cpumanagertab.performance")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                        font.letterSpacing: 1.0
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: contentCol.width >= 680 ? 3 : 1
                        columnSpacing: 18
                        rowSpacing: 4
                        KV { label: I18n.t("system.cpumanagertab.current_load"); value: Math.round(SystemMonitor.cpuUsage * 100) + "%" }
                        KV { label: I18n.t("system.cpumanagertab.load_average"); value: SystemMonitor.load1.toFixed(2) + " / " + SystemMonitor.load5.toFixed(2) + " / " + SystemMonitor.load15.toFixed(2) }
                        KV { label: I18n.t("system.cpumanagertab.uptime"); value: { var _lang = I18n.language; return P.formatUptime(SystemMonitor.uptimeSeconds) } }
                        KV { label: I18n.t("system.cpumanagertab.active_threads"); value: I18n.t("system.cpumanagertab.active_threads_value", {
                               active: root.cores.reduce(function(a, c) { return a + ((c.usage || 0) > 0.05 ? 1 : 0) }, 0),
                               total: root.cores.length
                           }) }
                        KV { label: I18n.t("system.cpumanagertab.history"); value: I18n.t("system.cpumanagertab.history_summary_value", {
                               period: root.period
                           }) }
                        KV { label: I18n.t("system.cpumanagertab.sources"); value: "/proc/stat · /proc/cpuinfo · sysfs cpufreq/topology/hwmon/thermal · powercap (RAPL)" }
                    }
                }
            }

            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: coreHistoryComp
        Rectangle {
            implicitHeight: coreHistCol.implicitHeight + 28
            radius: Theme.radiusLg
            color: Theme.glassCard
            border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
            border.width: 1

            ColumnLayout {
                id: coreHistCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: I18n.t("system.cpumanagertab.core_load")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                        font.letterSpacing: 1.0
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: I18n.t("system.cpumanagertab.history_period_value", {
                            period: root.period
                        })
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: root.coreGridColumns
                    columnSpacing: 7
                    rowSpacing: 7

                    Repeater {
                        model: root.visibleCores.length
                        delegate: Rectangle {
                            required property int index
                            readonly property var coreData: root.visibleCores[index] || ({})
                            readonly property var coreHistory:
                                (SystemMonitor.cpuDetailHistory.perCore || {})[coreData.id] || []
                            readonly property color typeColor: root.coreTypeColor(coreData.type)
                            Layout.fillWidth: true
                            implicitHeight: 62
                            radius: Theme.radiusSm
                            color: Theme.glassBg
                            border.width: 1
                            border.color: root.selectedCoreId === coreData.id
                                          ? typeColor : Theme.glassBorder

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 7
                                spacing: 2
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 5
                                    Rectangle {
                                        implicitWidth: 6
                                        implicitHeight: 6
                                        radius: 3
                                        color: typeColor
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: (coreData.coreLabel || "C") + " · CPU " + ((coreData.cpus || []).join(","))
                                        color: Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: root.fmtPct(coreData.usage)
                                        color: root.usageColor(coreData.usage)
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        font.bold: true
                                    }
                                }
                                Sparkline {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    values: coreHistory
                                    maxValue: 100
                                    lineColor: typeColor
                                    fillColor: Qt.rgba(typeColor.r, typeColor.g, typeColor.b, 0.13)
                                    available: coreHistory.length > 0
                                    emptyText: ""
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectedCoreId = coreData.id
                            }
                        }
                    }
                }
            }
        }
    }
}
