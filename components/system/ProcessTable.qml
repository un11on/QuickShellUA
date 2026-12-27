pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "MonitorParsers.js" as P

Item {
    id: root

    property var processes: []
    property bool ready: false
    property string searchText: ""
    property string sortKey: "cpu"
    property bool sortDesc: true
    property var rows: []

    function rebuild() {
        var q = String(root.searchText || "").trim().toLowerCase()
        var src = root.processes || []
        var out = []
        for (let i = 0; i < src.length; ++i) {
            let p = src[i]
            if (q && String(p.name).toLowerCase().indexOf(q) < 0 && String(p.pid).indexOf(q) < 0)
                continue
            out.push(p)
        }
        var key = root.sortKey
        var desc = root.sortDesc
        out.sort(function(a, b) {
            var d = 0
            if (key === "ram") {
                d = (a.rssBytes || 0) - (b.rssBytes || 0)
                if (d === 0) d = (a.cpu || 0) - (b.cpu || 0)
            } else if (key === "pid") {
                d = (a.pid || 0) - (b.pid || 0)
            } else if (key === "name") {
                let an = String(a.name || "").toLowerCase()
                let bn = String(b.name || "").toLowerCase()
                d = an < bn ? -1 : (an > bn ? 1 : 0)
            } else {
                d = (a.cpu || 0) - (b.cpu || 0)
                if (d === 0) d = (a.rssBytes || 0) - (b.rssBytes || 0)
            }
            if (d === 0) d = (a.pid || 0) - (b.pid || 0)
            return desc ? -d : d
        })
        root.rows = out
    }

    function toggleSort(key) {
        if (root.sortKey === key) {
            root.sortDesc = !root.sortDesc
        } else {
            root.sortKey = key
            root.sortDesc = true
        }
        root.rebuild()
    }

    function arrow(key) {
        if (root.sortKey !== key)
            return ""
        return root.sortDesc ? " ▼" : " ▲"
    }

    onProcessesChanged: rebuild()
    onSearchTextChanged: rebuild()
    onSortKeyChanged: rebuild()
    onSortDescChanged: rebuild()
    Component.onCompleted: rebuild()

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.color: searchInput.activeFocus ? Theme.glassBorderFocus : Theme.glassBorder
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 8
                    spacing: 6

                    Text {
                        text: "󰍉"
                        color: Theme.textMuted
                        font.pixelSize: 13
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        TextInput {
                            id: searchInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.text
                            selectionColor: Theme.accent
                            selectedTextColor: Theme.textDark
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            clip: true
                            onTextChanged: root.searchText = text
                        }
                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: I18n.t("system.processtable.search_by_process_name_or_pid")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 12
                            visible: searchInput.text.length === 0
                        }
                    }
                    Rectangle {
                        visible: searchInput.text.length > 0
                        implicitWidth: 20
                        implicitHeight: 20
                        radius: 10
                        color: clearMa.containsMouse ? Theme.glassCardHover : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: Theme.textMuted
                            font.pixelSize: 10
                        }
                        MouseArea {
                            id: clearMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: searchInput.text = ""
                        }
                    }
                }
            }

            Text {
                text: I18n.t("system.processtable.showing_value", {
                    shown: root.rows.length,
                    total: root.processes ? root.processes.length : 0
                })
                color: Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
        }

        Text {
            Layout.fillWidth: true
            text: I18n.t("system.processtable.cpu_100_one_logical_core_like_top_htop_refre")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            elide: Text.ElideRight
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMd
            color: Theme.glassCard
            border.color: Theme.glassBorder
            border.width: 1
            clip: true

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 1
                spacing: 0

                // Header row
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 28
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.07)
                    radius: Theme.radiusMd

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            color: "transparent"
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.t("system.processtable.process_sort", {
                                    arrow: root.arrow("name")
                                })
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleSort("name")
                            }
                        }
                        Rectangle {
                            Layout.preferredWidth: 64
                            Layout.fillHeight: true
                            color: "transparent"
                            Text {
                                anchors.fill: parent
                                horizontalAlignment: Text.AlignRight
                                verticalAlignment: Text.AlignVCenter
                                text: "PID" + root.arrow("pid")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleSort("pid")
                            }
                        }
                        Rectangle {
                            Layout.preferredWidth: 78
                            Layout.fillHeight: true
                            color: "transparent"
                            Text {
                                anchors.fill: parent
                                horizontalAlignment: Text.AlignRight
                                verticalAlignment: Text.AlignVCenter
                                text: "CPU" + root.arrow("cpu")
                                color: root.sortKey === "cpu" ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleSort("cpu")
                            }
                        }
                        Rectangle {
                            Layout.preferredWidth: 104
                            Layout.fillHeight: true
                            color: "transparent"
                            Text {
                                anchors.fill: parent
                                horizontalAlignment: Text.AlignRight
                                verticalAlignment: Text.AlignVCenter
                                text: "RAM" + root.arrow("ram")
                                color: root.sortKey === "ram" ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleSort("ram")
                            }
                        }
                    }
                }

                ListView {
                    id: listView
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: root.rows
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Rectangle {
                        id: row
                        required property var modelData
                        required property int index
                        width: ListView.view ? ListView.view.width : 0
                        height: 25
                        color: index % 2 === 0 ? "transparent" : Qt.rgba(1, 1, 1, 0.025)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: row.modelData.name
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }
                            Text {
                                Layout.preferredWidth: 64
                                horizontalAlignment: Text.AlignRight
                                text: row.modelData.pid
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            Text {
                                Layout.preferredWidth: 78
                                horizontalAlignment: Text.AlignRight
                                text: root.formatCpu(row.modelData.cpu)
                                color: row.modelData.cpu > 50 ? Theme.accentRed
                                     : (row.modelData.cpu > 15 ? Theme.accentYellow : Theme.textSub)
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.bold: row.modelData.cpu > 1
                            }
                            Text {
                                Layout.preferredWidth: 104
                                horizontalAlignment: Text.AlignRight
                                text: P.formatBytes(row.modelData.rssBytes) + " · " + row.modelData.ramPct.toFixed(1) + "%"
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                        }
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: root.rows.length === 0
                text: root.ready ? I18n.t("wallpaperpicker.nothing_found") : I18n.t("system.processtable.loading_processes")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 12
            }
        }
    }

    function formatCpu(cpu) {
        var v = Number(cpu) || 0
        if (v >= 100)
            return Math.round(v) + "%"
        return v.toFixed(1) + "%"
    }
}
