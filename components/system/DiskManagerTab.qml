import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "."
import "../widgets"

Item {
    id: root
    anchors.fill: parent

    property bool active: false
    readonly property var disks: StorageService.disks || []
    readonly property var liveDisks: SystemMonitor.disks || []
    property string selectedName: ""
    property string selectedSegmentName: ""
    property bool revealSerial: false
    property var history: ({})

    readonly property var selectedDisk: {
        for (var i = 0; i < disks.length; ++i)
            if (disks[i].name === selectedName) return disks[i]
        return null
    }
    readonly property var selectedSegment: {
        if (!selectedDisk) return null
        var segs = selectedDisk.segments || []
        for (var i = 0; i < segs.length; ++i)
            if ((segs[i].name || "free") === selectedSegmentName) return segs[i]
        return segs.length > 0 ? segs[0] : null
    }
    readonly property var live: {
        var name = selectedName
        for (var i = 0; i < liveDisks.length; ++i)
            if (liveDisks[i].name === name) return liveDisks[i]
        return null
    }

    function liveFor(name) {
        for (var i = 0; i < liveDisks.length; ++i)
            if (liveDisks[i].name === name) return liveDisks[i]
        return null
    }

    function syncSelection() {
        if (disks.length === 0) {
            if (selectedName !== "") selectedName = ""
            return
        }
        var found = false
        for (var i = 0; i < disks.length; ++i)
            if (disks[i].name === selectedName) found = true
        if (!found) {
            selectedName = disks[0].name
            selectedSegmentName = ""
            revealSerial = false
        }
        ensureSmart()
    }

    function ensureSmart() {
        if (selectedName.length > 0 && StorageService.smartData[selectedName] === undefined
                && !StorageService.isSmartLoading(selectedName))
            StorageService.requestSmart(selectedName, false)
    }

    onSelectedNameChanged: {
        revealSerial = false
        selectedSegmentName = ""
        ensureSmart()
    }
    onActiveChanged: if (active) syncSelection()
    onDisksChanged: syncSelection()
    Component.onCompleted: {
        if (StorageService.disks && StorageService.disks.length > 0) syncSelection()
    }
    Connections {
        target: StorageService
        function onDisksChanged() { root.syncSelection() }
    }

    function fmtBytes(v) { return StorageService.formatBytes(v) }
    function fmtSpeed(v) {
        var n = Number(v) || 0
        if (n < 1024) return n.toFixed(0) + " B/s"
        if (n < 1024 * 1024) return (n / 1024).toFixed(1) + " KB/s"
        return (n / 1048576).toFixed(1) + " MB/s"
    }
    function kindLabel(kind) {
        if (kind === "nvme") return "NVMe SSD"
        if (kind === "hdd") return "HDD"
        if (kind === "usb") return "USB"
        return "SATA SSD"
    }
    function ifaceLabel(disk) {
        if (!disk) return "—"
        if (disk.interface && disk.interface.length > 0) return disk.interface
        if (disk.kind === "nvme") return "NVMe"
        if (disk.kind === "usb") return "USB"
        return "—"
    }
    function segTitle(seg) {
        if (!seg) return ""
        if (seg.unallocated) return I18n.t("system.diskmanagertab.free_space")
        return seg.name || I18n.t("system.diskmanagertab.partition")
    }
    function segPurpose(seg) {
        if (!seg) return ""
        if (seg.unallocated) return I18n.t("system.diskmanagertab.unallocated_space")
        var mounts = seg.mountpoints || []
        if (mounts.indexOf("/") >= 0) return I18n.t("system.diskmanagertab.mount_root")
        if (mounts.indexOf("/home") >= 0) return I18n.t("system.diskmanagertab.mount_home")
        if (mounts.indexOf("/boot/efi") >= 0 || mounts.indexOf("/efi") >= 0
                || String(seg.partType).toLowerCase().indexOf("efi") >= 0) return I18n.t("system.diskmanagertab.mount_efi")
        if (String(seg.fstype).toLowerCase() === "swap" || mounts.indexOf("[SWAP]") >= 0)
            return I18n.t("system.diskmanagertab.mount_swap")
        return I18n.t("system.diskmanagertab.other")
    }
    function segColor(seg, index) {
        if (!seg || seg.unallocated) return Qt.rgba(Theme.textMuted.r, Theme.textMuted.g, Theme.textMuted.b, 0.22)
        var palette = [Theme.accent, Theme.accentGreen, Theme.accentSecondary,
                       Theme.accentSapphire, Theme.accentYellow, Theme.accentPeach]
        return palette[index % palette.length]
    }
    function healthColor(v) {
        if (v === null || v === undefined) return Theme.textMuted
        if (v >= 90) return Theme.accentGreen
        if (v >= 70) return Theme.accentYellow
        return Theme.accentRed
    }

    property Timer historyTimer: Timer {
        interval: 1000
        repeat: true
        running: root.active && root.selectedName.length > 0
        onTriggered: {
            var name = root.selectedName
            if (!name) return
            var live = root.liveFor(name)
            var h = root.history
            var rec = h[name] || ({ read: [], write: [] })
            var r = rec.read.slice()
            var w = rec.write.slice()
            r.push(live ? (live.readBps || 0) : 0)
            w.push(live ? (live.writeBps || 0) : 0)
            if (r.length > 60) r.shift()
            if (w.length > 60) w.shift()
            var next = {}
            for (var k in h) next[k] = h[k]
            next[name] = { read: r, write: w }
            root.history = next
        }
    }

    // ------------------------------------------------------------------ Schematic device art
    component DiskArt: Canvas {
        id: art
        property string kind: "ssd"
        property string accentColor: Theme.accent

        implicitWidth: 112
        implicitHeight: 68
        onKindChanged: requestPaint()
        onAccentColorChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        function rgba(c, a) {
            return "rgba(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + ","
                + Math.round(c.b * 255) + "," + a + ")"
        }

        onPaint: {
            var ctx = getContext("2d")
            var w = width, h = height
            ctx.clearRect(0, 0, w, h)
            var accent = art.accentColor
            var card = Theme.glassCard
            var border = Theme.glassBorder
            ctx.lineWidth = 1.5

            if (kind === "nvme") {
                // M.2 board with controller, NAND chips and edge connector.
                ctx.fillStyle = rgba(card, 1)
                ctx.strokeStyle = rgba(border, 1)
                roundRect(ctx, 6, 16, w - 12, 34, 4); ctx.fill(); ctx.stroke()
                ctx.fillStyle = rgba(accent, 0.22)
                ctx.fillRect(12, 21, 28, 24)
                ctx.fillStyle = rgba(accent, 0.85)
                ctx.fillRect(15, 25, 22, 4)
                ctx.fillStyle = rgba(border, 0.75)
                ctx.fillRect(48, 21, 22, 11)
                ctx.fillRect(74, 21, 22, 11)
                ctx.fillRect(48, 35, 22, 10)
                ctx.fillStyle = rgba(Theme.accentYellow, 0.9)
                for (var i = 0; i < 7; ++i)
                    ctx.fillRect(w - 46 + i * 5, 50, 3, 8)
                ctx.beginPath(); ctx.arc(10, 33, 3, 0, Math.PI * 2); ctx.strokeStyle = rgba(accent, 0.8); ctx.stroke()
            } else if (kind === "hdd") {
                // Platter, spindle and actuator arm.
                ctx.fillStyle = rgba(card, 1)
                ctx.strokeStyle = rgba(border, 1)
                roundRect(ctx, 8, 8, w - 16, h - 16, 7); ctx.fill(); ctx.stroke()
                ctx.beginPath(); ctx.arc(w * 0.46, h * 0.5, 21, 0, Math.PI * 2)
                ctx.strokeStyle = rgba(accent, 0.75); ctx.lineWidth = 3; ctx.stroke()
                ctx.beginPath(); ctx.arc(w * 0.46, h * 0.5, 13, 0, Math.PI * 2)
                ctx.strokeStyle = rgba(accent, 0.28); ctx.lineWidth = 1.5; ctx.stroke()
                ctx.beginPath(); ctx.arc(w * 0.46, h * 0.5, 4, 0, Math.PI * 2)
                ctx.fillStyle = rgba(accent, 0.9); ctx.fill()
                ctx.beginPath(); ctx.moveTo(w - 20, 14); ctx.lineTo(w * 0.62, h * 0.46)
                ctx.strokeStyle = rgba(Theme.textSub, 0.9); ctx.lineWidth = 3; ctx.stroke()
                ctx.beginPath(); ctx.arc(w - 20, 14, 4, 0, Math.PI * 2); ctx.fillStyle = rgba(Theme.textSub, 0.9); ctx.fill()
            } else if (kind === "usb") {
                // USB flash drive with metal connector.
                ctx.fillStyle = rgba(Theme.textSub, 0.55)
                ctx.strokeStyle = rgba(border, 1)
                roundRect(ctx, 4, 24, 22, 20, 3); ctx.fill(); ctx.stroke()
                ctx.fillStyle = rgba(card, 1)
                roundRect(ctx, 26, 18, w - 32, 32, 5); ctx.fill(); ctx.stroke()
                ctx.fillStyle = rgba(accent, 0.8)
                ctx.fillRect(36, 25, w - 52, 5)
                ctx.fillStyle = rgba(accent, 0.25)
                ctx.fillRect(36, 34, w - 65, 8)
                ctx.fillStyle = rgba(border, 0.9)
                ctx.fillRect(10, 30, 4, 2); ctx.fillRect(10, 36, 4, 2)
            } else {
                // 2.5" SATA SSD enclosure.
                ctx.fillStyle = rgba(card, 1)
                ctx.strokeStyle = rgba(border, 1)
                roundRect(ctx, 8, 14, w - 16, h - 28, 6); ctx.fill(); ctx.stroke()
                ctx.fillStyle = rgba(accent, 0.16)
                roundRect(ctx, 14, 20, w - 28, 12, 3); ctx.fill()
                ctx.fillStyle = rgba(accent, 0.85)
                ctx.fillRect(18, 24, Math.max(18, (w - 36) * 0.55), 4)
                ctx.fillStyle = rgba(border, 0.65)
                ctx.fillRect(18, 38, w - 44, 3)
                ctx.fillRect(18, 44, w - 60, 3)
            }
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
    }

    component KV: RowLayout {
        id: kv
        property string label: ""
        property string value: ""
        Layout.fillWidth: true
        spacing: 10
        Text {
            Layout.preferredWidth: 132
            text: kv.label
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
        }
        Text {
            Layout.fillWidth: true
            text: kv.value
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: 11
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
    }

    // ------------------------------------------------------------------ Empty / loading
    ColumnLayout {
        anchors.centerIn: parent
        visible: !StorageService.topologyReady || root.disks.length === 0
        spacing: 10
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰋊"
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 40
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: StorageService.topologyReady ? I18n.t("system.diskmanagertab.no_physical_drives_detected") : I18n.t("system.diskmanagertab.detecting_drives")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 13
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            visible: StorageService.topologyError.length > 0
            text: StorageService.topologyError
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
        }
    }

    // ------------------------------------------------------------------ Main content
    Flickable {
        id: flick
        anchors.fill: parent
        visible: root.disks.length > 0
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

            Text {
                text: I18n.t("system.diskmanagertab.physical_drives")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
                font.bold: true
                font.letterSpacing: 1.0
            }

            GridLayout {
                Layout.fillWidth: true
                columns: contentCol.width >= 640 ? 2 : 1
                columnSpacing: 10
                rowSpacing: 10

                Repeater {
                    model: root.disks
                    delegate: Rectangle {
                        id: diskCard
                        required property var modelData
                        readonly property bool selected: root.selectedName === modelData.name
                        readonly property var live: root.liveFor(modelData.name)
                        readonly property var smart: StorageService.smartData[modelData.name] || null

                        Layout.fillWidth: true
                        implicitHeight: 104
                        radius: Theme.radiusLg
                        color: Theme.glassCard
                        border.color: selected ? Theme.accent : Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                        border.width: selected ? 2 : 1
                        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 12

                            DiskArt {
                                Layout.preferredWidth: 104
                                Layout.preferredHeight: 68
                                kind: diskCard.modelData.kind
                                accentColor: diskCard.selected ? Theme.accent : Theme.accentSecondary
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Text {
                                        Layout.fillWidth: true
                                        text: diskCard.modelData.model || diskCard.modelData.name
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: root.kindLabel(diskCard.modelData.kind)
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        font.bold: true
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        text: diskCard.modelData.name
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                    }
                                    Text {
                                        text: root.fmtBytes(diskCard.modelData.size)
                                        color: Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                    }
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        visible: diskCard.live && diskCard.live.temperatureC !== null && diskCard.live.temperatureC !== undefined
                                        text: Math.round(diskCard.live ? diskCard.live.temperatureC : 0) + "°C"
                                        color: (diskCard.live && diskCard.live.temperatureC > 70) ? Theme.accentRed : Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                    }
                                    Text {
                                        visible: diskCard.modelData.mountedCount > 0
                                        text: diskCard.modelData.usedPercent !== null
                                              ? Math.round(diskCard.modelData.usedPercent) + "%" : "—"
                                        color: root.healthColor(100 - (diskCard.modelData.usedPercent || 0))
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                        font.bold: true
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 5
                                    radius: 2.5
                                    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                    Rectangle {
                                        height: parent.height
                                        radius: parent.radius
                                        width: parent.width * Math.max(0, Math.min(1, (diskCard.modelData.usedPercent || 0) / 100))
                                        color: (diskCard.modelData.usedPercent || 0) >= 90 ? Theme.accentRed : Theme.accent
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: diskCard.modelData.mountedCount > 0
                                          ? I18n.t("system.diskmanagertab.disk_usage_summary", {
                                                used: root.fmtBytes(diskCard.modelData.usedBytes),
                                                free: root.fmtBytes(diskCard.modelData.availBytes)
                                            })
                                          : I18n.t("system.diskmanagertab.no_mounted_file_systems")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.selectedName !== diskCard.modelData.name) {
                                    root.selectedName = diskCard.modelData.name
                                    root.selectedSegmentName = ""
                                }
                            }
                        }
                    }
                }
            }

            // ---------------------------------------------------------- Selected disk details
            Item {
                Layout.fillWidth: true
                implicitHeight: root.selectedDisk ? detailsCol.implicitHeight : 0
                visible: root.selectedDisk !== null

                ColumnLayout {
                    id: detailsCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: 10

                    // Capacity hero
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: capGrid.implicitHeight + 32
                        radius: Theme.radiusLg
                        color: Theme.glassCard
                        border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                        border.width: 1

                        GridLayout {
                            id: capGrid
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 16
                            columns: contentCol.width >= 620 ? 2 : 1
                            columnSpacing: 18
                            rowSpacing: 10

                            DiskArt {
                                Layout.preferredWidth: 190
                                Layout.preferredHeight: 112
                                Layout.alignment: Qt.AlignHCenter
                                kind: root.selectedDisk ? root.selectedDisk.kind : "ssd"
                                accentColor: root.selectedDisk && root.selectedDisk.usedPercent >= 90 ? Theme.accentRed : Theme.accent
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 5

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.selectedDisk ? (root.selectedDisk.model || root.selectedDisk.name) : ""
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 16
                                        font.weight: Font.Bold
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: root.selectedDisk ? root.kindLabel(root.selectedDisk.kind) : ""
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                        font.bold: true
                                    }
                                }
                                Text {
                                    text: root.selectedDisk ? root.selectedDisk.path + " · " + root.fmtBytes(root.selectedDisk.size) : ""
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 10
                                    radius: 5
                                    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                    Rectangle {
                                        height: parent.height
                                        radius: parent.radius
                                        width: parent.width * Math.max(0, Math.min(1, (root.selectedDisk ? (root.selectedDisk.usedPercent || 0) : 0) / 100))
                                        color: (root.selectedDisk && root.selectedDisk.usedPercent >= 90) ? Theme.accentRed : Theme.accent
                                        Behavior on width { NumberAnimation { duration: Theme.animFast } }
                                    }
                                }

                                Flow {
                                    Layout.fillWidth: true
                                    spacing: 14
                                    Text {
                                        visible: root.selectedDisk && root.selectedDisk.mountedCount > 0
                                        text: I18n.t("system.diskmanagertab.fs_used_value", {
                                            value: root.selectedDisk
                                                ? root.fmtBytes(root.selectedDisk.usedBytes) : "—"
                                        })
                                        color: Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                    }
                                    Text {
                                        visible: root.selectedDisk && root.selectedDisk.mountedCount > 0
                                        text: I18n.t("system.diskmanagertab.free_value", {
                                            value: root.selectedDisk
                                                ? root.fmtBytes(root.selectedDisk.availBytes) : "—"
                                        })
                                        color: Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                    }
                                    Text {
                                        visible: root.selectedDisk && root.selectedDisk.usedPercent !== null && root.selectedDisk.usedPercent !== undefined
                                        text: root.selectedDisk
                                              ? I18n.t("system.diskmanagertab.used_percent_value", {
                                                    value: Math.round(root.selectedDisk.usedPercent || 0)
                                                }) : ""
                                        color: Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                        font.bold: true
                                    }
                                }
                                Text {
                                    visible: root.selectedDisk && root.selectedDisk.mountedCount === 0
                                    text: I18n.t("system.diskmanagertab.file_systems_are_not_mounted_used_space_is_u")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                    wrapMode: Text.WordWrap
                                }
                            }
                        }
                    }

                    // Partition map + selected segment details
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: partCol.implicitHeight + 28
                        radius: Theme.radiusLg
                        color: Theme.glassCard
                        border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                        border.width: 1

                        ColumnLayout {
                            id: partCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                Text {
                                    text: I18n.t("system.diskmanagertab.partition_map")
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                    font.letterSpacing: 1.0
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: I18n.t("system.diskmanagertab.click_a_segment")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                height: 34
                                radius: Theme.radiusSm
                                color: Theme.glassBg
                                border.color: Theme.glassBorder
                                border.width: 1
                                clip: true

                                Row {
                                    id: segRow
                                    anchors.fill: parent
                                    anchors.margins: 3
                                    spacing: 2

                                    Repeater {
                                        model: root.selectedDisk ? root.selectedDisk.segments : []
                                        delegate: Rectangle {
                                            id: segRect
                                            required property var modelData
                                            required property int index
                                            readonly property string segKey: modelData.unallocated ? "free" : (modelData.name || "part")
                                            readonly property bool selected: root.selectedSegmentName === segKey
                                            width: Math.max(4, (modelData.size / Math.max(1, root.selectedDisk.size))
                                                       * (segRow.width - Math.max(0, (root.selectedDisk.segments.length - 1) * 2)))
                                            height: segRow.height
                                            radius: 4
                                            color: root.segColor(modelData, index)
                                            opacity: selected ? 1.0 : 0.72
                                            border.color: selected ? Theme.text : "transparent"
                                            border.width: selected ? 1 : 0

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.selectedSegmentName = segRect.segKey
                                            }
                                        }
                                    }
                                }
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 6
                                Repeater {
                                    model: root.selectedDisk ? root.selectedDisk.segments : []
                                    delegate: Rectangle {
                                        id: segChip
                                        required property var modelData
                                        required property int index
                                        readonly property string segKey: modelData.unallocated ? "free" : (modelData.name || "part")
                                        readonly property bool selected: root.selectedSegmentName === segKey
                                        implicitWidth: chipRow.implicitWidth + 18
                                        implicitHeight: 26
                                        radius: 13
                                        color: selected ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16) : Theme.glassBg
                                        border.color: selected ? Theme.accent : Theme.glassBorder
                                        border.width: 1

                                        RowLayout {
                                            id: chipRow
                                            anchors.centerIn: parent
                                            spacing: 6
                                            Rectangle {
                                                width: 7; height: 7; radius: 3.5
                                                color: root.segColor(segChip.modelData, segChip.index)
                                            }
                                            Text {
                                                text: segChip.modelData.unallocated ? I18n.t("system.diskmanagertab.free_space")
                                                      : (segChip.modelData.name + " · " + root.fmtBytes(segChip.modelData.size))
                                                color: Theme.textSub
                                                font.family: Theme.fontMono
                                                font.pixelSize: 9
                                            }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.selectedSegmentName = segChip.segKey
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                visible: root.selectedSegment !== null
                                implicitHeight: segCol.implicitHeight + 22
                                radius: Theme.radiusMd
                                color: Theme.glassBg
                                border.color: Theme.glassBorder
                                border.width: 1

                                ColumnLayout {
                                    id: segCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 12
                                    spacing: 5

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        Text {
                                            text: root.segTitle(root.selectedSegment)
                                            color: Theme.text
                                            font.family: Theme.fontMono
                                            font.pixelSize: 12
                                            font.bold: true
                                        }
                                        Rectangle {
                                            implicitWidth: purposeTxt.implicitWidth + 12
                                            implicitHeight: 18
                                            radius: 6
                                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                                            Text {
                                                id: purposeTxt
                                                anchors.centerIn: parent
                                                text: root.segPurpose(root.selectedSegment)
                                                color: Theme.accent
                                                font.family: Theme.fontMono
                                                font.pixelSize: 8
                                                font.bold: true
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                        Text {
                                            text: root.selectedSegment ? root.fmtBytes(root.selectedSegment.size) : ""
                                            color: Theme.text
                                            font.family: Theme.fontMono
                                            font.pixelSize: 11
                                            font.bold: true
                                        }
                                    }

                                    GridLayout {
                                        Layout.fillWidth: true
                                        columns: contentCol.width >= 620 ? 2 : 1
                                        columnSpacing: 16
                                        rowSpacing: 3

                                        KV {
                                            Layout.fillWidth: true
                                            label: I18n.t("system.diskmanagertab.path")
                                            value: root.selectedSegment && root.selectedSegment.path.length > 0
                                                   ? root.selectedSegment.path : "—"
                                        }
                                        KV {
                                            visible: root.selectedSegment && !root.selectedSegment.unallocated
                                            label: I18n.t("system.diskmanagertab.file_system")
                                            value: root.selectedSegment && root.selectedSegment.fstype.length > 0
                                                   ? root.selectedSegment.fstype : I18n.t("system.batterytab.unknown")
                                        }
                                        KV {
                                            visible: root.selectedSegment && !root.selectedSegment.unallocated
                                            label: I18n.t("system.diskmanagertab.mount_points")
                                            value: root.selectedSegment && root.selectedSegment.mountpoints.length > 0
                                                   ? root.selectedSegment.mountpoints.join(", ") : I18n.t("system.diskmanagertab.not_mounted")
                                        }
                                        KV {
                                            visible: root.selectedSegment && root.selectedSegment.usedBytes !== null && root.selectedSegment.usedBytes !== undefined
                                            label: I18n.t("system.diskmanagertab.used_2")
                                            value: root.selectedSegment
                                                   ? root.fmtBytes(root.selectedSegment.usedBytes) + " / "
                                                     + root.fmtBytes(root.selectedSegment.usedBytes + root.selectedSegment.availBytes)
                                                     + (root.selectedSegment.usedPercent !== null
                                                        ? " (" + Math.round(root.selectedSegment.usedPercent) + "%)" : "")
                                                   : "—"
                                        }
                                        KV {
                                            visible: root.selectedSegment && root.selectedSegment.availBytes !== null
                                            label: I18n.t("monitorpage.free")
                                            value: root.selectedSegment ? root.fmtBytes(root.selectedSegment.availBytes) : "—"
                                        }
                                        KV {
                                            visible: root.selectedSegment && !root.selectedSegment.unallocated
                                                     && root.selectedSegment.uuid.length > 0
                                            label: "UUID"
                                            value: root.selectedSegment ? root.selectedSegment.uuid : ""
                                        }
                                        KV {
                                            visible: root.selectedSegment && !root.selectedSegment.unallocated
                                                     && (root.selectedSegment.partType.length > 0 || root.selectedSegment.partLabel.length > 0)
                                            label: I18n.t("system.diskmanagertab.type_label")
                                            value: root.selectedSegment
                                                   ? ([root.selectedSegment.partType, root.selectedSegment.partLabel]
                                                      .filter(function(x) { return x && x.length > 0 }).join(" · ") || "—")
                                                   : ""
                                        }
                                        KV {
                                            visible: root.selectedSegment && !root.selectedSegment.unallocated
                                                     && root.selectedSegment.partFlags.length > 0
                                            label: I18n.t("system.diskmanagertab.flags")
                                            value: root.selectedSegment ? root.selectedSegment.partFlags : ""
                                        }
                                        KV {
                                            visible: root.selectedSegment && root.selectedSegment.chain
                                                     && root.selectedSegment.chain.length > 0
                                            label: I18n.t("system.diskmanagertab.nested_levels")
                                            value: root.selectedSegment
                                                   ? root.selectedSegment.chain.map(function(x) {
                                                         return x.type + " " + x.name + (x.fstype ? " (" + x.fstype + ")" : "")
                                                     }).join(" → ")
                                                   : ""
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Hardware + SMART
                    GridLayout {
                        Layout.fillWidth: true
                        columns: contentCol.width >= 680 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignTop
                            implicitHeight: hwCol.implicitHeight + 28
                            radius: Theme.radiusLg
                            color: Theme.glassCard
                            border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                            border.width: 1

                            ColumnLayout {
                                id: hwCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 14
                                spacing: 5

                                Text {
                                    text: I18n.t("system.diskmanagertab.hardware_info")
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                    font.letterSpacing: 1.0
                                }
                                KV { label: I18n.t("system.cpumanagertab.manufacturer"); value: root.selectedDisk && root.selectedDisk.vendor.length > 0 ? root.selectedDisk.vendor : I18n.t("system.batterytab.unknown") }
                                KV { label: I18n.t("system.cpumanagertab.model"); value: root.selectedDisk ? (root.selectedDisk.model || I18n.t("system.batterytab.unknown")) : "" }
                                KV { label: I18n.t("system.diskmanagertab.type"); value: root.selectedDisk ? root.kindLabel(root.selectedDisk.kind) : "" }
                                KV { label: I18n.t("system.diskmanagertab.interface"); value: root.selectedDisk ? root.ifaceLabel(root.selectedDisk) : "" }
                                KV { label: I18n.t("system.diskmanagertab.total_capacity"); value: root.selectedDisk ? root.fmtBytes(root.selectedDisk.size) : "" }
                                KV {
                                    visible: root.selectedDisk && root.selectedDisk.sectorSize !== null && root.selectedDisk.sectorSize !== undefined
                                    label: I18n.t("system.diskmanagertab.sector_size")
                                    value: root.selectedDisk && root.selectedDisk.sectorSize ? root.selectedDisk.sectorSize + " B" : "—"
                                }
                                KV {
                                    visible: root.selectedDisk && root.selectedDisk.interfaceSpeed
                                             && root.selectedDisk.interfaceSpeed.length > 0
                                    label: I18n.t("system.diskmanagertab.interface_speed")
                                    value: root.selectedDisk ? root.selectedDisk.interfaceSpeed : ""
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        Layout.preferredWidth: 132
                                        text: I18n.t("system.diskmanagertab.serial_number")
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 11
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.selectedDisk && root.selectedDisk.serial.length > 0
                                              ? (root.revealSerial ? root.selectedDisk.serial
                                                 : "•••••••• " + root.selectedDisk.serial.slice(-4))
                                              : I18n.t("system.batterytab.unknown")
                                        color: Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                    }
                                    Rectangle {
                                        visible: root.selectedDisk && root.selectedDisk.serial.length > 0
                                        implicitWidth: revealTxt.implicitWidth + 16
                                        implicitHeight: 24
                                        radius: 6
                                        color: revealMa.containsMouse ? Theme.glassCardHover : Theme.glassBg
                                        border.color: Theme.glassBorder
                                        border.width: 1
                                        Text {
                                            id: revealTxt
                                            anchors.centerIn: parent
                                            text: root.revealSerial ? I18n.t("system.diskmanagertab.hide") : I18n.t("system.diskmanagertab.show")
                                            color: Theme.accent
                                            font.family: Theme.fontUi
                                            font.weight: Theme.fontWeightRegular
                                            font.pixelSize: 10
                                        }
                                        MouseArea {
                                            id: revealMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.revealSerial = !root.revealSerial
                                        }
                                    }
                                }
                                KV { label: I18n.t("system.diskmanagertab.partition_table"); value: root.selectedDisk && root.selectedDisk.ptType.length > 0 ? root.selectedDisk.ptType.toUpperCase() : I18n.t("system.diskmanagertab.unknown") }
                            }
                        }

                        Rectangle {
                            id: smartCard
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignTop
                            implicitHeight: smartCol.implicitHeight + 28
                            radius: Theme.radiusLg
                            color: Theme.glassCard
                            border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                            border.width: 1

                            readonly property var smart: root.selectedDisk
                                ? (StorageService.smartData[root.selectedDisk.name] || null) : null
                            readonly property bool loading: root.selectedDisk
                                ? StorageService.isSmartLoading(root.selectedDisk.name) : false

                            ColumnLayout {
                                id: smartCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 14
                                spacing: 5

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        Layout.fillWidth: true
                                        text: "SMART"
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        font.bold: true
                                        font.letterSpacing: 1.0
                                    }
                                    Rectangle {
                                        implicitWidth: smartBtnTxt.implicitWidth + 18
                                        implicitHeight: 24
                                        radius: 6
                                        color: smartMa.containsMouse ? Theme.glassCardHover : Theme.glassBg
                                        border.color: Theme.glassBorder
                                        border.width: 1
                                        opacity: smartMa.enabled ? 1 : 0.5
                                        Text {
                                            id: smartBtnTxt
                                            anchors.centerIn: parent
                                            text: smartCard.loading ? I18n.t("system.diskmanagertab.reading") : I18n.t("system.diskmanagertab.refresh_smart")
                                            color: Theme.accent
                                            font.family: Theme.fontUi
                                            font.weight: Theme.fontWeightRegular
                                            font.pixelSize: 10
                                        }
                                        MouseArea {
                                            id: smartMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: root.selectedDisk !== null
                                                     && !smartCard.loading
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: StorageService.requestSmart(root.selectedDisk.name, true)
                                        }
                                    }
                                }

                                Text {
                                    visible: !smartCard.smart && !smartCard.loading
                                    text: I18n.t("system.diskmanagertab.press_refresh_smart_to_read_diagnostics_read")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                    wrapMode: Text.WordWrap
                                    Layout.fillWidth: true
                                }
                                Text {
                                    visible: smartCard.loading
                                    text: I18n.t("system.diskmanagertab.reading_smart")
                                    color: Theme.textSub
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 11
                                }
                                Text {
                                    visible: smartCard.smart !== null
                                             && smartCard.smart.available !== true
                                    Layout.fillWidth: true
                                    text: {
                                        var _lang = I18n.language
                                        var reason = smartCard.smart
                                            ? StorageService.smartReason(smartCard.smart) : ""
                                        return reason !== ""
                                            ? reason
                                            : I18n.t("system.diskmanagertab.smart_unavailable")
                                    }
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                    wrapMode: Text.WordWrap
                                }

                                ColumnLayout {
                                    visible: smartCard.smart !== null
                                             && smartCard.smart.available === true
                                    Layout.fillWidth: true
                                    spacing: 5

                                    KV {
                                        label: I18n.t("system.diskmanagertab.protocol")
                                        value: smartCard.smart && smartCard.smart.protocol
                                               ? smartCard.smart.protocol : "—"
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.healthPassed !== null
                                        label: I18n.t("system.diskmanagertab.health")
                                        value: smartCard.smart && smartCard.smart.healthPassed === true
                                               ? I18n.t("system.diskmanagertab.smart_health_passed")
                                               : I18n.t("system.diskmanagertab.smart_health_failed")
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.criticalWarning !== null
                                        label: I18n.t("system.diskmanagertab.smart_critical_warning")
                                        value: smartCard.smart ? String(smartCard.smart.criticalWarning) : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.availableSpare !== null
                                        label: I18n.t("system.diskmanagertab.smart_available_spare")
                                        value: smartCard.smart ? smartCard.smart.availableSpare + "%" : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.percentageUsed !== null
                                        label: I18n.t("system.diskmanagertab.smart_percentage_used")
                                        value: smartCard.smart ? smartCard.smart.percentageUsed + "%" : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.dataUnitsReadTB !== null
                                        label: I18n.t("system.diskmanagertab.smart_data_units_read")
                                        value: smartCard.smart
                                               ? Number(smartCard.smart.dataUnitsReadTB).toFixed(2)
                                                 + " TB (" + smartCard.smart.dataUnitsRead + ")" : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.dataUnitsWrittenTB !== null
                                        label: I18n.t("system.diskmanagertab.smart_data_units_written")
                                        value: smartCard.smart
                                               ? Number(smartCard.smart.dataUnitsWrittenTB).toFixed(2)
                                                 + " TB (" + smartCard.smart.dataUnitsWritten + ")" : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.powerOnHours !== null
                                        label: I18n.t("system.diskmanagertab.smart_power_on_hours")
                                        value: smartCard.smart ? String(smartCard.smart.powerOnHours) : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.unsafeShutdowns !== null
                                        label: I18n.t("system.diskmanagertab.smart_unsafe_shutdowns")
                                        value: smartCard.smart ? String(smartCard.smart.unsafeShutdowns) : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.reallocatedSectors !== null
                                        label: I18n.t("system.diskmanagertab.smart_reallocated_sectors")
                                        value: smartCard.smart ? String(smartCard.smart.reallocatedSectors) : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.wearRemaining !== null
                                        label: I18n.t("system.diskmanagertab.remaining_life")
                                        value: smartCard.smart ? smartCard.smart.wearRemaining + "%" : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.mediaErrors !== null
                                        label: I18n.t("system.diskmanagertab.media_errors")
                                        value: smartCard.smart ? String(smartCard.smart.mediaErrors) : ""
                                    }
                                    KV {
                                        visible: smartCard.smart && smartCard.smart.temperatureC !== null
                                        label: I18n.t("settings.systemmonitorpage.temperature")
                                        value: smartCard.smart ? smartCard.smart.temperatureC + " °C" : ""
                                    }
                                    Text {
                                        visible: smartCard.smart && smartCard.smart.protocol === "NVMe"
                                        Layout.fillWidth: true
                                        text: I18n.t("system.diskmanagertab.data_units_original_nvme_units_tb_is_an_appr")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 9
                                        wrapMode: Text.WordWrap
                                    }
                                    Text {
                                        visible: smartCard.smart && smartCard.smart.protocol !== "NVMe"
                                        Layout.fillWidth: true
                                        text: I18n.t("system.diskmanagertab.sata_attributes_depend_on_the_manufacturer_o")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 9
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }
                    }

                    // Performance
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
                            spacing: 7

                            RowLayout {
                                Layout.fillWidth: true
                                Text {
                                    text: I18n.t("system.diskmanagertab.real_time_speed")
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                    font.letterSpacing: 1.0
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: I18n.t("system.diskmanagertab.1_hz_open_tab_only")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                }
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 16
                                Text {
                                    text: I18n.t("system.diskmanagertab.read_value", {
                                        speed: root.fmtSpeed(root.live ? root.live.readBps : 0)
                                    })
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                                Text {
                                    text: I18n.t("system.diskmanagertab.write_value", {
                                        speed: root.fmtSpeed(root.live ? root.live.writeBps : 0)
                                    })
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                                Text {
                                    text: "IOPS " + Math.round(root.live ? root.live.readIops : 0)
                                          + " / " + Math.round(root.live ? root.live.writeIops : 0)
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                                Text {
                                    text: I18n.t("system.diskmanagertab.activity_value", {
                                        value: Math.round(root.live ? root.live.busyPct : 0)
                                    })
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                                Text {
                                    text: I18n.t("system.diskmanagertab.queue_value", {
                                        value: root.live && root.live.inFlight !== undefined
                                            && root.live.inFlight !== null
                                            ? String(root.live.inFlight)
                                            : I18n.t("system.batterytab.unknown")
                                    })
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: contentCol.width >= 560 ? 2 : 1
                                columnSpacing: 16
                                rowSpacing: 4

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    Text {
                                        text: I18n.t("system.diskmanagertab.read_2")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 10
                                    }
                                    Sparkline {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 54
                                        values: root.history[root.selectedName] ? root.history[root.selectedName].read : []
                                        autoScale: true
                                        minMax: 1048576
                                        lineColor: Theme.accent
                                        fillColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                        available: true
                                    }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    Text {
                                        text: I18n.t("system.diskmanagertab.write_2")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 10
                                    }
                                    Sparkline {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 54
                                        values: root.history[root.selectedName] ? root.history[root.selectedName].write : []
                                        autoScale: true
                                        minMax: 1048576
                                        lineColor: Theme.accentGreen
                                        fillColor: Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.14)
                                        available: true
                                    }
                                }
                            }
                        }
                    }

                    // Virtual / auxiliary devices (zram etc.)
                    Text {
                        visible: SystemMonitor.auxDisks && SystemMonitor.auxDisks.length > 0
                        text: I18n.t("system.diskmanagertab.virtual_auxiliary_devices")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                        font.letterSpacing: 1.0
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 8
                        visible: SystemMonitor.auxDisks && SystemMonitor.auxDisks.length > 0
                        Repeater {
                            model: SystemMonitor.auxDisks || []
                            delegate: Rectangle {
                                required property var modelData
                                implicitWidth: auxTxt.implicitWidth + 18
                                implicitHeight: 26
                                radius: 13
                                color: Theme.glassBg
                                border.color: Theme.glassBorder
                                border.width: 1
                                Text {
                                    id: auxTxt
                                    anchors.centerIn: parent
                                    text: modelData.name + " · " + root.kindLabel(modelData.kind)
                                          + " · " + root.fmtBytes(modelData.bytes)
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                }
                            }
                        }
                    }

                    Item { implicitHeight: 4 }
                }
            }
        }
    }
}
