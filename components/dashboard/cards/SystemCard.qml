import QtQuick 2.15
import QtQuick.Layouts 1.15
import "../.."
import "../../system"

Item {
    id: root

    property string sizeKey: "normal"

    readonly property bool compact: sizeKey === "compact"
    readonly property bool ready: SystemMonitor.discoveryReady
    readonly property bool gpuOk: SystemMonitor.gpuAvailable

    function percentText(fraction) {
        if (!root.ready)
            return "…"
        return Math.round(Math.max(0, Math.min(1, Number(fraction) || 0)) * 100) + "%"
    }

    function levelColor(fraction, normal) {
        var f = Number(fraction) || 0
        if (f >= 0.85) return Theme.accentRed
        if (f >= 0.70) return Theme.accentYellow
        return normal
    }

    component MetricBlock: ColumnLayout {
        id: metric
        property string label: ""
        property string valueText: ""
        property string subText: ""
        property real fraction: 0
        property bool available: true
        property color barColor: Theme.accent
        property bool compactView: false

        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: metric.compactView ? 4 : 5

        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            Text {
                text: metric.label
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.bold: true
                Layout.fillWidth: true
            }
            Text {
                text: metric.available ? metric.valueText : I18n.t("dashboard.not_available")
                color: metric.available ? Theme.text : Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: metric.compactView ? 14 : 17
                font.bold: true
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 6
            radius: 3
            color: Theme.bgSurface

            Rectangle {
                width: Math.max(0, Math.min(1, metric.available ? metric.fraction : 0)) * parent.width
                height: parent.height
                radius: parent.radius
                color: metric.available ? metric.barColor : Theme.textMuted
                opacity: metric.available ? 1 : 0.4

                Behavior on width {
                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                }
                Behavior on color {
                    ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: !metric.compactView && metric.subText !== ""
            text: metric.subText
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 9
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        Item { Layout.fillHeight: true }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: root.compact ? 6 : 8

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: root.compact ? 8 : 14

            MetricBlock {
                label: I18n.t("dashboard.cpu")
                compactView: root.compact
                valueText: root.percentText(SystemMonitor.cpuUsage)
                subText: (SystemMonitor.cpuTempC !== null && SystemMonitor.cpuTempC !== undefined)
                         ? Math.round(SystemMonitor.cpuTempC) + "°C" : ""
                fraction: SystemMonitor.cpuUsage
                barColor: root.levelColor(SystemMonitor.cpuUsage, Theme.accent)
            }

            MetricBlock {
                label: I18n.t("dashboard.gpu")
                compactView: root.compact
                available: root.gpuOk
                valueText: root.percentText(SystemMonitor.gpuUsage)
                subText: root.gpuOk
                         ? ((SystemMonitor.gpuTemperatureC !== null && SystemMonitor.gpuTemperatureC !== undefined)
                            ? Math.round(SystemMonitor.gpuTemperatureC) + "°C" : "")
                         : String(SystemMonitor.gpuError || "")
                fraction: SystemMonitor.gpuUsage
                barColor: root.levelColor(SystemMonitor.gpuUsage, Theme.accentSecondary)
            }

            MetricBlock {
                label: I18n.t("dashboard.ram")
                compactView: root.compact
                valueText: root.percentText(SystemMonitor.ramUsage)
                subText: root.ready
                         ? SystemMonitor.ramUsedGiB.toFixed(1) + " / " + SystemMonitor.ramTotalGiB.toFixed(1) + " GiB"
                         : ""
                fraction: SystemMonitor.ramUsage
                barColor: root.levelColor(SystemMonitor.ramUsage, Theme.accentGreen)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: !root.compact
            Layout.preferredHeight: visible ? 18 : 0
            spacing: 6

            Rectangle {
                visible: SystemMonitor.cpuTempC !== null && SystemMonitor.cpuTempC !== undefined
                implicitWidth: cpuTempText.implicitWidth + 14
                implicitHeight: 18
                radius: 9
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                Text {
                    id: cpuTempText
                    anchors.centerIn: parent
                    text: I18n.t("dashboard.cpu") + " " + Math.round(SystemMonitor.cpuTempC || 0) + "°C"
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
            }

            Rectangle {
                visible: root.gpuOk && SystemMonitor.gpuTemperatureC !== null && SystemMonitor.gpuTemperatureC !== undefined
                implicitWidth: gpuTempText.implicitWidth + 14
                implicitHeight: 18
                radius: 9
                color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.10)
                Text {
                    id: gpuTempText
                    anchors.centerIn: parent
                    text: I18n.t("dashboard.gpu") + " " + Math.round(SystemMonitor.gpuTemperatureC || 0) + "°C"
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
            }

            Rectangle {
                visible: SystemMonitor.swapTotalGiB > 0
                implicitWidth: swapText.implicitWidth + 14
                implicitHeight: 18
                radius: 9
                color: Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.10)
                Text {
                    id: swapText
                    anchors.centerIn: parent
                    text: I18n.t("dashboard.swap") + " " + Math.round(SystemMonitor.swapUsage * 100) + "%"
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
            }

            Item { Layout.fillWidth: true }
        }
    }
}
