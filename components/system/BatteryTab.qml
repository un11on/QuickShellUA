import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "BatteryParsers.js" as BatteryParsers

Item {
    id: root
    anchors.fill: parent

    readonly property var info: BatteryMonitor.summary || ({})
    readonly property bool hasBattery: BatteryMonitor.hasBattery
    readonly property bool detected: BatteryMonitor.detected
    readonly property real contentWidth: flick.width - (flick.contentHeight > flick.height ? 10 : 0)

    function durationText(hours) {
        var _lang = I18n.language
        return BatteryParsers.formatDuration(hours)
    }

    function statusLabel(status) {
        if (status === "Charging") return I18n.t("system.batterytab.charging")
        if (status === "Discharging") return I18n.t("system.batterytab.discharging")
        if (status === "Full") return I18n.t("system.batterytab.fully_charged")
        if (status === "Not charging") return I18n.t("system.batterytab.plugged_in_not_charging")
        if (status === "AC") return I18n.t("system.batterytab.plugged_in")
        return I18n.t("system.batterytab.unknown")
    }

    function statusColor(status, pct) {
        if (status === "Charging" || status === "AC" || status === "Full")
            return Theme.accentGreen
        if (status === "Discharging") {
            if (pct !== null && pct !== undefined && pct <= 15) return Theme.accentRed
            if (pct !== null && pct !== undefined && pct <= 30) return Theme.accentYellow
            return Theme.accentGreen
        }
        if (status === "Not charging") return Theme.accentYellow
        return Theme.textMuted
    }

    function batteryColor(pct, status) {
        if (status === "Charging") return Theme.accentGreen
        if (pct !== null && pct !== undefined && pct <= 15) return Theme.accentRed
        if (pct !== null && pct !== undefined && pct <= 30) return Theme.accentYellow
        return Theme.accentGreen
    }

    function pctText(pct) {
        return (pct === null || pct === undefined) ? "—" : Math.round(pct) + "%"
    }

    function fmt(value, digits, unit) {
        if (value === null || value === undefined || !isFinite(Number(value)))
            return "—"
        return Number(value).toFixed(digits) + " " + unit
    }

    function capacityPair(now, full, unit) {
        var a = now === null || now === undefined ? "—" : Number(now).toFixed(2)
        var b = full === null || full === undefined ? "—" : Number(full).toFixed(2)
        return a + " / " + b + " " + (unit || "")
    }

    function nameplate(maker, model, tech) {
        var name = [maker || "", model || ""].join(" ").trim()
        if (name.length === 0) return tech || ""
        return name
    }

    component InfoCard: Rectangle {
        id: card
        property string title: ""
        property string valueText: ""
        property string subtitle: ""
        property color accent: Theme.accent

        Layout.fillWidth: true
        implicitHeight: 88
        radius: Theme.radiusLg
        color: Theme.glassCard
        border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
        border.width: 1

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: card.radius
            anchors.rightMargin: card.radius
            height: 1
            color: Qt.rgba(1, 1, 1, Theme.isLightTheme ? 0.35 : 0.07)
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            anchors.topMargin: 11
            anchors.bottomMargin: 11
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 7
                Rectangle {
                    implicitWidth: 8
                    implicitHeight: 8
                    radius: 4
                    color: card.accent
                }
                Text {
                    text: card.title
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }
            Text {
                Layout.fillWidth: true
                text: card.valueText
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 19
                font.weight: Font.Bold
                elide: Text.ElideRight
                maximumLineCount: 1
            }
            Text {
                Layout.fillWidth: true
                visible: text.length > 0
                text: card.subtitle
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }

    // Loading state before the first sysfs detection completes.
    ColumnLayout {
        anchors.centerIn: parent
        visible: !root.detected
        spacing: 10
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰁹"
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 42
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: I18n.t("system.batterytab.detecting_battery")
            color: Theme.textSub
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 13
        }
    }

    // No system battery: tab stays selectable and shows an explicit message.
    ColumnLayout {
        anchors.centerIn: parent
        width: Math.min(430, Math.max(200, root.width - 48))
        visible: root.detected && !root.hasBattery
        spacing: 12

        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 68
            implicitHeight: 68
            radius: 34
            color: Theme.glassCard
            border.color: Theme.glassBorder
            border.width: 1
            Text {
                anchors.centerIn: parent
                text: "󰚥"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 30
            }
        }
        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: I18n.t("system.batterytab.no_battery_found_this_feature_is_only_availa")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 13
            wrapMode: Text.WordWrap
        }
        Text {
            Layout.fillWidth: true
            visible: BatteryMonitor.errorText.length > 0
            horizontalAlignment: Text.AlignHCenter
            text: BatteryMonitor.errorText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            wrapMode: Text.WordWrap
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        visible: root.hasBattery
        clip: true
        contentWidth: width
        contentHeight: contentCol.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: contentCol
            width: root.contentWidth
            spacing: 10

            // ---------------------------------------------------------- Hero card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: heroGrid.implicitHeight + 36
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
                border.width: 1

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: parent.radius
                    anchors.rightMargin: parent.radius
                    height: 1
                    color: Qt.rgba(1, 1, 1, Theme.isLightTheme ? 0.35 : 0.07)
                }

                GridLayout {
                    id: heroGrid
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 20
                    anchors.rightMargin: 20
                    anchors.topMargin: 18
                    columns: root.contentWidth >= 620 ? 3 : 1
                    columnSpacing: 18
                    rowSpacing: 14

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 170
                        spacing: 4

                        Text {
                            text: I18n.t("system.batterytab.charge")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.bold: true
                            font.letterSpacing: 1.1
                        }
                        Text {
                            text: root.pctText(root.info.percentage)
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 46
                            font.bold: true
                        }
                        RowLayout {
                            spacing: 7
                            Rectangle {
                                implicitWidth: 8
                                implicitHeight: 8
                                radius: 4
                                color: root.statusColor(root.info.status, root.info.percentage)
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.statusLabel(root.info.status)
                                color: root.statusColor(root.info.status, root.info.percentage)
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                        }
                    }

                    // Custom battery gauge.
                    Item {
                        implicitWidth: 186
                        implicitHeight: 84
                        Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter

                        Rectangle {
                            id: batteryBody
                            x: 0
                            y: 0
                            width: 160
                            height: 84
                            radius: 16
                            color: Theme.glassCard
                            border.color: Theme.glassBorder
                            border.width: 2

                            Rectangle {
                                id: batteryFill
                                x: 7
                                y: 7
                                height: parent.height - 14
                                radius: 10
                                width: Math.max(0, Math.min(1, (root.info.percentage || 0) / 100)) * (parent.width - 14)
                                color: root.batteryColor(root.info.percentage, root.info.status)
                                opacity: 0.9
                                Behavior on width { NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
                                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            }
                        }
                        Rectangle {
                            x: 162
                            y: 24
                            width: 10
                            height: 36
                            radius: 4
                            color: Theme.glassBorder
                        }
                        Rectangle {
                            x: 10
                            y: 10
                            width: parent.width - 20
                            height: 2
                            radius: 1
                            color: Qt.rgba(1, 1, 1, Theme.isLightTheme ? 0.35 : 0.08)
                        }
                        Text {
                            anchors.horizontalCenter: batteryBody.horizontalCenter
                            anchors.verticalCenter: batteryBody.verticalCenter
                            text: root.pctText(root.info.percentage)
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 20
                            font.bold: true
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 190
                        spacing: 6

                        RowLayout {
                            visible: root.info.acDetected === true
                            spacing: 6
                            Text {
                                text: root.info.acOnline ? "󰚥" : "󰁹"
                                color: root.info.acOnline ? Theme.accentGreen : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.info.acOnline ? I18n.t("system.batterytab.network_connected") : I18n.t("system.batterytab.network_off")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                            }
                        }

                        ColumnLayout {
                            visible: root.info.timeRemainingHours !== null && root.info.timeRemainingHours !== undefined
                            spacing: 1
                            Text {
                                text: root.info.status === "Charging" ? I18n.t("system.batterytab.until_full") : I18n.t("system.batterytab.remaining")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                            }
                            Text {
                                text: root.durationText(root.info.timeRemainingHours)
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 18
                                font.bold: true
                            }
                        }

                        ColumnLayout {
                            visible: (root.info.status === "Charging" || root.info.status === "Discharging")
                                     && (root.info.timeRemainingHours === null || root.info.timeRemainingHours === undefined)
                            spacing: 1
                            Text {
                                text: root.info.status === "Charging" ? I18n.t("system.batterytab.until_full") : I18n.t("system.batterytab.remaining")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                            }
                            Text {
                                text: I18n.t("system.batterytab.unknown")
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: root.nameplate(root.info.manufacturer, root.info.model,
                                                   root.info.technology).length > 0
                            text: root.nameplate(root.info.manufacturer, root.info.model,
                                                 root.info.technology)
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: String(root.info.technology || "").length > 0
                            text: String(root.info.technology || "")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // ---------------------------------------------------------- Data cards
            GridLayout {
                Layout.fillWidth: true
                columns: root.contentWidth >= 640 ? 2 : 1
                columnSpacing: 10
                rowSpacing: 10

                InfoCard {
                    visible: root.info.powerW !== null && root.info.powerW !== undefined
                    title: I18n.t("system.batterytab.power")
                    valueText: root.fmt(root.info.powerW, 2, I18n.t("system.batterytab.tue"))
                    subtitle: root.info.status === "Charging" ? I18n.t("system.batterytab.charging_2")
                              : (root.info.status === "Discharging" ? I18n.t("system.batterytab.consumption") : I18n.t("system.batterytab.idle"))
                    accent: root.info.status === "Charging" ? Theme.accentGreen : Theme.accent
                }
                InfoCard {
                    visible: root.info.voltageV !== null && root.info.voltageV !== undefined
                    title: I18n.t("system.batterytab.voltage")
                    valueText: root.fmt(root.info.voltageV, 2, I18n.t("system.batterytab.v"))
                    subtitle: I18n.t("system.batterytab.current_battery_reading")
                    accent: Theme.accent
                }
                InfoCard {
                    visible: root.info.currentA !== null && root.info.currentA !== undefined
                    title: I18n.t("system.batterytab.current")
                    valueText: root.fmt(root.info.currentA, 2, I18n.t("system.batterytab.and"))
                    subtitle: root.info.status === "Charging" ? I18n.t("system.batterytab.charging_current")
                              : (root.info.status === "Discharging" ? I18n.t("system.batterytab.discharging_current") : I18n.t("system.batterytab.no_active_current"))
                    accent: Theme.accent
                }
                InfoCard {
                    visible: root.info.capacityNow !== null && root.info.capacityNow !== undefined
                             && root.info.capacityFull !== null && root.info.capacityFull !== undefined
                    title: I18n.t("system.batterytab.capacity")
                    valueText: root.capacityPair(root.info.capacityNow, root.info.capacityFull,
                                                 root.info.capacityUnit)
                    subtitle: (root.info.capacityDesign !== null && root.info.capacityDesign !== undefined)
                              ? I18n.t("system.batterytab.design_value", {
                                    value: Number(root.info.capacityDesign).toFixed(2),
                                    unit: root.info.capacityUnit
                                })
                              : I18n.t("system.batterytab.current_full")
                    accent: Theme.accentSecondary
                }
                InfoCard {
                    visible: root.info.healthPercent !== null && root.info.healthPercent !== undefined
                    title: I18n.t("system.batterytab.battery_health")
                    valueText: Math.round(root.info.healthPercent) + "%"
                    subtitle: root.info.wearPercent !== null && root.info.wearPercent !== undefined
                              ? I18n.t("system.batterytab.estimate_wear_value", {
                                    value: Math.round(root.info.wearPercent)
                                })
                              : I18n.t("system.batterytab.approximate_estimate")
                    accent: (root.info.wearPercent !== null && root.info.wearPercent >= 20)
                            ? Theme.accentYellow : Theme.accentGreen
                }
                InfoCard {
                    visible: root.info.cycles !== null && root.info.cycles !== undefined
                    title: I18n.t("system.batterytab.charge_cycles")
                    valueText: Math.round(root.info.cycles).toString()
                    subtitle: I18n.t("system.batterytab.battery_controller_value")
                    accent: Theme.accent
                }
                InfoCard {
                    visible: root.info.temperatureC !== null && root.info.temperatureC !== undefined
                    title: I18n.t("system.batterytab.temperature")
                    valueText: root.fmt(root.info.temperatureC, 1, "°C")
                    subtitle: I18n.t("system.batterytab.battery_sensor")
                    accent: root.info.temperatureC >= 45 ? Theme.accentRed : Theme.accent
                }
                InfoCard {
                    visible: root.nameplate(root.info.manufacturer, root.info.model,
                                            root.info.technology).length > 0
                    title: I18n.t("system.batterytab.battery")
                    valueText: root.nameplate(root.info.manufacturer, root.info.model,
                                              root.info.technology) || I18n.t("system.batterytab.unknown")
                    subtitle: String(root.info.technology || "").length > 0
                              ? String(root.info.technology) : I18n.t("system.batterytab.manufacturer_and_model")
                    accent: Theme.accentSecondary
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.info.healthPercent !== null && root.info.healthPercent !== undefined
                text: I18n.t("system.batterytab.health_and_wear_are_approximated_from_full_a")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
                wrapMode: Text.WordWrap
            }

            // ---------------------------------------------------------- Multiple batteries
            Text {
                Layout.topMargin: 2
                visible: root.info.batteryCount > 1
                text: I18n.t("system.batterytab.batteries")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
                font.bold: true
                font.letterSpacing: 1.0
            }

            Repeater {
                model: root.info.batteryCount > 1 ? root.info.batteries : []

                delegate: Rectangle {
                    id: batCard
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: batCol.implicitHeight + 24
                    radius: Theme.radiusLg
                    color: Theme.glassCard
                    border.color: Theme.glassBorder
                    border.width: 1

                    ColumnLayout {
                        id: batCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                text: batCard.modelData.name || I18n.t("settings.systemmonitorpage.battery")
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                font.bold: true
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.statusLabel(batCard.modelData.status)
                                color: root.statusColor(batCard.modelData.status, batCard.modelData.percentage)
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                            Text {
                                text: root.pctText(batCard.modelData.percentage)
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                                font.bold: true
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 6
                            radius: 3
                            color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                            Rectangle {
                                height: parent.height
                                radius: parent.radius
                                width: Math.max(0, Math.min(1, (batCard.modelData.percentage || 0) / 100)) * parent.width
                                color: root.batteryColor(batCard.modelData.percentage, batCard.modelData.status)
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 14
                            Text {
                                visible: batCard.modelData.nowDisplay !== null && batCard.modelData.nowDisplay !== undefined
                                text: I18n.t("system.batterytab.capacity_label_value", {
                                    value: root.capacityPair(batCard.modelData.nowDisplay,
                                                             batCard.modelData.fullDisplay,
                                                             batCard.modelData.capacityUnit)
                                })
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                visible: batCard.modelData.powerW !== null && batCard.modelData.powerW !== undefined
                                text: I18n.t("system.batterytab.power_label_value", {
                                    value: root.fmt(batCard.modelData.powerW, 2,
                                                    I18n.t("system.batterytab.tue"))
                                })
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                visible: batCard.modelData.voltageV !== null && batCard.modelData.voltageV !== undefined
                                text: I18n.t("system.batterytab.voltage_label_value", {
                                    value: root.fmt(batCard.modelData.voltageV, 2,
                                                    I18n.t("system.batterytab.v"))
                                })
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                visible: batCard.modelData.temperatureC !== null && batCard.modelData.temperatureC !== undefined
                                text: I18n.t("system.batterytab.temperature_label_value", {
                                    value: root.fmt(batCard.modelData.temperatureC, 1, "°C")
                                })
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                        }
                    }
                }
            }

            Item { implicitHeight: 4 }
        }
    }
}
