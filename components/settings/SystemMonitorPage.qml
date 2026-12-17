pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "../system"
import "../system/MonitorParsers.js" as P
import "../widgets"

Item {
    id: root

    // Set by ControlCenter via Loader binding (ccWindow.visible && currentPage).
    property bool active: false
    property int tab: 0
    property bool _storageAcquired: false

    readonly property var tabs: [
        { label: "Огляд",    icon: "󰕮" },
        { label: "Процеси",  icon: "󰒓" },
        { label: "Диски",    icon: "󰋊" },
        { label: "Мережа",   icon: "󰤨" }
    ]

    function syncConsumers() {
        SystemMonitor.setConsumer("cc-monitoring", root.active)
        var needStorage = root.active && root.tab === 2
        if (needStorage && !root._storageAcquired) {
            StorageService.acquire()
            root._storageAcquired = true
        } else if (!needStorage && root._storageAcquired) {
            StorageService.release()
            root._storageAcquired = false
        }
    }

    onActiveChanged: syncConsumers()
    onTabChanged: syncConsumers()
    Component.onCompleted: syncConsumers()
    Component.onDestruction: {
        SystemMonitor.release("cc-monitoring")
        if (root._storageAcquired) {
            StorageService.release()
            root._storageAcquired = false
        }
    }

    function diskTotalRead() {
        var sum = 0
        var list = SystemMonitor.disks || []
        for (let i = 0; i < list.length; ++i)
            sum += list[i].readBps || 0
        return sum
    }

    function diskTotalWrite() {
        var sum = 0
        var list = SystemMonitor.disks || []
        for (let i = 0; i < list.length; ++i)
            sum += list[i].writeBps || 0
        return sum
    }

    function topProcessText() {
        if (!SystemMonitor.processesReady)
            return "Збір даних…"
        var list = SystemMonitor.processes || []
        if (list.length === 0)
            return "Немає даних"
        var p = list[0]
        return p.name + " · " + (p.cpu >= 10 ? Math.round(p.cpu) : p.cpu.toFixed(1)) + "%"
    }

    function connectionLabel(type) {
        if (type === "wifi") return "Wi-Fi"
        if (type === "ethernet") return "Ethernet"
        if (type === "vpn") return "VPN"
        if (type === "disconnected") return "Немає з'єднання"
        return "Інше"
    }

    function auxKindLabel(kind) {
        if (kind === "zram") return "zram"
        if (kind === "virtual") return "віртуальний"
        return String(kind || "інше")
    }

    function gpuSubtitle() {
        var parts = []
        if (SystemMonitor.gpuAvailable) {
            if (SystemMonitor.gpuVendor)
                parts.push(SystemMonitor.gpuVendor.toUpperCase())
            if (SystemMonitor.gpuDriver)
                parts.push(SystemMonitor.gpuDriver)
            if (SystemMonitor.gpuFrequencyMhz !== null && SystemMonitor.gpuFrequencyMhz !== undefined)
                parts.push(Math.round(SystemMonitor.gpuFrequencyMhz) + " МГц")
            if (parts.length === 0)
                parts.push("GPU")
        } else {
            parts.push(SystemMonitor.gpuError || "Дані відсутні")
            if (SystemMonitor.gpuFrequencyMhz !== null && SystemMonitor.gpuFrequencyMhz !== undefined)
                parts.push(Math.round(SystemMonitor.gpuFrequencyMhz) + " МГц")
        }
        return parts.join(" · ")
    }

    // ------------------------------------------------------------------ Reusable tiles
    component ChartTile: Rectangle {
        id: tile
        property string title: ""
        property string valueText: ""
        property string note: ""
        property color accent: Theme.accent
        property var values: []
        property real maxValue: 1.0
        property bool autoScale: false
        property bool available: true

        color: Theme.glassCard
        radius: Theme.radiusMd
        border.color: Theme.glassBorder
        border.width: 1
        implicitHeight: 116

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 8
            anchors.bottomMargin: 8
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Rectangle { implicitWidth: 6; implicitHeight: 6; radius: 3; color: tile.accent; opacity: tile.available ? 1 : 0.35 }
                Text {
                    text: tile.title
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                    font.letterSpacing: 0.6
                }
                Text {
                    visible: tile.note.length > 0
                    text: tile.note
                    color: Theme.textMuted
                    font.pixelSize: 9
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Item { Layout.fillWidth: true; visible: tile.note.length === 0 }
                Text {
                    text: tile.valueText
                    color: tile.available ? Theme.text : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.bold: true
                }
            }

            Sparkline {
                Layout.fillWidth: true
                Layout.fillHeight: true
                values: tile.values
                maxValue: tile.maxValue
                autoScale: tile.autoScale
                minMax: 1024
                lineColor: tile.accent
                fillColor: Qt.rgba(tile.accent.r, tile.accent.g, tile.accent.b, 0.14)
                available: tile.available
                emptyText: "Недоступно"
            }
        }
    }

    component SummaryTile: Rectangle {
        id: tile
        property string title: ""
        property string valueText: ""
        property string subtitle: ""
        property color accent: Theme.accent
        signal clicked()

        implicitHeight: 84
        radius: Theme.radiusMd
        color: summaryMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
        border.color: Theme.glassBorder
        border.width: 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 9
            anchors.bottomMargin: 9
            spacing: 3

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Rectangle { implicitWidth: 6; implicitHeight: 6; radius: 3; color: tile.accent }
                Text {
                    text: tile.title
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 0.8
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: "›"
                    color: Theme.textMuted
                    font.pixelSize: 13
                }
            }
            Text {
                Layout.fillWidth: true
                text: tile.valueText
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 13
                font.bold: true
                elide: Text.ElideRight
            }
            Text {
                Layout.fillWidth: true
                text: tile.subtitle
                color: Theme.textSub
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }

        MouseArea {
            id: summaryMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tile.clicked()
        }
    }

    // ------------------------------------------------------------------ Layout
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 24
        anchors.rightMargin: 24
        anchors.topMargin: 16
        anchors.bottomMargin: 16
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            spacing: 10

            Text {
                text: "Моніторинг"
                color: Theme.text
                font.pixelSize: 20
                font.bold: true
                font.family: Theme.fontMono
            }
            Text {
                Layout.fillWidth: true
                text: (SystemMonitor.cpuModel || "Система") + " · аптайм " + P.formatUptime(SystemMonitor.uptimeSeconds)
                color: Theme.textSub
                font.pixelSize: 11
                elide: Text.ElideRight
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            spacing: 6

            Repeater {
                model: root.tabs
                delegate: Rectangle {
                    id: tabBtn
                    required property var modelData
                    required property int index
                    readonly property bool selected: root.tab === index

                    implicitWidth: tabRow.implicitWidth + 22
                    implicitHeight: 28
                    radius: Theme.radiusSm
                    color: selected
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16 * Theme.glassOpacity)
                        : (tabMa.containsMouse ? Theme.glassCardHover : "transparent")
                    border.color: selected ? Theme.glassBorderFocus : "transparent"
                    border.width: 1

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                    RowLayout {
                        id: tabRow
                        anchors.centerIn: parent
                        spacing: 5
                        Text {
                            text: tabBtn.modelData.icon
                            color: tabBtn.selected ? Theme.accent : Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                        Text {
                            text: tabBtn.modelData.label
                            color: tabBtn.selected ? Theme.text : Theme.textSub
                            font.pixelSize: 11
                            font.bold: tabBtn.selected
                        }
                    }

                    MouseArea {
                        id: tabMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.tab = tabBtn.index
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                text: "1 Гц · оновлення лише коли сторінка активна"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
            }
        }

        Loader {
            id: tabLoader
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            sourceComponent: root.tab === 0 ? overviewComp
                           : (root.tab === 1 ? processesComp
                           : (root.tab === 2 ? disksComp : networkComp))
        }
    }

    // ------------------------------------------------------------------ Overview tab
    Component {
        id: overviewComp

        Flickable {
            id: overviewFlick
            clip: true
            contentWidth: width
            contentHeight: overviewCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: overviewCol
                width: Math.max(0, overviewFlick.width - (overviewFlick.contentHeight > overviewFlick.height ? 10 : 0))
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    MetricCard {
                        Layout.fillWidth: true
                        title: "CPU"
                        valueText: Math.round(SystemMonitor.cpuUsage * 100) + "%"
                        subtitle: SystemMonitor.cpuCount + " ядер · load " + SystemMonitor.load1.toFixed(2)
                        accent: Theme.accent
                        fraction: SystemMonitor.cpuUsage
                        available: true
                    }
                    MetricCard {
                        Layout.fillWidth: true
                        title: "RAM"
                        valueText: Math.round(SystemMonitor.ramUsage * 100) + "%"
                        subtitle: SystemMonitor.ramUsedGiB.toFixed(1) + " / " + SystemMonitor.ramTotalGiB.toFixed(1) + " GiB"
                        accent: Theme.accentSapphire
                        fraction: SystemMonitor.ramUsage
                        available: SystemMonitor.ramTotalGiB > 0
                    }
                    MetricCard {
                        Layout.fillWidth: true
                        title: "GPU"
                        valueText: SystemMonitor.gpuAvailable ? Math.round(SystemMonitor.gpuUsage * 100) + "%" : "Недоступно"
                        subtitle: root.gpuSubtitle()
                        accent: Theme.accentTeal
                        fraction: SystemMonitor.gpuAvailable ? SystemMonitor.gpuUsage : -1
                        available: SystemMonitor.gpuAvailable
                    }
                    MetricCard {
                        Layout.fillWidth: true
                        title: "VRAM"
                        valueText: SystemMonitor.gpuHasVram
                                   ? Math.round(SystemMonitor.gpuVramUsage * 100) + "%"
                                   : (SystemMonitor.gpuVramShared ? "Спільна" : "Недоступно")
                        subtitle: SystemMonitor.gpuHasVram
                                  ? (SystemMonitor.gpuVramUsedMiB / 1024).toFixed(1) + " / " + (SystemMonitor.gpuVramTotalMiB / 1024).toFixed(1) + " GiB"
                                  : (SystemMonitor.gpuVramShared ? "пам'ять спільна з RAM" : "дані відсутні")
                        accent: Theme.accentSecondary
                        fraction: SystemMonitor.gpuHasVram ? SystemMonitor.gpuVramUsage : -1
                        available: SystemMonitor.gpuHasVram || SystemMonitor.gpuVramShared
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 10
                    rowSpacing: 10

                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 116
                        title: "CPU"
                        note: "60 с"
                        valueText: Math.round(SystemMonitor.cpuUsage * 100) + "%"
                        accent: Theme.accent
                        values: SystemMonitor.cpuHistory
                        maxValue: 1.0
                        available: true
                    }
                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 116
                        title: "RAM"
                        note: "60 с"
                        valueText: SystemMonitor.ramUsedGiB.toFixed(1) + " / " + SystemMonitor.ramTotalGiB.toFixed(1) + " GiB"
                        accent: Theme.accentSapphire
                        values: SystemMonitor.ramHistory
                        maxValue: 1.0
                        available: SystemMonitor.ramTotalGiB > 0
                    }
                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 116
                        title: "GPU"
                        note: SystemMonitor.gpuVendor
                              ? SystemMonitor.gpuVendor.toUpperCase() + (SystemMonitor.gpuDriver ? " · " + SystemMonitor.gpuDriver : "")
                              : "60 с"
                        valueText: SystemMonitor.gpuAvailable ? Math.round(SystemMonitor.gpuUsage * 100) + "%" : "Недоступно"
                        accent: Theme.accentTeal
                        values: SystemMonitor.gpuHistory
                        maxValue: 1.0
                        available: SystemMonitor.gpuAvailable
                    }
                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 116
                        title: "ТЕМПЕРАТУРА"
                        note: SystemMonitor.tempPrimaryLabel
                        valueText: P.formatTemp(SystemMonitor.tempPrimaryC)
                        accent: Theme.accentPeach
                        values: SystemMonitor.tempHistory
                        maxValue: 1.0
                        available: SystemMonitor.tempPrimaryC !== null && SystemMonitor.tempPrimaryC !== undefined
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    SummaryTile {
                        Layout.fillWidth: true
                        title: "ПРОЦЕСИ"
                        valueText: SystemMonitor.processCount > 0 ? (SystemMonitor.processCount + " процесів") : "Немає даних"
                        subtitle: root.topProcessText()
                        accent: Theme.accentYellow
                        onClicked: root.tab = 1
                    }
                    SummaryTile {
                        Layout.fillWidth: true
                        title: "НАКОПИЧУВАЧІ"
                        valueText: (SystemMonitor.disks ? SystemMonitor.disks.length : 0) + " фіз. носіїв"
                        subtitle: "Чит. " + P.formatSpeed(root.diskTotalRead()) + " · Зап. " + P.formatSpeed(root.diskTotalWrite())
                        accent: Theme.accentGreen
                        onClicked: root.tab = 2
                    }
                    SummaryTile {
                        Layout.fillWidth: true
                        title: "МЕРЕЖА"
                        valueText: SystemMonitor.activeInterface || "Немає маршруту"
                        subtitle: "↓ " + P.formatSpeed(SystemMonitor.downloadSpeed) + " · ↑ " + P.formatSpeed(SystemMonitor.uploadSpeed)
                        accent: Theme.accentSapphire
                        onClicked: root.tab = 3
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------------ Processes tab
    Component {
        id: processesComp
        ProcessTable {
            processes: SystemMonitor.processes
            ready: SystemMonitor.processesReady
        }
    }

    // ------------------------------------------------------------------ Disks tab
    function diskKind(d) {
        if (!d)
            return "Диск"
        if (String(d.name).indexOf("nvme") === 0)
            return "NVMe"
        return d.rotational ? "HDD" : "SSD"
    }

    function mountColor(pct) {
        if (pct >= 90) return Theme.accentRed
        if (pct >= 75) return Theme.accentYellow
        return Theme.accentGreen
    }

    Component {
        id: disksComp

        Flickable {
            id: disksFlick
            clip: true
            contentWidth: width
            contentHeight: disksCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: disksCol
                width: Math.max(0, disksFlick.width - (disksFlick.contentHeight > disksFlick.height ? 10 : 0))
                spacing: 8

                Text {
                    text: "ФІЗИЧНІ НАКОПИЧУВАЧІ"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 1.0
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 48
                    visible: !SystemMonitor.disks || SystemMonitor.disks.length === 0
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1
                    Text {
                        anchors.centerIn: parent
                        text: "Фізичні накопичувачі не виявлено"
                        color: Theme.textMuted
                        font.pixelSize: 11
                    }
                }

                Repeater {
                    model: SystemMonitor.disks
                    delegate: Rectangle {
                        id: diskCard
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 70
                        radius: Theme.radiusMd
                        color: Theme.glassCard
                        border.color: Theme.glassBorder
                        border.width: 1

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            anchors.topMargin: 9
                            anchors.bottomMargin: 9
                            spacing: 5

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: diskCard.modelData.name
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                    font.bold: true
                                }
                                Rectangle {
                                    implicitWidth: kindText.implicitWidth + 10
                                    implicitHeight: 16
                                    radius: 5
                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                                    Text {
                                        id: kindText
                                        anchors.centerIn: parent
                                        text: root.diskKind(diskCard.modelData)
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 8
                                        font.bold: true
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: String(diskCard.modelData.model || "").trim()
                                    color: Theme.textSub
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                                Text {
                                    text: P.formatBytes(diskCard.modelData.bytes)
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                }
                                Text {
                                    text: diskCard.modelData.temperatureC !== null && diskCard.modelData.temperatureC !== undefined
                                          ? P.formatTemp(diskCard.modelData.temperatureC)
                                          : "Темп. недоступна"
                                    color: diskCard.modelData.temperatureC > 70 ? Theme.accentRed : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 12

                                Text {
                                    text: "Чит. " + P.formatSpeed(diskCard.modelData.readBps)
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                                Text {
                                    text: "Зап. " + P.formatSpeed(diskCard.modelData.writeBps)
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                                Text {
                                    text: "IOPS " + Math.round(diskCard.modelData.readIops) + "/" + Math.round(diskCard.modelData.writeIops)
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: "Завантаження " + Math.round(diskCard.modelData.busyPct) + "%"
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                                Rectangle {
                                    Layout.preferredWidth: 90
                                    Layout.preferredHeight: 5
                                    radius: 2
                                    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.1)
                                    Rectangle {
                                        width: parent.width * Math.max(0, Math.min(1, diskCard.modelData.busyPct / 100))
                                        height: parent.height
                                        radius: parent.radius
                                        color: diskCard.modelData.busyPct > 85 ? Theme.accentRed : Theme.accentGreen
                                    }
                                }
                            }
                        }
                    }
                }

                Text {
                    visible: SystemMonitor.partitions.length > 0
                    Layout.topMargin: 4
                    text: "РОЗДІЛИ"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 1.0
                }

                Repeater {
                    model: SystemMonitor.partitions
                    delegate: Rectangle {
                        id: partCard
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
                        radius: Theme.radiusSm
                        color: Theme.glassCard
                        border.color: Theme.glassBorder
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            Text {
                                text: partCard.modelData.name
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                text: "розділ " + partCard.modelData.parent
                                color: Theme.textMuted
                                font.pixelSize: 9
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: P.formatBytes(partCard.modelData.bytes)
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                        }
                    }
                }

                Text {
                    visible: SystemMonitor.auxDisks.length > 0
                    Layout.topMargin: 4
                    text: "ZRAM / ВІРТУАЛЬНІ ПРИСТРОЇ"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 1.0
                }

                Repeater {
                    model: SystemMonitor.auxDisks
                    delegate: Rectangle {
                        id: auxCard
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        radius: Theme.radiusSm
                        color: Theme.glassCard
                        border.color: Theme.glassBorder
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            Text {
                                text: auxCard.modelData.name
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Rectangle {
                                implicitWidth: auxKindTxt.implicitWidth + 10
                                implicitHeight: 16
                                radius: 5
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                                Text {
                                    id: auxKindTxt
                                    anchors.centerIn: parent
                                    text: root.auxKindLabel(auxCard.modelData.kind)
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 8
                                    font.bold: true
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: auxCard.modelData.model || ""
                                color: Theme.textMuted
                                font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                            Text {
                                text: P.formatBytes(auxCard.modelData.bytes)
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                text: "↓ " + P.formatSpeed(auxCard.modelData.readBps) + " · ↑ " + P.formatSpeed(auxCard.modelData.writeBps)
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                        }
                    }
                }

                Text {
                    Layout.topMargin: 4
                    text: "ФАЙЛОВІ СИСТЕМИ"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 1.0
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 44
                    visible: !StorageService.ready || !StorageService.mounts || StorageService.mounts.length === 0
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1
                    Text {
                        anchors.centerIn: parent
                        text: StorageService.ready ? "Файлові системи не виявлено" : "Завантаження файлових систем…"
                        color: Theme.textMuted
                        font.pixelSize: 11
                    }
                }

                Repeater {
                    model: StorageService.mounts
                    delegate: Rectangle {
                        id: fsCard
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: Theme.radiusSm
                        color: Theme.glassCard
                        border.color: Theme.glassBorder
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 10

                            Text {
                                Layout.fillWidth: true
                                text: fsCard.modelData.mountPoint
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                elide: Text.ElideMiddle
                            }
                            Text {
                                text: P.formatBytes(fsCard.modelData.usedBytes) + " / " + P.formatBytes(fsCard.modelData.totalBytes)
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                text: "вільно " + P.formatBytes(fsCard.modelData.availBytes)
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                            Rectangle {
                                Layout.preferredWidth: 84
                                Layout.preferredHeight: 5
                                radius: 2
                                color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.1)
                                Rectangle {
                                    width: parent.width * Math.max(0, Math.min(1, (fsCard.modelData.usedPercent || 0) / 100))
                                    height: parent.height
                                    radius: parent.radius
                                    color: root.mountColor(fsCard.modelData.usedPercent || 0)
                                }
                            }
                            Text {
                                Layout.preferredWidth: 34
                                horizontalAlignment: Text.AlignRight
                                text: (fsCard.modelData.usedPercent || 0) + "%"
                                color: root.mountColor(fsCard.modelData.usedPercent || 0)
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

    // ------------------------------------------------------------------ Network tab
    Component {
        id: networkComp

        Flickable {
            id: netFlick
            clip: true
            contentWidth: width
            contentHeight: netCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: netCol
                width: Math.max(0, netFlick.width - (netFlick.contentHeight > netFlick.height ? 10 : 0))
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 76
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        anchors.topMargin: 10
                        anchors.bottomMargin: 10
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                text: SystemMonitor.activeInterface || "Немає активного інтерфейсу"
                                color: SystemMonitor.activeInterface ? Theme.text : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                                font.bold: true
                            }
                            Rectangle {
                                visible: SystemMonitor.activeInterface !== ""
                                implicitWidth: connText.implicitWidth + 12
                                implicitHeight: 17
                                radius: 5
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                Text {
                                    id: connText
                                    anchors.centerIn: parent
                                    text: root.connectionLabel(SystemMonitor.connectionType)
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }
                            Rectangle {
                                visible: SystemMonitor.vpnActive
                                implicitWidth: vpnText.implicitWidth + 12
                                implicitHeight: 17
                                radius: 5
                                color: Qt.rgba(Theme.accentPeach.r, Theme.accentPeach.g, Theme.accentPeach.b, 0.16)
                                Text {
                                    id: vpnText
                                    anchors.centerIn: parent
                                    text: "VPN"
                                    color: Theme.accentPeach
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "IP: " + (SystemMonitor.ipAddress || "—")
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 24

                            RowLayout {
                                spacing: 6
                                Text {
                                    text: "↓"
                                    color: Theme.accentGreen
                                    font.pixelSize: 16
                                    font.bold: true
                                }
                                Text {
                                    text: P.formatSpeed(SystemMonitor.downloadSpeed)
                                    color: Theme.accentGreen
                                    font.family: Theme.fontMono
                                    font.pixelSize: 16
                                    font.bold: true
                                }
                                Text {
                                    text: "Download"
                                    color: Theme.textMuted
                                    font.pixelSize: 10
                                }
                            }
                            RowLayout {
                                spacing: 6
                                Text {
                                    text: "↑"
                                    color: Theme.accentPeach
                                    font.pixelSize: 16
                                    font.bold: true
                                }
                                Text {
                                    text: P.formatSpeed(SystemMonitor.uploadSpeed)
                                    color: Theme.accentPeach
                                    font.family: Theme.fontMono
                                    font.pixelSize: 16
                                    font.bold: true
                                }
                                Text {
                                    text: "Upload"
                                    color: Theme.textMuted
                                    font.pixelSize: 10
                                }
                            }
                            Item { Layout.fillWidth: true }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 116
                        title: "DOWNLOAD"
                        note: "60 с"
                        valueText: P.formatSpeed(SystemMonitor.downloadSpeed)
                        accent: Theme.accentGreen
                        values: SystemMonitor.netDownHistory
                        autoScale: true
                        available: SystemMonitor.activeInterface !== ""
                    }
                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 116
                        title: "UPLOAD"
                        note: "60 с"
                        valueText: P.formatSpeed(SystemMonitor.uploadSpeed)
                        accent: Theme.accentPeach
                        values: SystemMonitor.netUpHistory
                        autoScale: true
                        available: SystemMonitor.activeInterface !== ""
                    }
                }

                Text {
                    Layout.topMargin: 4
                    text: "ІНТЕРФЕЙСИ (без підсумовування трафіку)"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 1.0
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 44
                    visible: !SystemMonitor.interfaces || SystemMonitor.interfaces.length === 0
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1
                    Text {
                        anchors.centerIn: parent
                        text: "Мережеві інтерфейси не виявлено"
                        color: Theme.textMuted
                        font.pixelSize: 11
                    }
                }

                Repeater {
                    model: SystemMonitor.interfaces
                    delegate: Rectangle {
                        id: ifaceCard
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: Theme.radiusSm
                        color: ifaceCard.modelData.isActive
                               ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                               : Theme.glassCard
                        border.color: ifaceCard.modelData.isActive ? Theme.glassBorderFocus : Theme.glassBorder
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            Text {
                                text: ifaceCard.modelData.name
                                color: ifaceCard.modelData.isActive ? Theme.text : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.bold: ifaceCard.modelData.isActive
                            }
                            Rectangle {
                                visible: ifaceCard.modelData.isActive
                                implicitWidth: activeTxt.implicitWidth + 10
                                implicitHeight: 16
                                radius: 5
                                color: Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.16)
                                Text {
                                    id: activeTxt
                                    anchors.centerIn: parent
                                    text: "активний"
                                    color: Theme.accentGreen
                                    font.family: Theme.fontMono
                                    font.pixelSize: 8
                                    font.bold: true
                                }
                            }
                            Text {
                                text: root.connectionLabel(ifaceCard.modelData.connectionType)
                                    + (ifaceCard.modelData.isVirtual ? " · віртуальний" : "")
                                color: Theme.textMuted
                                font.pixelSize: 10
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "↓ " + P.formatSpeed(ifaceCard.modelData.rxRate)
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                text: "↑ " + P.formatSpeed(ifaceCard.modelData.txRate)
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                        }
                    }
                }
            }
        }
    }
}
