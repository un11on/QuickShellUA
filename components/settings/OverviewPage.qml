import QtQuick
import QtQuick.Layouts
import ".."
import "../system"

Item {
    id: overviewRoot

    property bool active: false

    readonly property string na: "Недоступно"
    readonly property string cpuName: SystemMonitor.cpuModel || na
    readonly property int cpuCores: SystemMonitor.cpuCount
    readonly property string gpuName: SystemMonitor.gpuName || na
    readonly property string gpuDriver: SystemMonitor.gpuDriver || na
    readonly property string gpuFreq: (SystemMonitor.gpuFrequencyMhz !== null && SystemMonitor.gpuFrequencyMhz !== undefined)
                                      ? Math.round(SystemMonitor.gpuFrequencyMhz) + " МГц" : na
    readonly property string gpuStatus: SystemMonitor.gpuAvailable
                                        ? ("Навантаження " + Math.round(SystemMonitor.gpuUsage * 100) + "%")
                                        : (SystemMonitor.gpuError || na)
    readonly property string gpuVram: {
        if (SystemMonitor.gpuHasVram) {
            let used = SystemMonitor.gpuVramUsedMiB
            let total = SystemMonitor.gpuVramTotalMiB
            if (total >= 16384)
                return (used / 1024).toFixed(1) + " / " + (total / 1024).toFixed(1) + " GiB"
            return Math.round(used) + " / " + Math.round(total) + " MB"
        }
        return SystemMonitor.gpuVramShared ? "Спільна з RAM" : na
    }
    readonly property string ramTotal: SystemMonitor.ramTotalGiB > 0
                                             ? SystemMonitor.ramTotalGiB.toFixed(1) + " GiB"
                                             : na

    function nz(v) {
        return (v === undefined || v === null || String(v).trim() === "") ? na : String(v).trim()
    }

    function syncConsumer() {
        SystemMonitor.setConsumer("cc-overview", overviewRoot.active)
    }

    onActiveChanged: syncConsumer()
    Component.onCompleted: syncConsumer()
    Component.onDestruction: SystemMonitor.release("cc-overview")

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 24
        spacing: 16

        Text { text: "Огляд"; color: Theme.text; font.pixelSize: 22; font.bold: true; font.family: Theme.fontMono }
        Text { text: "Характеристики обладнання"; color: Theme.textSub; font.pixelSize: 12 }

        // CPU + GPU: дві рівні колонки на широких вікнах, одна — на вузьких
        GridLayout {
            Layout.fillWidth: true
            columns: overviewRoot.width >= 760 ? 2 : 1
            columnSpacing: 16
            rowSpacing: 16

            // CPU
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: cpuCol.implicitHeight+28; radius: Theme.radiusMd; color: Theme.glassCard; border.color: Theme.glassBorder; border.width: 1
                ColumnLayout { id: cpuCol; anchors.fill: parent; anchors.margins: 16; spacing: 6
                    Text { text: "ПРОЦЕСОР"; color: Theme.textMuted; font.pixelSize: 11; font.bold: true; font.family: Theme.fontMono }
                    Text { text: "Модель: " + overviewRoot.nz(overviewRoot.cpuName); color: Theme.textSub; font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.WrapAtWordBoundaryOrAnywhere }
                    Text { text: "Ядра: " + (overviewRoot.cpuCores > 0 ? overviewRoot.cpuCores : overviewRoot.na); color: Theme.textSub; font.pixelSize: 12 }
                }
            }

            // GPU
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: gpuCol.implicitHeight+28; radius: Theme.radiusMd; color: Theme.glassCard; border.color: Theme.glassBorder; border.width: 1
                ColumnLayout { id: gpuCol; anchors.fill: parent; anchors.margins: 16; spacing: 6
                    Text { text: "ВІДЕОКАРТА"; color: Theme.textMuted; font.pixelSize: 11; font.bold: true; font.family: Theme.fontMono }
                    Text { text: "Назва: " + overviewRoot.nz(overviewRoot.gpuName); color: Theme.textSub; font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.WrapAtWordBoundaryOrAnywhere }
                    Text { text: "Драйвер: " + overviewRoot.nz(overviewRoot.gpuDriver); color: Theme.textSub; font.pixelSize: 12 }
                    Text { text: "Частота: " + overviewRoot.nz(overviewRoot.gpuFreq); color: Theme.textSub; font.pixelSize: 12 }
                    Text { text: "Стан: " + overviewRoot.nz(overviewRoot.gpuStatus); color: Theme.textSub; font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.WrapAtWordBoundaryOrAnywhere }
                    Text { text: "VRAM: " + overviewRoot.nz(overviewRoot.gpuVram); color: Theme.textSub; font.pixelSize: 12 }
                }
            }
        }

        // RAM
        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: ramCol.implicitHeight+28; radius: Theme.radiusMd; color: Theme.glassCard; border.color: Theme.glassBorder; border.width: 1
            ColumnLayout { id: ramCol; anchors.fill: parent; anchors.margins: 16; spacing: 6
                Text { text: "ОПЕРАТИВНА ПАМ'ЯТЬ"; color: Theme.textMuted; font.pixelSize: 11; font.bold: true; font.family: Theme.fontMono }
                Text { text: "Загальний об'єм: " + overviewRoot.nz(overviewRoot.ramTotal); color: Theme.textSub; font.pixelSize: 12 }
            }
        }

        Item { Layout.fillHeight: true }
    }
}
