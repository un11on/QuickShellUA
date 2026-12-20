pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "."
import "system"
import "system/MonitorParsers.js" as P

// Компактна btop-подібна сторінка моніторингу Dashboard.
// Усі дані беруться з єдиного SystemMonitor; власних Process/FileView/Timer
// тут немає. Сторінка лише візуалізує вже зібрані метрики та історії.
Item {
    id: root

    // Активність сторінки керує життєвим циклом SystemMonitor.
    property bool active: false

    // ---------- Compatibility API (Dashboard / старі прив'язки) ----------
    readonly property real cpuUsage: SystemMonitor.cpuUsage
    readonly property real ramUsage: SystemMonitor.ramUsage
    readonly property real ramUsedGb: SystemMonitor.ramUsedGiB
    readonly property real ramTotalGb: SystemMonitor.ramTotalGiB
    readonly property real prevIdle: 0
    readonly property real prevTotal: 0

    // 0 = ще не перевірено, 1 = доступно, 2 = недоступно
    readonly property int gpuState: !SystemMonitor.discoveryReady ? 0
                                    : (SystemMonitor.gpuAvailable ? 1 : 2)
    readonly property bool gpuProbed: SystemMonitor.discoveryReady
    readonly property real gpuUtil: SystemMonitor.gpuAvailable ? SystemMonitor.gpuUsage * 100 : 0
    readonly property real gpuVramUsedMb: SystemMonitor.gpuVramUsedMiB
    readonly property real gpuVramTotalMb: SystemMonitor.gpuVramTotalMiB
    readonly property real gpuVramFrac: SystemMonitor.gpuVramUsage
    readonly property string gpuVramText: {
        if (SystemMonitor.gpuHasVram) {
            let used = SystemMonitor.gpuVramUsedMiB
            let total = SystemMonitor.gpuVramTotalMiB
            return (used >= 1024 ? (used / 1024).toFixed(1) + " GB" : Math.round(used) + " MB")
                + " / " + (total / 1024).toFixed(1) + " GB"
        }
        return SystemMonitor.gpuVramShared ? I18n.t("monitorpage.shared_with_ram") : "—"
    }

    // Compatibility helpers (pure parsers).
    function parseStats(text) {
        return { cpu: P.parseCpuStat(text), memory: P.parseMeminfo(text) }
    }

    function parseGpu(text) {
        let list = P.parseNvidiaSmi(text)
        return list.length > 0 ? list[0] : null
    }

    function syncConsumer() {
        SystemMonitor.setConsumer("dashboard-monitor", root.active)
    }

    onActiveChanged: syncConsumer()
    Component.onCompleted: syncConsumer()
    Component.onDestruction: SystemMonitor.release("dashboard-monitor")

    // ------------------------------------------------------------------ View model
    readonly property bool monReady: SystemMonitor.discoveryReady
    readonly property bool ramReady: root.monReady && SystemMonitor.ramTotalGiB > 0

    function clamp01(v) {
        let n = Number(v)
        if (!isFinite(n))
            return 0
        return Math.max(0, Math.min(1, n))
    }

    function pctText(frac) {
        return Math.round(root.clamp01(frac) * 100) + "%"
    }

    function formatTempShort(c) {
        if (c === null || c === undefined || !isFinite(c))
            return ""
        return Math.round(c) + "°C"
    }

    function formatFreqMhz(mhz, digits) {
        if (mhz === null || mhz === undefined || !isFinite(mhz) || mhz <= 0)
            return ""
        if (mhz >= 1000)
            return I18n.t("monitorpage.freq_ghz_value", {
                value: (mhz / 1000).toFixed(digits === undefined ? 1 : digits)
            })
        return I18n.t("monitorpage.freq_mhz_value", { value: Math.round(mhz) })
    }

    function formatPower(w) {
        if (w === null || w === undefined || !isFinite(w) || w < 0)
            return ""
        return I18n.t("monitorpage.power_w_value", { value: Math.round(w * 10) / 10 })
    }

    function formatLoad(v) {
        let n = Number(v) || 0
        return n >= 100 ? String(Math.round(n)) : n.toFixed(2)
    }

    function compactGpuName(name) {
        let s = String(name || "").trim()
        if (!s)
            return ""
        let lower = s.toLowerCase()
        let prefixes = ["nvidia geforce ", "nvidia ", "amd radeon ", "amd ", "intel(r) ", "intel "]
        for (let i = 0; i < prefixes.length; ++i) {
            let p = prefixes[i]
            if (lower.indexOf(p) === 0 && s.length > p.length) {
                s = s.substring(p.length).trim()
                break
            }
        }
        return s
    }

    function tempColor(c) {
        if (c === null || c === undefined || !isFinite(c))
            return Theme.textMuted
        if (c >= 85)
            return Theme.accentRed
        if (c >= 70)
            return Theme.accentYellow
        return Theme.accentGreen
    }

    function compactUptime(seconds) {
        let s = Math.floor(Number(seconds) || 0)
        if (s <= 0)
            return ""
        let d = Math.floor(s / 86400)
        s -= d * 86400
        let h = Math.floor(s / 3600)
        s -= h * 3600
        let m = Math.floor(s / 60)
        if (d > 0)
            return I18n.t("monitorpage.uptime_dhm", { days: d, hours: h, minutes: m })
        if (h > 0)
            return I18n.t("monitorpage.uptime_hm", { hours: h, minutes: m })
        return I18n.t("monitorpage.uptime_m", { minutes: m })
    }

    function diskRate(field) {
        let sum = 0
        let list = SystemMonitor.disks || []
        for (let i = 0; i < list.length; ++i)
            sum += Number(list[i][field]) || 0
        return sum
    }

    // CPU tile
    readonly property string cpuValueText: root.monReady ? root.pctText(root.cpuUsage) : "…"
    readonly property string cpuSubText: {
        if (!root.monReady)
            return "…"
        let parts = []
        let t = SystemMonitor.cpuTempC
        if (t !== null && t !== undefined && isFinite(t))
            parts.push(root.formatTempShort(t))
        let f = root.formatFreqMhz(SystemMonitor.cpuFrequencyMhz, 1)
        if (f)
            parts.push(f)
        return parts.length > 0 ? parts.join(" · ") : "N/A"
    }
    readonly property color cpuSubColor: {
        let t = SystemMonitor.cpuTempC
        if (t !== null && t !== undefined && isFinite(t))
            return root.tempColor(t)
        if (root.monReady && root.cpuSubText === "N/A")
            return Theme.textMuted
        return Theme.textSub
    }
    readonly property string cpuTempText: {
        if (!root.monReady)
            return "…"
        let t = SystemMonitor.cpuTempC
        if (t === null || t === undefined || !isFinite(t))
            return "N/A"
        return root.formatTempShort(t)
    }
    readonly property color cpuTempColor: {
        let t = SystemMonitor.cpuTempC
        if (t !== null && t !== undefined && isFinite(t))
            return root.tempColor(t)
        return Theme.textMuted
    }
    readonly property string cpuFreqText: {
        if (!root.monReady)
            return "…"
        let f = root.formatFreqMhz(SystemMonitor.cpuFrequencyMhz, 1)
        return f.length > 0 ? f : "N/A"
    }
    readonly property string loadCompactText: !root.monReady ? "…"
        : (root.formatLoad(SystemMonitor.load1) + " "
            + root.formatLoad(SystemMonitor.load5) + " "
            + root.formatLoad(SystemMonitor.load15))

    // RAM tile + memory details
    readonly property string ramValueText: root.ramReady ? root.pctText(root.ramUsage) : "…"
    readonly property string ramSubText: root.ramReady
        ? (SystemMonitor.ramUsedGiB.toFixed(1) + " / " + SystemMonitor.ramTotalGiB.toFixed(1) + " GB")
        : "…"
    readonly property string swapText: !root.ramReady ? "…"
        : (SystemMonitor.swapTotalGiB > 0
            ? (SystemMonitor.swapUsedGiB.toFixed(1) + " / " + SystemMonitor.swapTotalGiB.toFixed(1) + " GiB")
            : I18n.t("audiocontrolpopup.none"))
    readonly property string cacheText: root.ramReady
        ? (SystemMonitor.memory.cacheGiB.toFixed(1) + " GiB") : "…"
    readonly property string freeText: root.ramReady
        ? (SystemMonitor.ramAvailableGiB.toFixed(1) + " GiB") : "…"

    // GPU tile + GPU details
    readonly property string gpuValueText: !root.monReady ? "…"
        : (SystemMonitor.gpuAvailable ? root.pctText(SystemMonitor.gpuUsage) : "N/A")
    readonly property string gpuSubText: {
        if (!root.monReady)
            return "…"
        let parts = []
        let t = SystemMonitor.gpuTemperatureC
        if (t !== null && t !== undefined && isFinite(t))
            parts.push(root.formatTempShort(t))
        let p = root.formatPower(SystemMonitor.gpuPowerWatts)
        if (p)
            parts.push(p)
        if (parts.length > 0)
            return parts.join(" · ")
        return SystemMonitor.gpuName ? "N/A" : "N/A"
    }
    readonly property color gpuSubColor: {
        let t = SystemMonitor.gpuTemperatureC
        if (t !== null && t !== undefined && isFinite(t))
            return root.tempColor(t)
        return SystemMonitor.gpuName ? Theme.textSub : Theme.textMuted
    }
    readonly property string gpuCardName: !root.monReady ? I18n.t("monitorpage.detecting")
        : (root.compactGpuName(SystemMonitor.gpuName) || "N/A")
    readonly property string gpuVendorTag: root.monReady && SystemMonitor.gpuVendor
        ? String(SystemMonitor.gpuVendor).toUpperCase() : ""
    readonly property string gpuCardMeta: {
        if (!root.monReady)
            return "…"
        if (!SystemMonitor.gpuName && !SystemMonitor.gpuAvailable)
            return "N/A"
        let parts = []
        let f = root.formatFreqMhz(SystemMonitor.gpuFrequencyMhz, 2)
        if (f)
            parts.push(f)
        let drv = String(SystemMonitor.gpuDriver || "")
        if (drv && drv !== "unknown"
                && drv.toLowerCase() !== String(SystemMonitor.gpuVendor || "").toLowerCase())
            parts.push(drv)
        return parts.length > 0 ? parts.join(" · ") : "N/A"
    }

    // VRAM tile
    readonly property string vramValueText: {
        if (!root.monReady)
            return "…"
        if (!SystemMonitor.gpuHasVram)
            return "N/A"
        let p = SystemMonitor.gpuVramUsage * 100
        return (p > 0 && p < 10) ? (p.toFixed(1) + "%") : (Math.round(p) + "%")
    }
    readonly property string vramSubText: {
        if (!root.monReady)
            return "…"
        if (SystemMonitor.gpuHasVram)
            return Math.round(SystemMonitor.gpuVramUsedMiB) + " / "
                + Math.round(SystemMonitor.gpuVramTotalMiB) + " MB"
        if (SystemMonitor.gpuVramShared)
            return I18n.t("monitorpage.shared_ram")
        return SystemMonitor.gpuName ? "N/A" : I18n.t("monitorpage.no_gpu")
    }
    readonly property bool vramSparkVisible: root.monReady && SystemMonitor.gpuHasVram

    // CPU load average (без відображення окремих ядер)
    readonly property string loadText: !root.monReady ? "L …"
        : ("L " + root.formatLoad(SystemMonitor.load1)
            + " " + root.formatLoad(SystemMonitor.load5)
            + " " + root.formatLoad(SystemMonitor.load15))

    // Disks
    readonly property bool diskReady: root.monReady
        && SystemMonitor.disks && SystemMonitor.disks.length > 0
    readonly property string diskReadText: !root.monReady ? "…"
        : (root.diskReady ? P.formatSpeed(root.diskRate("readBps")) : "N/A")
    readonly property string diskWriteText: !root.monReady ? "…"
        : (root.diskReady ? P.formatSpeed(root.diskRate("writeBps")) : "N/A")

    // Network
    readonly property bool netReady: root.monReady && SystemMonitor.activeInterface !== ""
    readonly property string netIfaceText: !root.monReady ? "…"
        : (SystemMonitor.activeInterface || "—")
    readonly property string netDownText: !root.monReady ? "…"
        : (root.netReady ? P.formatSpeed(SystemMonitor.downloadSpeed) : "N/A")
    readonly property string netUpText: !root.monReady ? "…"
        : (root.netReady ? P.formatSpeed(SystemMonitor.uploadSpeed) : "N/A")

    // Uptime
    readonly property string uptimeText: {
        if (!root.monReady)
            return "…"
        if (!(SystemMonitor.uptimeSeconds > 0))
            return "N/A"
        return root.compactUptime(SystemMonitor.uptimeSeconds)
    }

    // ------------------------------------------------------------------ Layout
    ColumnLayout {
        anchors.fill: parent
        spacing: 4

        // Верхня строка: короткі KPI з міні-історією 60 точок.
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 48
            Layout.fillHeight: false
            spacing: 4

            // Єдиний Repeater замість inline-компонента: qmlscanner Quickshell
            // не розпізнає inline component як тип під час reload.
            Repeater {
                model: ["CPU", "RAM", "GPU", "VRAM"]
                delegate: Rectangle {
                    id: kpiTile

                    required property string modelData
                    readonly property bool isCpu: modelData === "CPU"
                    readonly property bool isRam: modelData === "RAM"
                    readonly property bool isGpu: modelData === "GPU"
                    readonly property string label: modelData
                    readonly property color accent: isCpu ? Theme.accent
                        : isRam ? Theme.accentSapphire
                        : isGpu ? Theme.accentTeal
                        : Theme.accentSecondary
                    readonly property color sparkColor: accent
                    readonly property var history: isCpu ? SystemMonitor.cpuHistory
                        : isRam ? SystemMonitor.ramHistory
                        : isGpu ? SystemMonitor.gpuHistory
                        : SystemMonitor.vramHistory
                    readonly property bool sparkVisible: isCpu || isRam ? true
                        : isGpu ? (root.monReady && SystemMonitor.gpuAvailable)
                        : root.vramSparkVisible
                    readonly property string valueText: isCpu ? root.cpuValueText
                        : isRam ? root.ramValueText
                        : isGpu ? root.gpuValueText
                        : root.vramValueText
                    readonly property string subText: isCpu ? root.cpuSubText
                        : isRam ? root.ramSubText
                        : isGpu ? root.gpuSubText
                        : root.vramSubText
                    readonly property color subColor: isCpu ? root.cpuSubColor
                        : isGpu ? root.gpuSubColor
                        : Theme.textSub

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 9
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1
                    clip: true

                    Rectangle {
                        x: 6
                        y: 6
                        width: 4
                        height: 4
                        radius: 2
                        color: kpiTile.accent
                    }
                    Text {
                        x: 13
                        y: 4
                        text: kpiTile.label
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 8
                        font.bold: true
                        font.letterSpacing: 0.5
                    }
                    Text {
                        x: 6
                        y: 13
                        width: kpiTile.sparkVisible ? Math.max(20, spark.x - x - 4) : (kpiTile.width - 12)
                        text: kpiTile.valueText
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 16
                        font.bold: true
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                    Sparkline {
                        id: spark
                        visible: kpiTile.sparkVisible
                        anchors.right: kpiTile.right
                        anchors.rightMargin: 6
                        anchors.top: kpiTile.top
                        anchors.topMargin: 14
                        width: 34
                        height: 18
                        values: kpiTile.history
                        maxValue: 1.0
                        lineColor: kpiTile.sparkColor
                        fillColor: Qt.rgba(kpiTile.sparkColor.r, kpiTile.sparkColor.g, kpiTile.sparkColor.b, 0.16)
                        available: true
                    }
                    Text {
                        anchors.left: kpiTile.left
                        anchors.leftMargin: 6
                        anchors.right: kpiTile.right
                        anchors.rightMargin: 6
                        anchors.bottom: kpiTile.bottom
                        anchors.bottomMargin: 3
                        text: kpiTile.subText
                        color: kpiTile.subColor
                        font.family: Theme.fontMono
                        font.pixelSize: 8
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                }
            }
        }

        // Середня частина: деталі CPU ліворуч, пам'ять і GPU праворуч.
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 4

            // CPU: загальна загрузка, температура, частота, load average та історія.
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                radius: 9
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Rectangle {
                            implicitWidth: 4
                            implicitHeight: 4
                            radius: 2
                            color: Theme.accent
                        }
                        Text {
                            text: "CPU"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            font.bold: true
                            font.letterSpacing: 0.5
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: root.cpuValueText
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 4

                                Text {
                                    text: I18n.t("monitorpage.temp")
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 7
                                    Layout.preferredWidth: 30
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignRight
                                    text: root.cpuTempText
                                    color: root.cpuTempColor
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                    elide: Text.ElideRight
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 4

                                Text {
                                    text: I18n.t("monitorpage.freq")
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 7
                                    Layout.preferredWidth: 30
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignRight
                                    text: root.cpuFreqText
                                    color: root.cpuFreqText === "N/A" || root.cpuFreqText === "…"
                                        ? Theme.textMuted : Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                    elide: Text.ElideRight
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 4

                                Text {
                                    text: I18n.t("monitorpage.load_label")
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 7
                                    Layout.preferredWidth: 30
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignRight
                                    text: root.loadCompactText
                                    color: root.monReady ? Theme.textSub : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 8
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        Sparkline {
                            Layout.preferredWidth: 108
                            Layout.minimumWidth: 72
                            Layout.maximumWidth: 108
                            Layout.fillHeight: true
                            values: SystemMonitor.cpuHistory
                            maxValue: 1.0
                            lineColor: Theme.accent
                            fillColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                            available: root.monReady
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillHeight: true
                Layout.preferredWidth: 154
                Layout.minimumWidth: 154
                Layout.maximumWidth: 154
                spacing: 4

                // Пам'ять: swap / cache / available.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 9
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        anchors.topMargin: 4
                        anchors.bottomMargin: 4
                        spacing: 2

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Rectangle {
                                implicitWidth: 4
                                implicitHeight: 4
                                radius: 2
                                color: Theme.accentSapphire
                            }
                            Text {
                                text: I18n.t("monitorpage.memory")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                font.bold: true
                                font.letterSpacing: 0.5
                            }
                            Item { Layout.fillWidth: true }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Text {
                                text: I18n.t("monitorpage.swap_label")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                Layout.preferredWidth: 38
                            }
                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignRight
                                text: root.swapText
                                color: root.ramReady ? Theme.textSub : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Text {
                                text: I18n.t("monitorpage.cache")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                Layout.preferredWidth: 38
                            }
                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignRight
                                text: root.cacheText
                                color: root.ramReady ? Theme.textSub : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Text {
                                text: I18n.t("monitorpage.free")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                Layout.preferredWidth: 38
                            }
                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignRight
                                text: root.freeText
                                color: root.ramReady ? Theme.textSub : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                elide: Text.ElideRight
                            }
                        }
                    }
                }

                // GPU: назва, вендор, частота/драйвер; температура й потужність — у KPI.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 9
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        anchors.topMargin: 4
                        anchors.bottomMargin: 4
                        spacing: 3

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Rectangle {
                                implicitWidth: 4
                                implicitHeight: 4
                                radius: 2
                                color: Theme.accentTeal
                            }
                            Text {
                                text: "GPU"
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                font.bold: true
                                font.letterSpacing: 0.5
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                visible: text.length > 0
                                text: root.gpuVendorTag
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 7
                                font.bold: true
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.gpuCardName
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.gpuCardMeta
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                    }
                }
            }
        }

        // Нижня строка: диск, мережа та uptime.
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 90
            Layout.fillHeight: false
            spacing: 4

            // Диск: сумарні R/W по фізичних дисках (без virtual/zram).
            Rectangle {
                Layout.preferredWidth: 130
                Layout.minimumWidth: 130
                Layout.maximumWidth: 130
                Layout.fillHeight: true
                radius: 9
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 5
                    anchors.rightMargin: 5
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        Rectangle {
                            implicitWidth: 4
                            implicitHeight: 4
                            radius: 2
                            color: Theme.accentGreen
                        }
                        Text {
                            text: I18n.t("monitorpage.disk")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            font.bold: true
                            font.letterSpacing: 0.4
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 3

                        Text {
                            text: "R"
                            color: Theme.accentGreen
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            font.bold: true
                            Layout.preferredWidth: 9
                        }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            text: root.diskReadText
                            color: root.diskReady ? Theme.text : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            elide: Text.ElideRight
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 3

                        Text {
                            text: "W"
                            color: Theme.accentPeach
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            font.bold: true
                            Layout.preferredWidth: 9
                        }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            text: root.diskWriteText
                            color: root.diskReady ? Theme.text : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Мережа: активний інтерфейс + швидкості Down/Upload.
            Rectangle {
                Layout.preferredWidth: 130
                Layout.minimumWidth: 130
                Layout.maximumWidth: 130
                Layout.fillHeight: true
                radius: 9
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 5
                    anchors.rightMargin: 5
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        Rectangle {
                            implicitWidth: 4
                            implicitHeight: 4
                            radius: 2
                            color: Theme.accentSapphire
                        }
                        Text {
                            text: I18n.t("monitorpage.network")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 7
                            font.bold: true
                            font.letterSpacing: 0.3
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            Layout.maximumWidth: 28
                            text: root.netIfaceText
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 7
                            elide: Text.ElideRight
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 3

                        Text {
                            text: "↓"
                            color: Theme.accentGreen
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            font.bold: true
                            Layout.preferredWidth: 9
                        }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            text: root.netDownText
                            color: root.netReady ? Theme.text : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            elide: Text.ElideRight
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 3

                        Text {
                            text: "↑"
                            color: Theme.accentPeach
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            font.bold: true
                            Layout.preferredWidth: 9
                        }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            text: root.netUpText
                            color: root.netReady ? Theme.text : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Uptime
            Rectangle {
                Layout.preferredWidth: 128
                Layout.minimumWidth: 128
                Layout.maximumWidth: 128
                Layout.fillHeight: true
                radius: 9
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        Rectangle {
                            implicitWidth: 4
                            implicitHeight: 4
                            radius: 2
                            color: Theme.accentYellow
                        }
                        Text {
                            text: I18n.t("monitorpage.uptime_label")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 7
                            font.bold: true
                            font.letterSpacing: 0.3
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Item { Layout.fillHeight: true }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: root.uptimeText
                        color: root.uptimeText === "N/A" || root.uptimeText === "…"
                            ? Theme.textMuted : Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.bold: true
                        elide: Text.ElideRight
                    }

                    Item { Layout.fillHeight: true }
                }
            }
        }
    }
}
