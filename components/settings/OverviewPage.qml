import QtQuick
import QtQuick.Layouts
import ".."
import "../system"

Item {
    id: overviewRoot

    property bool active: false

    readonly property string na: I18n.t("audiocontrolpopup.unavailable")
    readonly property string cpuName: SystemMonitor.cpuModel || na
    readonly property int cpuCores: SystemMonitor.cpuCount
    readonly property string gpuName: SystemMonitor.gpuName || na
    readonly property string gpuDriver: SystemMonitor.gpuDriver || na
    readonly property string gpuFreq: (SystemMonitor.gpuFrequencyMhz !== null && SystemMonitor.gpuFrequencyMhz !== undefined)
                                      ? I18n.t("settings.overviewpage.freq_mhz_value", {
                                            value: Math.round(SystemMonitor.gpuFrequencyMhz)
                                        }) : na
    readonly property string gpuStatus: SystemMonitor.gpuAvailable
                                        ? I18n.t("settings.overviewpage.load_value", {
                                            value: Math.round(SystemMonitor.gpuUsage * 100)
                                        })
                                        : (SystemMonitor.gpuError || na)
    readonly property string gpuVram: {
        if (SystemMonitor.gpuHasVram) {
            let used = SystemMonitor.gpuVramUsedMiB
            let total = SystemMonitor.gpuVramTotalMiB
            if (total >= 16384)
                return (used / 1024).toFixed(1) + " / " + (total / 1024).toFixed(1) + " GiB"
            return Math.round(used) + " / " + Math.round(total) + " MB"
        }
        return SystemMonitor.gpuVramShared ? I18n.t("monitorpage.shared_with_ram") : na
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

        Text { text: I18n.t("settingssidebar.overview"); color: Theme.text; font.pixelSize: 22; font.weight: Font.Bold; font.family: Theme.fontUi }
        Text { text: I18n.t("settings.overviewpage.hardware_specifications"); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi }

        // CPU + GPU: дві рівні колонки на широких вікнах, одна — на вузьких
        GridLayout {
            Layout.fillWidth: true
            columns: overviewRoot.width >= 760 ? 2 : 1
            columnSpacing: 16
            rowSpacing: 16

            // CPU
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: cpuCol.implicitHeight+28; radius: Theme.radiusLg; color: Theme.glassCard; border.color: Theme.softBorder; border.width: 1
                Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; anchors.leftMargin: parent.radius; anchors.rightMargin: parent.radius; height: 1; color: Theme.topHighlight }
                ColumnLayout { id: cpuCol; anchors.fill: parent; anchors.margins: 16; spacing: 6
                    Text { text: I18n.t("settings.overviewpage.processor"); color: Theme.text; font.pixelSize: 13; font.weight: Font.DemiBold; font.family: Theme.fontUi }
                    Text { text: I18n.t("settings.overviewpage.model_value", { value: overviewRoot.nz(overviewRoot.cpuName) }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi; Layout.fillWidth: true; wrapMode: Text.WrapAtWordBoundaryOrAnywhere }
                    Text { text: I18n.t("settings.overviewpage.cores_value", { value: overviewRoot.cpuCores > 0 ? overviewRoot.cpuCores : overviewRoot.na }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi }
                }
            }

            // GPU
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: gpuCol.implicitHeight+28; radius: Theme.radiusLg; color: Theme.glassCard; border.color: Theme.softBorder; border.width: 1
                Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; anchors.leftMargin: parent.radius; anchors.rightMargin: parent.radius; height: 1; color: Theme.topHighlight }
                ColumnLayout { id: gpuCol; anchors.fill: parent; anchors.margins: 16; spacing: 6
                    Text { text: I18n.t("settings.overviewpage.graphics"); color: Theme.text; font.pixelSize: 13; font.weight: Font.DemiBold; font.family: Theme.fontUi }
                    Text { text: I18n.t("settings.overviewpage.name_value", { value: overviewRoot.nz(overviewRoot.gpuName) }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi; Layout.fillWidth: true; wrapMode: Text.WrapAtWordBoundaryOrAnywhere }
                    Text { text: I18n.t("settings.overviewpage.driver_value", { value: overviewRoot.nz(overviewRoot.gpuDriver) }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi }
                    Text { text: I18n.t("settings.overviewpage.frequency_value", { value: overviewRoot.nz(overviewRoot.gpuFreq) }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi }
                    Text { text: I18n.t("settings.overviewpage.status_value", { value: overviewRoot.nz(overviewRoot.gpuStatus) }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi; Layout.fillWidth: true; wrapMode: Text.WrapAtWordBoundaryOrAnywhere }
                    Text { text: I18n.t("settings.overviewpage.vram_value", { value: overviewRoot.nz(overviewRoot.gpuVram) }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi }
                }
            }
        }

        // RAM
        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: ramCol.implicitHeight+28; radius: Theme.radiusLg; color: Theme.glassCard; border.color: Theme.softBorder; border.width: 1
            Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; anchors.leftMargin: parent.radius; anchors.rightMargin: parent.radius; height: 1; color: Theme.topHighlight }
            ColumnLayout { id: ramCol; anchors.fill: parent; anchors.margins: 16; spacing: 6
                Text { text: I18n.t("settings.overviewpage.ram"); color: Theme.text; font.pixelSize: 13; font.weight: Font.DemiBold; font.family: Theme.fontUi }
                Text { text: I18n.t("settings.overviewpage.total_capacity_value", { value: overviewRoot.nz(overviewRoot.ramTotal) }); color: Theme.textSub; font.pixelSize: 12; font.family: Theme.fontUi }
            }
        }

        Item { Layout.fillHeight: true }
    }
}
