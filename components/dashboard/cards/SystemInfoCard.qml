import QtQuick 2.15
import QtQuick.Layouts 1.15
import Quickshell.Io
import "../.."
import "../../system"
import "../../system/MonitorParsers.js" as P

Item {
    id: root

    property string sizeKey: "normal"
    property string hostValue: "—"
    property string osValue: "Linux"
    property string kernelValue: "—"

    readonly property bool compact: sizeKey === "compact"

    function parseOsRelease(raw) {
        var text = String(raw || "")
        var pretty = text.match(/^PRETTY_NAME=["']?([^"'\n]+)["']?/m)
        if (pretty && pretty[1]) return pretty[1].trim()
        var name = text.match(/^NAME=["']?([^"'\n]+)["']?/m)
        if (name && name[1]) return name[1].trim()
        return "Linux"
    }

    component InfoRow: RowLayout {
        id: row
        property string label: ""
        property string value: ""
        property bool monoValue: true

        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.preferredWidth: 72
            text: row.label
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 9
            elide: Text.ElideRight
        }
        Text {
            Layout.fillWidth: true
            text: row.value
            color: Theme.textSub
            font.family: row.monoValue ? Theme.fontMono : Theme.fontUi
            font.pixelSize: 10
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            maximumLineCount: 1
        }
    }

    FileView {
        id: hostFile
        path: "/etc/hostname"
        blockLoading: true
        printErrors: false
        onLoaded: {
            var value = String(text() || "").trim()
            if (value.length > 0) root.hostValue = value
        }
    }

    FileView {
        id: osFile
        path: "/etc/os-release"
        blockLoading: true
        printErrors: false
        onLoaded: root.osValue = root.parseOsRelease(text())
    }

    FileView {
        id: kernelFile
        path: "/proc/sys/kernel/osrelease"
        blockLoading: true
        printErrors: false
        onLoaded: {
            var value = String(text() || "").trim()
            if (value.length > 0) root.kernelValue = value
        }
    }

    Component.onCompleted: {
        hostFile.reload()
        osFile.reload()
        kernelFile.reload()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: root.compact ? 5 : 7

        InfoRow {
            label: I18n.t("dashboard.info_host")
            value: root.hostValue
        }
        InfoRow {
            label: I18n.t("dashboard.info_os")
            value: root.osValue
            monoValue: false
        }
        InfoRow {
            label: I18n.t("dashboard.info_kernel")
            value: root.kernelValue
        }
        InfoRow {
            label: I18n.t("dashboard.info_uptime")
            value: P.formatUptime(SystemMonitor.uptimeSeconds)
        }

        Item { Layout.fillHeight: true }
    }
}
