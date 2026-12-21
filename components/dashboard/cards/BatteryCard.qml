import QtQuick 2.15
import QtQuick.Layouts 1.15
import "../.."
import "../../widgets"

Item {
    id: root

    property string sizeKey: "normal"

    readonly property bool compact: sizeKey === "compact"
    readonly property bool hasBattery: BatteryService.hasBattery
    readonly property int percentage: Math.max(0, Math.min(100, Number(BatteryService.percentage) || 0))
    readonly property bool charging: BatteryService.status === "Charging"

    function levelColor() {
        if (charging) return Theme.accentGreen
        if (percentage <= 15) return Theme.accentRed
        if (percentage <= 30) return Theme.accentYellow
        return Theme.accentGreen
    }

    function statusLabel() {
        if (BatteryService.status === "Charging") return I18n.t("system.batterytab.charging")
        if (BatteryService.status === "Discharging") return I18n.t("system.batterytab.discharging")
        if (BatteryService.status === "Full") return I18n.t("dashboard.battery_full")
        if (BatteryService.status === "Not charging") return I18n.t("dashboard.battery_not_charging")
        return I18n.t("system.batterytab.unknown")
    }

    function durationText(hours) {
        var h = Number(hours) || 0
        if (h <= 0 || !isFinite(h)) return ""
        var totalMin = Math.round(h * 60)
        if (totalMin < 1) return ""
        var hh = Math.floor(totalMin / 60)
        var mm = totalMin % 60
        return hh > 0 ? (hh + " h " + (mm < 10 ? "0" : "") + mm + " min") : (mm + " min")
    }

    Component.onCompleted: BatteryService.acquire()
    Component.onDestruction: BatteryService.release()

    ColumnLayout {
        anchors.fill: parent
        visible: !root.hasBattery
        spacing: 6

        Item { Layout.fillHeight: true }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰚥"
            color: Theme.accentSapphire
            font.family: Theme.fontMono
            font.pixelSize: 30
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: I18n.t("dashboard.battery_no_battery")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 12
        }
        Item { Layout.fillHeight: true }
    }

    ColumnLayout {
        anchors.fill: parent
        visible: root.hasBattery
        spacing: root.compact ? 5 : 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: root.charging ? "󰂄" : (root.percentage >= 70 ? "󰁹" : (root.percentage >= 30 ? "󰁽" : "󰂃"))
                color: root.levelColor()
                font.family: Theme.fontMono
                font.pixelSize: root.compact ? 20 : 24
            }
            Text {
                Layout.fillWidth: true
                text: root.statusLabel()
                color: Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                elide: Text.ElideRight
            }
            Text {
                text: root.percentage + "%"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: root.compact ? 20 : 24
                font.bold: true
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 6
            radius: 3
            color: Theme.bgSurface

            Rectangle {
                width: (root.percentage / 100) * parent.width
                height: parent.height
                radius: parent.radius
                color: root.levelColor()
                Behavior on width {
                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: !root.compact
            spacing: 10

            Text {
                visible: BatteryService.powerWatts > 0
                text: I18n.t("dashboard.battery_power") + " " + Number(BatteryService.powerWatts).toFixed(1) + " W"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
            }
            Text {
                visible: BatteryService.timeRemainingHours > 0
                text: I18n.t("dashboard.battery_remaining") + " " + root.durationText(BatteryService.timeRemainingHours)
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
            }
            Item { Layout.fillWidth: true }
            Text {
                text: BatteryService.acOnline ? I18n.t("dashboard.battery_ac_online") : I18n.t("dashboard.battery_ac_offline")
                color: BatteryService.acOnline ? Theme.accentGreen : Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
            }
        }

        Item { Layout.fillHeight: true }
    }
}
