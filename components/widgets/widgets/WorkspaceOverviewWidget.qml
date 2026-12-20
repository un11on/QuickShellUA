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

    Process {
        id: wsProc
        running: false
        command: ["sh", "-c", "hyprctl workspaces -j 2>/dev/null"]
        stdout: StdioCollector { id: wsOutput }
        onExited: function(exitCode, exitStatus) {
            if (exitCode === 0) {
                try {
                    var parsed = JSON.parse(wsOutput.text)
                    var result = []
                    for (var i = 0; i < parsed.length; i++) {
                        var entry = {
                            id: parsed[i].id,
                            // Не підставляємо назву з .id для від'ємних/відсутніх —
                            // інакше спец-столі отримають однаковий ключ "-1".
                            name: String(parsed[i].name !== undefined
                                ? parsed[i].name : ""),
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
                    // Числові спершу за номером, іменовані потім за назвою (за ключем).
                    result.sort(function(a, b) {
                        var na = Number(a.key), nb = Number(b.key)
                        if (!isNaN(na) && !isNaN(nb))
                            return na - nb
                        return String(a.key).localeCompare(String(b.key))
                    })
                    root.workspaces = result
                } catch(e) {
                    root.workspaces = []
                }
            }
        }
    }

    Process {
        id: activeProc
        running: false
        command: ["sh", "-c", "hyprctl activeworkspace -j 2>/dev/null"]
        stdout: StdioCollector { id: activeOutput }
        onExited: function(exitCode, exitStatus) {
            if (exitCode === 0) {
                try {
                    var parsed = JSON.parse(activeOutput.text)
                    // C-04: ключ замість числа — `parsed.id || 1` для спец-столів
                    // (id=-1/NaN) підставляв 1, тобто хибне підсвічування.
                    root.activeWorkspaceKey = root.workspaceKey(parsed)
                } catch(e) {}
            }
        }
    }

    function refresh() {
        if (!wsProc.running)
            wsProc.running = true
        if (!activeProc.running)
            activeProc.running = true
    }

    // C-04: приймає ключ ідентичності. Числовий ключ перемикається по номеру,
    // як і раніше; іменованому/special стіл передаємо назвою. Переключення
    // спец-столів простим `workspace <назва>` підтримує Hyprland не завжди —
    // це обмеження команди, а не логіки ідентичності.
    function switchWorkspace(wsKey) {
        var k = String(wsKey !== undefined && wsKey !== null ? wsKey : "")
        if (k === "")
            return
        switchProc.command = ["hyprctl", "dispatch", "workspace", k]
        switchProc.running = true
    }

    Process {
        id: switchProc
        running: false
        onExited: function(exitCode, exitStatus) {
            root.refresh()
        }
    }

    // Hyprland socket listener for live updates
    Process {
        id: socketListener
        running: !root.previewMode
        command: ["sh", "-c", "socat -u UNIX-CONNECT:$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock - 2>/dev/null"]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => {
                var line = String(data)
                if (line.indexOf("workspace") >= 0 || line.indexOf("createworkspace") >= 0 ||
                    line.indexOf("destroyworkspace") >= 0 || line.indexOf("openwindow") >= 0 ||
                    line.indexOf("closewindow") >= 0 || line.indexOf("movewindow") >= 0) {
                    refreshDebounce.restart()
                }
            }
        }
        onExited: function(exitCode, exitStatus) {
            if (!root.previewMode)
                socketRestartTimer.restart()
        }
    }

    Timer {
        id: socketRestartTimer
        interval: 3000
        repeat: false
        onTriggered: if (!root.previewMode) socketListener.running = true
    }

    Timer {
        id: refreshDebounce
        interval: 150
        repeat: false
        onTriggered: root.refresh()
    }

    Timer {
        interval: 5000
        repeat: true
        running: !root.previewMode
        triggeredOnStart: true
        onTriggered: root.refresh()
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
            font.pixelSize: 11
            horizontalAlignment: Text.AlignHCenter
        }

        Item { Layout.fillHeight: true }
    }
}
