pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "."
import "system"
import "system/MonitorParsers.js" as P

// ============================================================================
// MonitorPage — чиста 3-рядна вкладка моніторингу для DashboardMenu.
// Без дублювання метрик, без мікрошрифтів, єдиний стиль карток із Home/Tools.
// Усі дані надходять з єдиного SystemMonitor (0 власних Process/Timer).
// ============================================================================
Item {
    id: root

    property bool active: false
    signal openSystemMonitorRequested()

    // ---------- Compatibility API (Dashboard / старі прив'язки) ----------
    readonly property real cpuUsage: SystemMonitor.cpuUsage
    readonly property real ramUsage: SystemMonitor.ramUsage
    readonly property real ramUsedGb: SystemMonitor.ramUsedGiB
    readonly property real ramTotalGb: SystemMonitor.ramTotalGiB
    readonly property real prevIdle: 0
    readonly property real prevTotal: 0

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

    // ---------- View model helpers ----------
    readonly property bool monReady: SystemMonitor.discoveryReady
    readonly property bool ramReady: root.monReady && SystemMonitor.ramTotalGiB > 0
    readonly property bool hasGpu: root.monReady && (SystemMonitor.gpuAvailable || String(SystemMonitor.gpuName || "").length > 0)

    function clamp01(v) {
        let n = Number(v)
        if (!isFinite(n)) return 0
        return Math.max(0, Math.min(1, n))
    }

    function pctText(frac) {
        return Math.round(root.clamp01(frac) * 100) + "%"
    }

    function formatTempShort(c) {
        if (c === null || c === undefined || !isFinite(c)) return ""
        return Math.round(c) + "°C"
    }

    function formatFreqMhz(mhz) {
        if (mhz === null || mhz === undefined || !isFinite(mhz) || mhz <= 0) return ""
        if (mhz >= 1000)
            return I18n.t("monitorpage.freq_ghz_value", { value: (mhz / 1000).toFixed(1) })
        return I18n.t("monitorpage.freq_mhz_value", { value: Math.round(mhz) })
    }

    function formatPower(w) {
        if (w === null || w === undefined || !isFinite(w) || w < 0) return ""
        return I18n.t("monitorpage.power_w_value", { value: (Math.round(w * 10) / 10).toFixed(1) })
    }

    function compactGpuName(name) {
        let s = String(name || "").trim()
        if (!s) return ""
        let lower = s.toLowerCase()
        let prefixes = ["nvidia geforce ", "nvidia ", "amd radeon ", "amd ", "intel(r) ", "intel "]
        for (let i = 0; i < prefixes.length; ++i) {
            let p = prefixes[i]
            if (lower.indexOf(p) === 0 && s.length > p.length) {
                s = s.substring(p.length).trim()
                break
            }
        }
        return s.replace(/\s+Laptop GPU$/i, "").trim()
    }

    function tempColor(c) {
        if (c === null || c === undefined || !isFinite(c)) return Theme.textSub
        if (c >= 85) return Theme.accentRed
        if (c >= 70) return Theme.accentYellow
        return Theme.textSub
    }

    function compactUptime(seconds) {
        let s = Math.floor(Number(seconds) || 0)
        if (s <= 0) return "—"
        let d = Math.floor(s / 86400)
        s -= d * 86400
        let h = Math.floor(s / 3600)
        s -= h * 3600
        let m = Math.floor(s / 60)
        if (d > 0) return I18n.t("monitorpage.uptime_dhm", { days: d, hours: h, minutes: m })
        if (h > 0) return I18n.t("monitorpage.uptime_hm", { hours: h, minutes: m })
        return I18n.t("monitorpage.uptime_m", { minutes: m })
    }

    function diskRate(field) {
        let sum = 0
        let list = SystemMonitor.disks || []
        for (let i = 0; i < list.length; ++i)
            sum += Number(list[i][field]) || 0
        return sum
    }

    // Formatted strings
    readonly property string cpuValueText: root.monReady ? root.pctText(root.cpuUsage) : "…"
    readonly property string cpuDetailText: {
        if (!root.monReady) return "…"
        let parts = []
        let t = root.formatTempShort(SystemMonitor.cpuTempC)
        if (t) parts.push(t)
        let f = root.formatFreqMhz(SystemMonitor.cpuFrequencyMhz)
        if (f) parts.push(f)
        return parts.length > 0 ? parts.join("  ·  ") : "—"
    }

    readonly property string gpuValueText: {
        if (!root.monReady) return "…"
        if (!SystemMonitor.gpuAvailable) return I18n.t("monitorpage.idle")
        return root.pctText(SystemMonitor.gpuUsage)
    }
    readonly property string gpuShortName: root.monReady
        ? (root.compactGpuName(SystemMonitor.gpuName) || I18n.t("monitorpage.no_gpu"))
        : I18n.t("monitorpage.detecting")
    readonly property string gpuDetailText: {
        if (!root.monReady) return "…"
        let parts = []
        let t = root.formatTempShort(SystemMonitor.gpuTemperatureC)
        if (t) parts.push(t)
        let p = root.formatPower(SystemMonitor.gpuPowerWatts)
        if (p) parts.push(p)
        return parts.length > 0 ? parts.join("  ·  ") : I18n.t("monitorpage.idle")
    }

    readonly property string ramValueText: root.ramReady ? root.pctText(root.ramUsage) : "…"
    readonly property string ramUsedTotalText: root.ramReady
        ? (SystemMonitor.ramUsedGiB.toFixed(1) + " / " + SystemMonitor.ramTotalGiB.toFixed(1) + " GB")
        : "…"
    readonly property string swapCompactText: {
        if (!root.ramReady) return "…"
        if (SystemMonitor.swapTotalGiB > 0)
            return I18n.t("monitorpage.swap_short", { value: SystemMonitor.swapUsedGiB.toFixed(1) + " GB" })
        return I18n.t("monitorpage.swap_short", { value: I18n.t("audiocontrolpopup.none") })
    }

    readonly property bool diskReady: root.monReady && SystemMonitor.disks && SystemMonitor.disks.length > 0
    readonly property string diskReadText: !root.monReady ? "…" : (root.diskReady ? P.formatSpeed(root.diskRate("readBps")) : "0 B/s")
    readonly property string diskWriteText: !root.monReady ? "…" : (root.diskReady ? P.formatSpeed(root.diskRate("writeBps")) : "0 B/s")

    readonly property bool netReady: root.monReady && SystemMonitor.activeInterface !== ""
    readonly property string netIfaceText: !root.monReady ? "…" : (SystemMonitor.activeInterface || "—")
    readonly property string netDownText: !root.monReady ? "…" : (root.netReady ? P.formatSpeed(SystemMonitor.downloadSpeed) : "0 B/s")
    readonly property string netUpText: !root.monReady ? "…" : (root.netReady ? P.formatSpeed(SystemMonitor.uploadSpeed) : "0 B/s")

    readonly property string uptimeText: root.monReady && SystemMonitor.uptimeSeconds > 0
        ? root.compactUptime(SystemMonitor.uptimeSeconds) : "—"

    // =========================================================================
    // 3 Clean Rows + Compact System Monitor Footer (fits exactly 264px height)
    // =========================================================================
    ColumnLayout {
        anchors.fill: parent
        spacing: 6

        // ---------------- Row 1: CPU + GPU (2 equal large cards) ----------------
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 86
            spacing: 6

            // CPU Card
            Card {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                radius: Theme.radiusLg

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.topMargin: 8
                    anchors.bottomMargin: 8
                    spacing: 5

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Text {
                            text: "CPU"
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            Layout.fillWidth: true
                        }
                        Text {
                            text: root.cpuValueText
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 22
                            font.weight: Font.Bold
                        }
                    }

                    // Clean full-width CPU load bar
                    Rectangle {
                        Layout.fillWidth: true
                        height: 6
                        radius: 3
                        color: Theme.bgSurface
                        clip: true

                        Rectangle {
                            height: parent.height
                            radius: 3
                            width: parent.width * root.clamp01(root.cpuUsage)
                            color: root.cpuUsage >= 0.85 ? Theme.accentRed
                                 : (root.cpuUsage >= 0.65 ? Theme.accentYellow : Theme.accent)
                            Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    Text {
                        Layout.fillWidth: true
                        text: root.cpuDetailText
                        color: root.tempColor(SystemMonitor.cpuTempC)
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                }
            }

            // GPU Card (unified GPU util + name + VRAM bar + temp/power)
            Card {
                visible: root.hasGpu || !root.monReady
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                radius: Theme.radiusLg

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.topMargin: 8
                    anchors.bottomMargin: 8
                    spacing: 3

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0
                            Text {
                                text: "GPU"
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.gpuShortName
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }
                        Text {
                            text: root.gpuValueText
                            color: SystemMonitor.gpuAvailable ? Theme.accentTeal : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: SystemMonitor.gpuAvailable ? 22 : 14
                            font.weight: Font.Bold
                        }
                    }

                    // VRAM progress bar
                    Rectangle {
                        Layout.fillWidth: true
                        height: 5
                        radius: 2.5
                        color: Theme.bgSurface
                        clip: true

                        Rectangle {
                            height: parent.height
                            radius: 2.5
                            width: parent.width * root.clamp01(SystemMonitor.gpuHasVram ? SystemMonitor.gpuVramUsage : SystemMonitor.gpuUsage)
                            color: Theme.accentTeal
                            Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Text {
                            text: root.gpuDetailText
                            color: root.tempColor(SystemMonitor.gpuTemperatureC)
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Text {
                            visible: SystemMonitor.gpuHasVram
                            text: root.gpuVramText
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }

        // ---------------- Row 2: Wide Memory Card ----------------
        Card {
            Layout.fillWidth: true
            Layout.preferredHeight: 66
            radius: Theme.radiusLg

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        text: I18n.t("monitorpage.memory")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    Text {
                        text: root.ramValueText
                        color: Theme.accentSapphire
                        font.family: Theme.fontMono
                        font.pixelSize: 20
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 6
                    radius: 3
                    color: Theme.bgSurface
                    clip: true

                    Rectangle {
                        height: parent.height
                        radius: 3
                        width: parent.width * root.clamp01(root.ramUsage)
                        color: root.ramUsage >= 0.88 ? Theme.accentRed
                             : (root.ramUsage >= 0.72 ? Theme.accentYellow : Theme.accentSapphire)
                        Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        text: root.ramUsedTotalText
                        color: Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                    }
                    Text {
                        text: root.swapCompactText
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 12
                    }
                }
            }
        }

        // ---------------- Row 3: Disk + Network (2 equal compact cards) ----------------
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 60
            spacing: 6

            // Disk Card
            Card {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                radius: Theme.radiusLg

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.topMargin: 6
                    anchors.bottomMargin: 6
                    spacing: 2

                    Text {
                        text: I18n.t("monitorpage.disk")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: I18n.t("monitorpage.read")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            Layout.fillWidth: true
                        }
                        Text {
                            text: root.diskReadText
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: I18n.t("monitorpage.write")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            Layout.fillWidth: true
                        }
                        Text {
                            text: root.diskWriteText
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }

            // Network Card (interface badge, NO IP address)
            Card {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                radius: Theme.radiusLg

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.topMargin: 6
                    anchors.bottomMargin: 6
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Text {
                            text: I18n.t("monitorpage.network")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }
                        Rectangle {
                            visible: root.netIfaceText !== "—" && root.netIfaceText !== "…"
                            height: 16
                            implicitWidth: ifaceLbl.implicitWidth + 8
                            radius: 5
                            color: Theme.bgSurface
                            border.width: 1
                            border.color: Theme.glassBorder
                            Text {
                                id: ifaceLbl
                                anchors.centerIn: parent
                                text: root.netIfaceText
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "↓"
                            color: Theme.accentGreen
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.bold: true
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: root.netDownText
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "↑"
                            color: Theme.accentSapphire
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.bold: true
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: root.netUpText
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }
        }

        // ---------------- Row 4: System Monitor Footer Button + Uptime Badge ----------------
        Rectangle {
            id: sysMonBtn
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            radius: Theme.radiusLg
            color: sysMonMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
            border.color: sysMonMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder
            border.width: 1

            Behavior on color { ColorAnimation { duration: Theme.animFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 8

                Text {
                    text: "󰐰"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                }

                Text {
                    text: I18n.t("monitorpage.system_monitor")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                }

                Rectangle {
                    height: 20
                    implicitWidth: upLbl.implicitWidth + 12
                    radius: 6
                    color: Theme.bgSurface
                    border.width: 1
                    border.color: Theme.glassBorder

                    Text {
                        id: upLbl
                        anchors.centerIn: parent
                        text: I18n.t("monitorpage.uptime_prefix") + " · " + root.uptimeText
                        color: Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                Text {
                    text: "›"
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 16
                    font.bold: true
                }
            }

            MouseArea {
                id: sysMonMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSystemMonitorRequested()
            }
        }
    }
}
