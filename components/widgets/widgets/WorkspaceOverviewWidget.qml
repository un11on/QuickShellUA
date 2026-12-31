import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."
import "../.."

Item {
    id: root

    property string instanceId: ""
    property var settings: ({})
    property bool previewMode: false
    signal settingChanged(string key, var value)

    property var workspaces: []
    // C-04: ідентичність активного столу як рядковий ключ (String(id) для
    // звичайних, назва для special/іменованих). Число надійно їх не
    // представляє — .id може бути відсутнім або від'ємним.
    property string activeWorkspaceKey: ""

    // Унікальний ключ ідентичності запису-столу (C-04; джерело даних —
    // hyprctl workspaces -j). Звичайний: String(id); special/іменований
    // (id відсутній або від'ємний): назва, запасна варіанта — адреса.
    function workspaceKey(ws) {
        if (!ws)
            return "unknown"
        var raw = (ws.id !== undefined && ws.id !== null) ? ws.id : NaN
        var rawId = Number(raw)
        if (!isNaN(rawId) && rawId >= 0)
            return String(rawId)
        var n = String(ws.name !== undefined ? ws.name : "")
        if (n !== "")
            return n
        var a = String(ws.address !== undefined ? ws.address : "")
        return a !== "" ? a : "unknown"
    }

    function _syncFromHypr() {
        var parsed = Array.isArray(CompositorService.workspaces) ? CompositorService.workspaces : []
        var result = []
        for (var i = 0; i < parsed.length; i++) {
            var entry = {
                id: parsed[i].id,
                name: String(parsed[i].name !== undefined ? parsed[i].name : ""),
                type: String(parsed[i].type || "normal"),
                address: String(parsed[i].address || ""),
                windows: parsed[i].windows || 0,
                monitor: parsed[i].monitor || "",
                hasfullscreen: parsed[i].hasfullscreen || false
            }
            if (entry.name === "") {
                var rawId = Number(entry.id)
                if (!isNaN(rawId) && rawId >= 0)
                    entry.name = String(rawId)
            }
            entry.key = root.workspaceKey(entry)
            result.push(entry)
        }
        result.sort(function(a, b) {
            var na = Number(a.key), nb = Number(b.key)
            if (!isNaN(na) && !isNaN(nb))
                return na - nb
            return String(a.key).localeCompare(String(b.key))
        })
        root.workspaces = result
        if (CompositorService.activeWorkspace)
            root.activeWorkspaceKey = root.workspaceKey(CompositorService.activeWorkspace)
    }

    function refresh() {
        root._syncFromHypr()
    }

    function switchWorkspace(wsKey) {
        var k = String(wsKey !== undefined && wsKey !== null ? wsKey : "")
        if (k === "")
            return
        CompositorService.focusWorkspace(k)
    }

    Connections {
        target: CompositorService
        enabled: !root.previewMode
        function onSnapshotReceived() { root._syncFromHypr() }
        function onWorkspacesUpdated() { root._syncFromHypr() }
    }

    Component.onCompleted: {
        if (!root.previewMode)
            root._syncFromHypr()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Text {
                text: "󰍹"
                color: Theme.accentSecondary
                font.family: Theme.fontMono
                font.pixelSize: 24
            }
            Text {
                text: I18n.t("workspaceoverview.workspaces")
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 13
                font.bold: true
                Layout.fillWidth: true
            }
            Rectangle {
                width: activeLabel.implicitWidth + 12
                height: 20
                radius: 10
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                Text {
                    id: activeLabel
                    anchors.centerIn: parent
                    text: I18n.plural("widgets.widgets.workspaceoverviewwidget.workspace_count",
                                      root.workspaces.length)
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    font.bold: true
                }
            }
        }

        Flow {
            Layout.fillWidth: true
            spacing: 8

            Repeater {
                model: root.workspaces
                delegate: Rectangle {
                    id: wsCard
                    required property var modelData
                    required property int index

                    // C-04: порівняння за ключем ідентичності, а не по силовому .id
                    readonly property bool isCurrent:
                        (modelData.key !== undefined ? String(modelData.key) : "")
                            === root.activeWorkspaceKey

                    width: Math.max(60, Math.min(80, (root.width - 48) / Math.max(1, root.workspaces.length) - 8))
                    height: 64
                    radius: Theme.radiusMd
                    color: isCurrent
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.2)
                        : (wsMouse.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                    border.color: isCurrent ? Theme.accent : Theme.glassBorder
                    border.width: isCurrent ? 2 : 1

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: wsCard.modelData.name
                            color: wsCard.isCurrent ? Theme.accent : Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 18
                            font.bold: true
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: I18n.plural("workspaceoverview.window_count",
                                              wsCard.modelData.windows)
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 9
                        }
                    }

                    MouseArea {
                        id: wsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        // C-04: перемикаємо за ключем ідентичності запису.
                        onClicked: root.switchWorkspace(
                            wsCard.modelData.key !== undefined
                                ? wsCard.modelData.key : wsCard.modelData.id)
                    }

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
                }
            }
        }

        Text {
            visible: root.workspaces.length === 0
            Layout.fillWidth: true
            text: I18n.t("widgets.widgets.workspaceoverviewwidget.hyprland_not_detected")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
            horizontalAlignment: Text.AlignHCenter
        }

        Item { Layout.fillHeight: true }
    }
}
