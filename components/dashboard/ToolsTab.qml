import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "../settings"

// ============================================================================
// ToolsTab — 5th tab of DashboardMenu (Night Light, external DDC/CI displays,
// and extensible quick tools).
// ============================================================================
Item {
    id: root
    property bool active: false
    property bool vpnExpanded: false
    signal requestClosePanel()

    onActiveChanged: {
        if (active)
            VpnService.refresh(true)
    }

    readonly property var nlCfg: Config.settings && Config.settings.NightLight ? Config.settings.NightLight : ({})
    readonly property bool nlEnabled: CtrlService.nightLightEnabled
    readonly property int nlTemp: Number(nlCfg.temperature || CtrlService.nightLightTemperature || 4500)
    readonly property bool nlSchedule: nlCfg.scheduleEnabled === true
    readonly property bool nlPauseFs: nlCfg.pauseOnFullscreen !== false

    function applyNightLight(patch) {
        if (patch.enabled !== undefined) Config.setProp("NightLight.enabled", patch.enabled)
        if (patch.temperature !== undefined) Config.setProp("NightLight.temperature", patch.temperature)
        if (patch.scheduleEnabled !== undefined) Config.setProp("NightLight.scheduleEnabled", patch.scheduleEnabled)
        if (patch.pauseOnFullscreen !== undefined) Config.setProp("NightLight.pauseOnFullscreen", patch.pauseOnFullscreen)
        CtrlService.nightLightSet(patch)
    }

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: col.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: col
            width: flick.width
            spacing: 8

            // ---------------- Night Light Card ----------------
            Card {
                Layout.fillWidth: true
                implicitHeight: nlCol.implicitHeight + 20
                radius: Theme.radiusLg

                ColumnLayout {
                    id: nlCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    // Header row: icon + title/status + master switch
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 10
                            color: root.nlEnabled
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : Theme.bgSurface
                            border.color: root.nlEnabled ? Theme.accent : Theme.glassBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "󰖔"
                                color: root.nlEnabled ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 1

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("dashboardmenu.night_light")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: CtrlService.nightLightBlocked
                                    ? I18n.t("settings.monitorspage.night_light_blocked")
                                    : (root.nlEnabled
                                        ? (root.nlTemp + "K")
                                        : I18n.t("dashboardmenu.tools_nl_off_status"))
                                color: CtrlService.nightLightBlocked
                                    ? Theme.accentRed
                                    : (root.nlEnabled ? Theme.accent : Theme.textMuted)
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        SolarSwitch {
                            checked: root.nlEnabled
                            onToggled: root.applyNightLight({ enabled: !root.nlEnabled })
                        }
                    }

                    // Temperature slider (changing temp while OFF saves value without activating CTM)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        StyledSlider {
                            Layout.fillWidth: true
                            from: 2000
                            to: 6500
                            stepSize: 100
                            value: root.nlTemp
                            onMoved: root.applyNightLight({ temperature: Math.round(value) })
                        }

                        Text {
                            text: root.nlTemp + "K"
                            color: root.nlEnabled ? Theme.text : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.bold: true
                            Layout.preferredWidth: 44
                            horizontalAlignment: Text.AlignRight
                        }
                    }

                    // Quick temperature preset chips
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [3400, 4200, 5000, 6500]
                            delegate: Rectangle {
                                required property int modelData
                                readonly property bool selected: root.nlTemp === modelData
                                Layout.fillWidth: true
                                height: 24
                                radius: 7
                                color: selected
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                    : Theme.bgSurface
                                border.width: 1
                                border.color: selected ? Theme.accent : Theme.glassBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: parent.modelData + "K"
                                    color: parent.selected ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: parent.selected
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.applyNightLight({ temperature: parent.modelData })
                                }
                            }
                        }
                    }

                    // Compact Schedule + Pause on fullscreen toggles
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("dashboardmenu.tools_schedule_short")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                            SolarSwitch {
                                checked: root.nlSchedule
                                onToggled: root.applyNightLight({ scheduleEnabled: !root.nlSchedule })
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("dashboardmenu.tools_pause_fs_short")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                            SolarSwitch {
                                checked: root.nlPauseFs
                                onToggled: root.applyNightLight({ pauseOnFullscreen: !root.nlPauseFs })
                            }
                        }
                    }
                }
            }

            // ---------------- Keystroke Visualizer (Screenkey) ----------------
            Card {
                Layout.fillWidth: true
                implicitHeight: ksCol.implicitHeight + 20
                radius: Theme.radiusLg

                ColumnLayout {
                    id: ksCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 10
                            color: Config.keystrokeEnabled
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : Theme.bgSurface
                            border.color: Config.keystrokeEnabled ? Theme.accent : Theme.glassBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "󰌌"
                                color: Config.keystrokeEnabled ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 1

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("keystroke.title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: Config.keystrokeEnabled
                                    ? I18n.t("keystroke.status_on")
                                    : I18n.t("keystroke.status_off")
                                color: Config.keystrokeEnabled ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        SolarSwitch {
                            checked: Config.keystrokeEnabled
                            onToggled: Config.setProp("Keystroke.enabled", !Config.keystrokeEnabled)
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("keystroke.shortcuts_only_short")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                            SolarSwitch {
                                checked: Config.keystrokeShortcutsOnly
                                onToggled: Config.setProp("Keystroke.shortcutsOnly", !Config.keystrokeShortcutsOnly)
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("keystroke.auto_record_short")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                            SolarSwitch {
                                checked: Config.keystrokeAutoOnRecord
                                onToggled: Config.setProp("Keystroke.autoOnRecord", !Config.keystrokeAutoOnRecord)
                            }
                        }
                    }
                }
            }

            // ---------------- FastMagnifier (GPU Zoom & Pixel Loupe) ----------------
            Card {
                Layout.fillWidth: true
                implicitHeight: magCol.implicitHeight + 20
                radius: Theme.radiusLg

                ColumnLayout {
                    id: magCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 10
                            color: (MagnifierService.zoomFactor > 1.01 || MagnifierService.loupeOpen)
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : Theme.bgSurface
                            border.color: (MagnifierService.zoomFactor > 1.01 || MagnifierService.loupeOpen)
                                ? Theme.accent : Theme.glassBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "󰍉"
                                color: (MagnifierService.zoomFactor > 1.01 || MagnifierService.loupeOpen)
                                    ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 1

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("magnifier.title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: CompositorService.hasCapability("cursorZoom")
                                text: I18n.t("magnifier.zoom_status", {
                                    zoom: MagnifierService.zoomFactor.toFixed(MagnifierService.zoomFactor % 1 === 0 ? 1 : 2) + "×"
                                })
                                color: MagnifierService.zoomFactor > 1.01 ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: CompositorService.hasCapability("cursorZoom")
                                ? [
                                    { id: "out",   label: "−" },
                                    { id: "reset", label: "1.0×" },
                                    { id: "in",    label: "+" }
                                ]
                                : []

                            delegate: Rectangle {
                                id: zBtn
                                required property var modelData
                                Layout.preferredWidth: modelData.id === "reset" ? 48 : 34
                                height: 26
                                radius: 7
                                color: zBtnMa.containsMouse
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                    : Theme.bgSurface
                                border.width: 1
                                border.color: zBtnMa.containsMouse ? Theme.accent : Theme.glassBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: zBtn.modelData.label
                                    color: zBtnMa.containsMouse ? Theme.accent : Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                MouseArea {
                                    id: zBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (zBtn.modelData.id === "in") MagnifierService.zoomIn()
                                        else if (zBtn.modelData.id === "out") MagnifierService.zoomOut()
                                        else MagnifierService.reset()
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 26
                            radius: 7
                            color: MagnifierService.loupeOpen
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : (loupeBtnMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface)
                            border.width: 1
                            border.color: (MagnifierService.loupeOpen || loupeBtnMa.containsMouse)
                                ? Theme.accent : Theme.glassBorder

                            Text {
                                anchors.centerIn: parent
                                text: I18n.t("magnifier.loupe_button")
                                color: MagnifierService.loupeOpen ? Theme.accent : Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: loupeBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (MagnifierService.loupeOpen) {
                                        MagnifierService.closeLoupe()
                                    } else {
                                        root.requestClosePanel()
                                        MagnifierService.openLoupeDeferred(120)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ---------------- VPN (WireGuard / OpenVPN / Tailscale) ----------------
            Card {
                Layout.fillWidth: true
                implicitHeight: vpnCol.implicitHeight + 20
                radius: Theme.radiusLg

                ColumnLayout {
                    id: vpnCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 10
                            color: VpnService.anyActive
                                ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.22)
                                : Theme.bgSurface
                            border.color: VpnService.anyActive ? Theme.accentGreen : Theme.glassBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: VpnService.anyActive ? "󰒃" : "󰦞"
                                color: VpnService.anyActive ? Theme.accentGreen : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 1

                            Text {
                                Layout.fillWidth: true
                                text: "VPN"
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: VpnService.anyActive
                                    ? VpnService.activeLabel
                                    : (VpnService.profiles.length > 0 || VpnService.tailscaleAvailable
                                        ? I18n.t("vpn.profiles_count", { count: VpnService.profiles.length + (VpnService.tailscaleAvailable ? 1 : 0) })
                                        : I18n.t("vpn.no_profiles"))
                                color: VpnService.anyActive ? Theme.accentGreen : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 7
                            color: vpnExpMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                            border.width: 1
                            border.color: root.vpnExpanded ? Theme.accent : Theme.softBorder

                            Text {
                                anchors.centerIn: parent
                                text: root.vpnExpanded ? "󰅀" : "󰅂"
                                color: root.vpnExpanded ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: vpnExpMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.vpnExpanded = !root.vpnExpanded
                                    if (root.vpnExpanded)
                                        VpnService.refresh(true)
                                }
                            }
                        }
                    }

                    // Розгорнутий список профілів (WG / OVPN / Tailscale)
                    ColumnLayout {
                        visible: root.vpnExpanded
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            Layout.fillWidth: true
                            height: 1
                            color: Theme.softBorder
                            opacity: 0.5
                        }

                        Repeater {
                            model: VpnService.profiles
                            delegate: RowLayout {
                                id: vpnRow
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 6

                                Rectangle {
                                    implicitWidth: 34
                                    implicitHeight: 18
                                    radius: 4
                                    color: vpnRow.modelData.active
                                        ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.20)
                                        : Theme.bgSurface
                                    border.width: 1
                                    border.color: vpnRow.modelData.active ? Theme.accentGreen : Theme.softBorder
                                    Text {
                                        anchors.centerIn: parent
                                        text: String(vpnRow.modelData.type || "VPN")
                                        color: vpnRow.modelData.active ? Theme.accentGreen : Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 8
                                        font.bold: true
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: String(vpnRow.modelData.name || "")
                                    color: vpnRow.modelData.active ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }

                                SolarSwitch {
                                    checked: vpnRow.modelData.active === true
                                    enabled: !VpnService.busy
                                    onToggled: VpnService.toggleConnection(vpnRow.modelData.uuid)
                                }
                            }
                        }

                        // Tailscale (показується лише якщо встановлено)
                        RowLayout {
                            visible: VpnService.tailscaleAvailable
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                implicitWidth: 34
                                implicitHeight: 18
                                radius: 4
                                color: VpnService.tailscaleConnected
                                    ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.20)
                                    : Theme.bgSurface
                                border.width: 1
                                border.color: VpnService.tailscaleConnected ? Theme.accentGreen : Theme.softBorder
                                Text {
                                    anchors.centerIn: parent
                                    text: "TS"
                                    color: VpnService.tailscaleConnected ? Theme.accentGreen : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 8
                                    font.bold: true
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: VpnService.tailscaleIp !== ""
                                    ? ("Tailscale · " + VpnService.tailscaleIp)
                                    : "Tailscale"
                                color: VpnService.tailscaleConnected ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }

                            SolarSwitch {
                                checked: VpnService.tailscaleConnected
                                enabled: !VpnService.busy
                                onToggled: VpnService.toggleTailscale()
                            }
                        }

                        Text {
                            visible: VpnService.tailscaleHint !== ""
                            Layout.fillWidth: true
                            text: VpnService.tailscaleHint
                            color: Theme.accentYellow
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            wrapMode: Text.Wrap
                        }

                        Text {
                            visible: VpnService.profiles.length === 0 && !VpnService.tailscaleAvailable
                            Layout.fillWidth: true
                            text: I18n.t("vpn.empty_hint")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }

            // ---------------- Eco Mode Auto-Trigger ----------------
            Card {
                Layout.fillWidth: true
                implicitHeight: ecoCol.implicitHeight + 20
                radius: Theme.radiusLg

                ColumnLayout {
                    id: ecoCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 10
                            color: EcoModeService.ecoActive
                                ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.22)
                                : Theme.bgSurface
                            border.color: EcoModeService.ecoActive ? Theme.accentGreen : Theme.glassBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "󰌪"
                                color: EcoModeService.ecoActive ? Theme.accentGreen : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 1

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("eco.title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: EcoModeService.ecoActive
                                    ? I18n.t("eco.status_on")
                                    : I18n.t("eco.status_off", { threshold: Config.powerEcoThreshold })
                                color: EcoModeService.ecoActive ? Theme.accentGreen : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        SolarSwitch {
                            checked: EcoModeService.ecoActive
                            onToggled: EcoModeService.toggle()
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("eco.auto_label")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }

                        Row {
                            spacing: 4
                            Rectangle {
                                width: 22; height: 22; radius: 6
                                color: ecoMinusMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                                border.width: 1; border.color: Theme.softBorder
                                Text { anchors.centerIn: parent; text: "−"; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: 11 }
                                MouseArea {
                                    id: ecoMinusMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Power.ecoThreshold", Math.max(10, Config.powerEcoThreshold - 5))
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Config.powerEcoThreshold + "%"
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.bold: true
                                width: 32
                                horizontalAlignment: Text.AlignHCenter
                            }
                            Rectangle {
                                width: 22; height: 22; radius: 6
                                color: ecoPlusMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                                border.width: 1; border.color: Theme.softBorder
                                Text { anchors.centerIn: parent; text: "+"; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: 11 }
                                MouseArea {
                                    id: ecoPlusMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Power.ecoThreshold", Math.min(40, Config.powerEcoThreshold + 5))
                                }
                            }
                        }

                        SolarSwitch {
                            checked: Config.powerEcoAutoEnabled
                            onToggled: Config.setProp("Power.ecoAutoEnabled", !Config.powerEcoAutoEnabled)
                        }
                    }
                }
            }

            // ---------------- External DDC/CI Monitors (only when detected) ----------------
            Card {
                visible: CtrlService.externalDisplays.length > 0
                Layout.fillWidth: true
                implicitHeight: ddcCol.implicitHeight + 20
                radius: Theme.radiusLg

                ColumnLayout {
                    id: ddcCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    Text {
                        text: I18n.t("settings.monitorspage.ddc_title")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        font.bold: true
                    }

                    Repeater {
                        model: CtrlService.externalDisplays
                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                text: String(modelData.name || modelData.id || "DDC")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                Layout.preferredWidth: 100
                                elide: Text.ElideRight
                            }
                            StyledSlider {
                                Layout.fillWidth: true
                                from: 0
                                to: 100
                                stepSize: 1
                                value: Number(modelData.percent || 50)
                                onMoved: CtrlService.setExternalBrightness(modelData.bus, Math.round(value))
                            }
                            Text {
                                text: Math.round(Number(modelData.percent || 0)) + "%"
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                Layout.preferredWidth: 34
                                horizontalAlignment: Text.AlignRight
                            }
                        }
                    }
                }
            }
        }
    }
}
