import QtQuick
import QtQuick.Layouts
import ".."
import "../.."

Item {
    id: root

    property string instanceId: ""
    property var settings: ({})
    property bool previewMode: false
    signal settingChanged(string key, var value)

    Component.onCompleted: if (!root.previewMode) BatteryService.acquire()
    Component.onDestruction: if (!root.previewMode) BatteryService.release()

    function batteryIcon(pct, charging) {
        if (charging) return "󰂄"
        if (pct >= 90) return "󰁹"
        if (pct >= 70) return "󰂁"
        if (pct >= 50) return "󰁿"
        if (pct >= 30) return "󰁽"
        if (pct >= 10) return "󰁻"
        return "󰂃"
    }

    function statusText(status) {
        if (status === "Charging") return I18n.t("system.batterytab.charging")
        if (status === "Discharging") return I18n.t("system.batterytab.discharging")
        if (status === "Full") return I18n.t("widgets.widgets.batterywidget.fully_charged")
        if (status === "Not charging") return I18n.t("widgets.widgets.batterywidget.not_charging")
        return status || I18n.t("system.batterytab.unknown")
    }

    function durationText(hours) {
        if (hours === null || hours === undefined || !isFinite(hours) || hours <= 0)
            return ""
        var totalMin = Math.round(hours * 60)
        if (totalMin < 1)
            return ""
        var h = Math.floor(totalMin / 60)
        var m = totalMin % 60
        if (h <= 0)
            return I18n.t("system.batteryparsers.duration_min", { minutes: m })
        return I18n.t("system.batteryparsers.duration_hm", {
            hours: h,
            minutes: (m < 10 ? "0" : "") + m
        })
    }

    function batteryColor(pct, charging) {
        if (charging) return Theme.accentGreen
        if (pct <= 15) return Theme.accentRed
        if (pct <= 30) return Theme.accentYellow
        return Theme.accentGreen
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Text {
                text: BatteryService.hasBattery
                    ? root.batteryIcon(BatteryService.percentage, BatteryService.status === "Charging")
                    : "󰚥"
                color: BatteryService.hasBattery
                    ? root.batteryColor(BatteryService.percentage, BatteryService.status === "Charging")
                    : Theme.accentSapphire
                font.family: Theme.fontMono
                font.pixelSize: 28
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Text {
                    text: BatteryService.hasBattery ? I18n.t("system.batterytab.battery") : I18n.t("system.gpumanagertab.power_2")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 14
                    font.bold: true
                }
                Text {
                    text: BatteryService.hasBattery
                        ? root.statusText(BatteryService.status)
                        : I18n.t("widgets.widgets.batterywidget.ac_power")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 10
                }
            }
        }

        // Battery percentage (if available)
        ColumnLayout {
            visible: BatteryService.hasBattery
            Layout.fillWidth: true
            spacing: 8

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: BatteryService.percentage + "%"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Math.max(28, Math.min(52, root.height * 0.25))
                font.bold: true
            }

            // Progress bar
            Rectangle {
                Layout.fillWidth: true
                height: 10
                radius: 5
                color: Theme.bgSurface

                Rectangle {
                    width: Math.max(0, Math.min(1, BatteryService.percentage / 100)) * parent.width
                    height: parent.height
                    radius: parent.radius
                    color: root.batteryColor(BatteryService.percentage, BatteryService.status === "Charging")

                    Behavior on width {
                        NumberAnimation { duration: 600; easing.type: Easing.OutCubic }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.glassBorder
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 12
            rowSpacing: 5

            // Power
            Text {
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                visible: BatteryService.hasBattery && BatteryService.powerWatts > 0
                text: I18n.t("widgets.widgets.batterywidget.power"); color: Theme.textMuted; font.pixelSize: 11
            }
            Text {
                visible: BatteryService.hasBattery && BatteryService.powerWatts > 0
                text: BatteryService.powerWatts.toFixed(1) + " W"
                color: Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 11
                Layout.fillWidth: true
            }

            // Time remaining
            Text {
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                visible: BatteryService.hasBattery && BatteryService.timeRemainingHours > 0
                text: BatteryService.status === "Charging" ? I18n.t("widgets.widgets.batterywidget.until_full") : I18n.t("widgets.widgets.batterywidget.remaining")
                color: Theme.textMuted; font.pixelSize: 11
            }
            Text {
                visible: BatteryService.hasBattery && BatteryService.timeRemainingHours > 0
                text: root.durationText(BatteryService.timeRemainingHours)
                color: Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 11
                Layout.fillWidth: true
            }

            // AC
            Text { text: I18n.t("widgets.widgets.batterywidget.network"); color: Theme.textMuted; font.pixelSize: 11 }
            Text {
                text: BatteryService.acOnline ? I18n.t("widgets.widgets.batterywidget.connected") : I18n.t("widgets.widgets.batterywidget.disconnected")
                color: BatteryService.acOnline ? Theme.accentGreen : Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 11
                Layout.fillWidth: true
            }
        }

        // No battery message
        ColumnLayout {
            visible: !BatteryService.hasBattery
            Layout.fillWidth: true
            spacing: 6

            Item { Layout.fillHeight: true }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "󰚥"
                color: Theme.accentSapphire
                font.family: Theme.fontMono
                font.pixelSize: 48
            }
            Text {
                Layout.fillWidth: true
                text: I18n.t("widgets.widgets.batterywidget.ac_power_2")
                color: Theme.textSub
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 14
                horizontalAlignment: Text.AlignHCenter
            }
        }

        Item { Layout.fillHeight: true }
    }
}
