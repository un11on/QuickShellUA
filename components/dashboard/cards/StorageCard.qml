import QtQuick 2.15
import QtQuick.Layouts 1.15
import "../.."
import "../../widgets"

Item {
    id: root

    property string sizeKey: "normal"

    readonly property bool compact: sizeKey === "compact"
    readonly property int maxRows: sizeKey === "large" ? 4 : (compact ? 1 : 2)
    readonly property bool hasData: StorageService.ready && StorageService.mounts.length > 0
    readonly property var visibleMounts: {
        var src = StorageService.mounts || []
        var arr = []
        for (var i = 0; i < src.length; ++i) {
            if (src[i])
                arr.push(src[i])
        }
        arr.sort(function(a, b) {
            if (a.mountPoint === "/" && b.mountPoint !== "/") return -1
            if (b.mountPoint === "/" && a.mountPoint !== "/") return 1
            return (Number(b.usedPercent) || 0) - (Number(a.usedPercent) || 0)
        })
        return arr.slice(0, root.maxRows)
    }

    function usageColor(pct) {
        var value = Number(pct) || 0
        if (value >= 90) return Theme.accentRed
        if (value >= 75) return Theme.accentYellow
        return Theme.accentPeach
    }

    Component.onCompleted: StorageService.acquire()
    Component.onDestruction: StorageService.release()

    ColumnLayout {
        anchors.fill: parent
        spacing: 7

        Repeater {
            model: root.visibleMounts

            delegate: ColumnLayout {
                id: mountRow
                required property var modelData
                required property int index

                Layout.fillWidth: true
                spacing: 3

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        Layout.fillWidth: true
                        text: mountRow.modelData.mountPoint
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        font.bold: true
                        elide: Text.ElideMiddle
                    }
                    Text {
                        text: Math.round(Number(mountRow.modelData.usedPercent) || 0) + "%"
                        color: root.usageColor(mountRow.modelData.usedPercent)
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        font.bold: true
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 5
                    radius: 2.5
                    color: Theme.bgSurface

                    Rectangle {
                        width: Math.max(0, Math.min(1, (Number(mountRow.modelData.usedPercent) || 0) / 100)) * parent.width
                        height: parent.height
                        radius: parent.radius
                        color: root.usageColor(mountRow.modelData.usedPercent)
                        Behavior on width {
                            NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: StorageService.formatBytes(mountRow.modelData.usedBytes) + " " + I18n.t("dashboard.storage_used")
                          + " · " + StorageService.formatBytes(mountRow.modelData.totalBytes)
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }
            }
        }

        Item { Layout.fillHeight: true }

        Text {
            Layout.fillWidth: true
            visible: !root.hasData
            text: StorageService.ready ? I18n.t("dashboard.storage_no_data") : I18n.t("dashboard.loading")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 11
            horizontalAlignment: Text.AlignHCenter
        }
    }
}
