import QtQuick 2.15
import QtQuick.Layouts 1.15
import QtQuick.Controls 2.15
import "../.."
import "../../widgets"

Item {
    id: root

    property string sizeKey: "normal"
    property string newTaskText: ""

    readonly property var tasks: Config.dashboardTasks
    readonly property int activeCount: {
        var n = 0
        for (var i = 0; i < tasks.length; ++i)
            if (tasks[i] && !tasks[i].done) n++
        return n
    }
    readonly property int doneCount: Math.max(0, tasks.length - activeCount)

    function addTask(text) {
        var clean = String(text || "").trim()
        if (clean.length === 0)
            return
        var next = root.tasks.slice()
        next.push({
            id: "task-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 7),
            text: clean.slice(0, 280),
            done: false,
            createdAt: new Date().toISOString()
        })
        Config.setDashboardTasks(next)
        root.newTaskText = ""
    }

    function toggleTask(id) {
        var next = []
        for (var i = 0; i < root.tasks.length; ++i) {
            var item = root.tasks[i]
            if (!item) continue
            next.push({
                id: item.id,
                text: item.text,
                done: item.id === id ? !item.done : item.done,
                createdAt: item.createdAt
            })
        }
        Config.setDashboardTasks(next)
    }

    function removeTask(id) {
        var next = []
        for (var i = 0; i < root.tasks.length; ++i) {
            if (root.tasks[i] && root.tasks[i].id !== id)
                next.push(root.tasks[i])
        }
        Config.setDashboardTasks(next)
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            WidgetTextField {
                id: taskInput
                Layout.fillWidth: true
                Layout.preferredHeight: 32
                placeholderText: I18n.t("dashboard.tasks_new_placeholder")
                onTextChanged: root.newTaskText = text
                onAccepted: {
                    root.addTask(text)
                    text = ""
                }
            }

            Rectangle {
                Layout.preferredWidth: 32
                Layout.preferredHeight: 32
                radius: 10
                color: addMa.containsMouse ? Theme.accentHover : Theme.accent
                border.color: Theme.accentHover
                border.width: 1

                Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                Text {
                    anchors.centerIn: parent
                    text: "+"
                    color: Theme.textDark
                    font.family: Theme.fontMono
                    font.pixelSize: 18
                    font.bold: true
                }

                MouseArea {
                    id: addMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.addTask(taskInput.text)
                        taskInput.text = ""
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Text {
                text: I18n.t("dashboard.tasks_summary", {
                    done: root.doneCount,
                    active: root.activeCount
                })
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: taskList
                anchors.fill: parent
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: root.tasks

                delegate: Item {
                    id: taskRow
                    required property var modelData
                    required property int index

                    width: taskList.width
                    height: 26

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radiusSm
                        color: rowMa.containsMouse ? Theme.glassCardHover : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 4
                        anchors.rightMargin: 4
                        spacing: 7

                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            radius: 9
                            color: taskRow.modelData.done ? Theme.accent : "transparent"
                            border.color: taskRow.modelData.done ? Theme.accent : Theme.textMuted
                            border.width: 1.5

                            Text {
                                anchors.centerIn: parent
                                visible: taskRow.modelData.done
                                text: "✓"
                                color: Theme.textDark
                                font.pixelSize: 10
                                font.bold: true
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleTask(taskRow.modelData.id)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: taskRow.modelData.text
                            color: taskRow.modelData.done ? Theme.textMuted : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            font.strikeout: taskRow.modelData.done
                            maximumLineCount: 1
                        }

                        Text {
                            text: "✕"
                            color: deleteMa.containsMouse ? Theme.accentRed : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 10

                            MouseArea {
                                id: deleteMa
                                anchors.fill: parent
                                anchors.margins: -5
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.removeTask(taskRow.modelData.id)
                            }
                        }
                    }

                    MouseArea {
                        id: rowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: root.tasks.length === 0
                text: I18n.t("dashboard.tasks_empty")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: 11
            }
        }
    }
}
