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
