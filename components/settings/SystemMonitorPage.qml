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

    readonly property var _tabSubIds: [
        "monitoring.overview",
        "monitoring.packages",
        "monitoring.processes",
        "monitoring.storage",
        "monitoring.cpu",
        "monitoring.gpu",
        "monitoring.network",
        "monitoring.battery"
    ]

    function _syncSidebarSubItem() {
        var idx = root.tab
        if (idx >= 0 && idx < root._tabSubIds.length)
            SurfaceRouter.activeSubItem = root._tabSubIds[idx]
    }

    function _applyPendingSubTab() {
        var sub = String(SurfaceRouter.pendingSubTab || "").trim().toLowerCase()
        if (sub === "") {
            root._syncSidebarSubItem()
            return
        }
        var map = {
            overview: 0,
            packages: 1,
            processes: 2,
            storage: 3,
            disks: 3,
            cpu: 4,
            gpu: 5,
            network: 6,
            battery: 7
        }
        if (map[sub] !== undefined) {
            root.tab = map[sub]
            root._syncSidebarSubItem()
            SurfaceRouter.clearPendingSetting()
        }
    }

    Connections {
        target: SurfaceRouter
        function onPendingSubTabChanged() { root._applyPendingSubTab() }
        function onSettingJumpRequested(settingId, subTab, seq) { root._applyPendingSubTab() }
    }

    readonly property var tabs: [
        { label: I18n.t("settingssidebar.overview"),    icon: "󰕮" },
        { label: I18n.t("settings.systemmonitorpage.packages"),   icon: "󰏖" },
        { label: I18n.t("settings.systemmonitorpage.processes"),  icon: "󰒓" },
        { label: I18n.t("settings.systemmonitorpage.disks"),    icon: "󰋊" },
        { key: "cpu", label: I18n.t("settings.overviewpage.processor"), icon: "󰻠" },
        { key: "gpu", label: I18n.t("settings.overviewpage.graphics"), icon: "󰢮" },
        { label: I18n.t("settings.systemmonitorpage.network"),   icon: "󰤨" },
        { key: "battery", label: I18n.t("settings.systemmonitorpage.battery"), icon: "󰁹" }
    ]

    function syncConsumers() {
        SystemMonitor.setConsumer("cc-monitoring", root.active)
        BatteryMonitor.setConsumer("cc-battery", root.active && root.tab === 7)
        SystemMonitor.setManagerActive("processes", root.active && (root.tab === 0 || root.tab === 2))
        SystemMonitor.setManagerActive("cpu", root.active && root.tab === 4)
        SystemMonitor.setManagerActive("gpu", root.active && root.tab === 5)
        var needStorage = root.active && root.tab === 3
        if (needStorage && !root._storageAcquired) {
            StorageService.acquire()
            root._storageAcquired = true
        } else if (!needStorage && root._storageAcquired) {
            StorageService.release()
            root._storageAcquired = false
        }
    }

    onActiveChanged: syncConsumers()
    onTabChanged: {
        syncConsumers()
        root._syncSidebarSubItem()
    }
    Component.onCompleted: {
        root._applyPendingSubTab()
        BatteryMonitor.ensureDetected()
        syncConsumers()
    }
    Component.onDestruction: {
        SystemMonitor.setManagerActive("processes", false)
        SystemMonitor.setManagerActive("cpu", false)
        SystemMonitor.setManagerActive("gpu", false)
        SystemMonitor.release("cc-monitoring")
        BatteryMonitor.setConsumer("cc-battery", false)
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
            return I18n.t("settings.systemmonitorpage.collecting_data")
        var list = SystemMonitor.processes || []
        if (list.length === 0)
            return I18n.t("settings.systemmonitorpage.no_data")
        var p = list[0]
        return p.name + " · " + (p.cpu >= 10 ? Math.round(p.cpu) : p.cpu.toFixed(1)) + "%"
    }

    function connectionLabel(type) {
        if (type === "wifi") return "Wi-Fi"
        if (type === "ethernet") return "Ethernet"
        if (type === "vpn") return "VPN"
        if (type === "disconnected") return I18n.t("settings.systemmonitorpage.no_connection")
        return I18n.t("settings.systemmonitorpage.other")
    }

    function auxKindLabel(kind) {
        if (kind === "zram") return "zram"
        if (kind === "virtual") return I18n.t("settings.systemmonitorpage.virtual")
        return String(kind || I18n.t("settings.systemmonitorpage.other_2"))
    }

    function gpuSubtitle() {
        var parts = []
        if (SystemMonitor.gpuAvailable) {
            if (SystemMonitor.gpuVendor)
                parts.push(SystemMonitor.gpuVendor.toUpperCase())
            if (SystemMonitor.gpuDriver)
                parts.push(SystemMonitor.gpuDriver)
            if (SystemMonitor.gpuFrequencyMhz !== null && SystemMonitor.gpuFrequencyMhz !== undefined)
                parts.push(I18n.t("monitorpage.freq_mhz_value", {
                    value: Math.round(SystemMonitor.gpuFrequencyMhz)
                }))
            if (parts.length === 0)
                parts.push("GPU")
        } else {
            parts.push(SystemMonitor.gpuError || I18n.t("settings.systemmonitorpage.no_data_2"))
            if (SystemMonitor.gpuFrequencyMhz !== null && SystemMonitor.gpuFrequencyMhz !== undefined)
                parts.push(I18n.t("monitorpage.freq_mhz_value", {
                    value: Math.round(SystemMonitor.gpuFrequencyMhz)
                }))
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
        radius: Theme.radiusLg
        border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
        border.width: 1
        implicitHeight: 120

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: tile.radius
            anchors.rightMargin: tile.radius
            height: 1
            color: Qt.rgba(1, 1, 1, Theme.isLightTheme ? 0.35 : 0.07)
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            anchors.topMargin: 11
            anchors.bottomMargin: 10
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Rectangle { implicitWidth: 8; implicitHeight: 8; radius: 4; color: tile.accent; opacity: tile.available ? 1 : 0.35 }
                Text {
                    text: tile.title
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
                Text {
                    visible: tile.note.length > 0
                    text: tile.note
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Item { Layout.fillWidth: true; visible: tile.note.length === 0 }
                Text {
                    text: tile.valueText
                    color: tile.available ? Theme.text : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                    font.weight: Font.Bold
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
                emptyText: I18n.t("audiocontrolpopup.unavailable")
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

        implicitHeight: 88
        radius: Theme.radiusLg
        color: summaryMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
        border.color: summaryMa.containsMouse
            ? Qt.rgba(tile.accent.r, tile.accent.g, tile.accent.b, 0.45)
            : Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
        border.width: 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: tile.radius
            anchors.rightMargin: tile.radius
            height: 1
            color: Qt.rgba(1, 1, 1, Theme.isLightTheme ? 0.35 : 0.07)
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 14
            anchors.topMargin: 11
            anchors.bottomMargin: 11
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 7
                Rectangle { implicitWidth: 8; implicitHeight: 8; radius: 4; color: tile.accent }
                Text {
                    text: tile.title
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: "›"
                    color: summaryMa.containsMouse ? tile.accent : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    transform: Translate {
                        x: summaryMa.containsMouse ? 2 : 0
                        Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                    }
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }
            }
            Text {
                Layout.fillWidth: true
                text: tile.valueText
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 15
                font.weight: Font.Bold
                elide: Text.ElideRight
            }
            Text {
                Layout.fillWidth: true
                text: tile.subtitle
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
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
            Layout.preferredHeight: 36
            spacing: 12

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: I18n.t("settingssidebar.system")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 22
                font.weight: Font.Bold
            }
            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: {
                    var _lang = I18n.language
                    return I18n.t("settings.systemmonitorpage.uptime_value", {
                        name: SystemMonitor.cpuModel || I18n.t("settingssidebar.system"),
                        uptime: P.formatUptime(SystemMonitor.uptimeSeconds)
                    })
                }
                color: Theme.textSub
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 12
                elide: Text.ElideRight
            }
            Text {
                Layout.alignment: Qt.AlignBottom
                Layout.bottomMargin: 1
                text: I18n.t("settings.systemmonitorpage.1_hz_refresh")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
            }
        }

        // Сегментний перемикач вкладок на всю ширину контенту (без горизонтального скролу)
        Rectangle {
            id: tabBarContainer
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            radius: Theme.radiusMd
            color: Theme.glassBg
            border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
            border.width: 1
            clip: true

            readonly property bool compactMode: width < 560

            // Скользящий индикатор активной вкладки
            Rectangle {
                id: tabPill
                readonly property Item activeItem: tabRepeater.count > root.tab ? tabRepeater.itemAt(root.tab) : null
                x: activeItem ? (tabBarRow.x + activeItem.x) : 4
                y: 4
                width: activeItem ? activeItem.width : 0
                height: tabBarContainer.height - 8
                radius: Theme.radiusSm
                color: Theme.glassCardActive
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                border.width: 1

                Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
            }

            RowLayout {
                id: tabBarRow
                anchors.fill: parent
                anchors.margins: 4
                spacing: 3

                Repeater {
                    id: tabRepeater
                    model: root.tabs
                    delegate: Item {
                        id: tabBtn
                        required property var modelData
                        required property int index
                        readonly property bool selected: root.tab === index
                        readonly property bool showLabel: tabBtn.selected || !tabBarContainer.compactMode

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: tabRow.implicitWidth + 14

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusSm
                            color: (!tabBtn.selected && tabMa.containsMouse) ? Theme.glassBgHover : "transparent"
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        }

                        RowLayout {
                            id: tabRow
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(implicitWidth, parent.width - 10)
                            spacing: 5

                            Text {
                                text: tabBtn.modelData.icon
                                color: tabBtn.selected ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            }
                            Text {
                                visible: tabBtn.showLabel
                                Layout.fillWidth: true
                                text: tabBtn.modelData.label
                                color: tabBtn.selected ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: tabBtn.selected ? Font.DemiBold : Font.Normal
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                Behavior on color { ColorAnimation { duration: Theme.animFast } }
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
            }
        }

        Loader {
            id: tabLoader
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            sourceComponent: root.tab === 0 ? overviewComp
                           : (root.tab === 1 ? packagesComp
                           : (root.tab === 2 ? processesComp
                           : (root.tab === 3 ? disksComp
                           : (root.tab === 4 ? cpuComp
                           : (root.tab === 5 ? gpuComp
                           : (root.tab === 6 ? networkComp : batteryComp))))))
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
                        subtitle: I18n.t("settings.systemmonitorpage.cores_load_value", {
                            cores: SystemMonitor.cpuCount,
                            load: SystemMonitor.load1.toFixed(2)
                        })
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
                        valueText: SystemMonitor.gpuAvailable ? Math.round(SystemMonitor.gpuUsage * 100) + "%" : I18n.t("audiocontrolpopup.unavailable")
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
                                   : (SystemMonitor.gpuVramShared ? I18n.t("settings.systemmonitorpage.shared") : I18n.t("audiocontrolpopup.unavailable"))
                        subtitle: SystemMonitor.gpuHasVram
                                  ? (SystemMonitor.gpuVramUsedMiB / 1024).toFixed(1) + " / " + (SystemMonitor.gpuVramTotalMiB / 1024).toFixed(1) + " GiB"
                                  : (SystemMonitor.gpuVramShared ? I18n.t("settings.systemmonitorpage.memory_is_shared_with_ram") : I18n.t("settings.systemmonitorpage.no_data_3"))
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
                        note: I18n.t("settings.systemmonitorpage.60_p")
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
                        note: I18n.t("settings.systemmonitorpage.60_p")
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
                              : I18n.t("settings.systemmonitorpage.60_p")
                        valueText: SystemMonitor.gpuAvailable ? Math.round(SystemMonitor.gpuUsage * 100) + "%" : I18n.t("audiocontrolpopup.unavailable")
                        accent: Theme.accentTeal
                        values: SystemMonitor.gpuHistory
                        maxValue: 1.0
                        available: SystemMonitor.gpuAvailable
                    }
                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 120
                        title: I18n.t("settings.systemmonitorpage.temperature")
                        note: SystemMonitor.tempPrimaryLabel
                        valueText: {
                            var _lang = I18n.language
                            return P.formatTemp(SystemMonitor.tempPrimaryC)
                        }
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
                        title: I18n.t("settings.systemmonitorpage.processes")
                        valueText: SystemMonitor.processCount > 0
                            ? I18n.plural("settings.systemmonitorpage.processes_count",
                                          SystemMonitor.processCount)
                            : I18n.t("settings.systemmonitorpage.no_data")
                        subtitle: root.topProcessText()
                        accent: Theme.accentYellow
                        onClicked: root.tab = 2
                    }
                    SummaryTile {
                        Layout.fillWidth: true
                        title: I18n.t("settings.systemmonitorpage.drives")
                        valueText: I18n.plural("settings.systemmonitorpage.physical_carriers_count",
                                               SystemMonitor.disks ? SystemMonitor.disks.length : 0)
                        subtitle: I18n.t("settings.systemmonitorpage.disk_io", {
                            read: P.formatSpeed(root.diskTotalRead()),
                            write: P.formatSpeed(root.diskTotalWrite())
                        })
                        accent: Theme.accentGreen
                        onClicked: root.tab = 3
                    }
                    SummaryTile {
                        Layout.fillWidth: true
                        title: I18n.t("settings.systemmonitorpage.network")
                        valueText: SystemMonitor.activeInterface || I18n.t("settings.systemmonitorpage.no_route")
                        subtitle: "↓ " + P.formatSpeed(SystemMonitor.downloadSpeed) + " · ↑ " + P.formatSpeed(SystemMonitor.uploadSpeed)
                        accent: Theme.accentSapphire
                        onClicked: root.tab = 6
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
    Component {
        id: disksComp
        DiskManagerTab {
            active: root.active && root.tab === 3
        }
    }

    // ------------------------------------------------------------------ CPU Manager tab
    Component {
        id: cpuComp
        CpuManagerTab {
            active: root.active && root.tab === 4
        }
    }

    // ------------------------------------------------------------------ GPU Manager tab
    Component {
        id: gpuComp
        GpuManagerTab {
            active: root.active && root.tab === 5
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
                                text: SystemMonitor.activeInterface || I18n.t("settings.systemmonitorpage.no_active_interface")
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
                                    text: I18n.t("settings.systemmonitorpage.download")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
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
                                    text: I18n.t("settings.systemmonitorpage.upload")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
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
                        title: I18n.t("settings.systemmonitorpage.download_upper")
                        note: I18n.t("settings.systemmonitorpage.60_p")
                        valueText: P.formatSpeed(SystemMonitor.downloadSpeed)
                        accent: Theme.accentGreen
                        values: SystemMonitor.netDownHistory
                        autoScale: true
                        available: SystemMonitor.activeInterface !== ""
                    }
                    ChartTile {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 116
                        title: I18n.t("settings.systemmonitorpage.upload_upper")
                        note: I18n.t("settings.systemmonitorpage.60_p")
                        valueText: P.formatSpeed(SystemMonitor.uploadSpeed)
                        accent: Theme.accentPeach
                        values: SystemMonitor.netUpHistory
                        autoScale: true
                        available: SystemMonitor.activeInterface !== ""
                    }
                }

                Text {
                    Layout.topMargin: 4
                    text: I18n.t("settings.systemmonitorpage.interfaces_traffic_not_summed")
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
                        text: I18n.t("settings.systemmonitorpage.no_network_interfaces_detected")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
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
                                    text: I18n.t("settings.systemmonitorpage.active")
                                    color: Theme.accentGreen
                                    font.family: Theme.fontMono
                                    font.pixelSize: 8
                                    font.bold: true
                                }
                            }
                            Text {
                                text: root.connectionLabel(ifaceCard.modelData.connectionType)
                                    + (ifaceCard.modelData.isVirtual ? I18n.t("settings.systemmonitorpage.virtual_2") : "")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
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

    // ------------------------------------------------------------------ Packages tab
    Component {
        id: packagesComp
        PackageManagerTab {
            active: root.active && root.tab === 1
        }
    }

    // ------------------------------------------------------------------ Battery tab
    Component {
        id: batteryComp
        BatteryTab {}
    }
}
