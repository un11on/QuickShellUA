import QtQuick 2.15
import QtQuick.Layouts 1.15
import "../.."

Item {
    id: root

    property string sizeKey: "normal"
    readonly property bool expanded: sizeKey === "large"
    readonly property date today: new Date()
    readonly property var locale: Qt.locale()
    readonly property string weekdayName: {
        var qtDay = root.today.getDay() === 0 ? 7 : root.today.getDay()
        var s = String(root.locale.dayName(qtDay) || "")
        return s.length > 0 ? (s.charAt(0).toUpperCase() + s.slice(1)) : ""
    }

    function monthTitle(date) {
        var s = String(root.locale.standaloneMonthName(date.getMonth()) || "")
        return s.length > 0 ? (s.charAt(0).toUpperCase() + s.slice(1)) : ""
    }

    Loader {
        anchors.fill: parent
        visible: root.expanded
        active: root.expanded
        sourceComponent: CalendarPage {
            active: true
        }
    }

    RowLayout {
        anchors.fill: parent
        visible: !root.expanded
        spacing: 14

        Rectangle {
            Layout.preferredWidth: root.sizeKey === "compact" ? 72 : 90
            Layout.preferredHeight: root.sizeKey === "compact" ? 72 : 90
            Layout.alignment: Qt.AlignVCenter
            radius: Theme.radiusLg
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
            border.width: 1

            ColumnLayout {
                anchors.centerIn: parent
                spacing: -2

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: I18n.t("dashboard.card_calendar")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                }
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: String(root.today.getDate())
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: root.sizeKey === "compact" ? 30 : 38
                    font.bold: true
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 4

            Text {
                Layout.fillWidth: true
                text: root.weekdayName
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 15
                font.bold: true
                elide: Text.ElideRight
            }
            Text {
                Layout.fillWidth: true
                text: root.monthTitle(root.today) + " " + root.today.getFullYear()
                color: Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 12
                elide: Text.ElideRight
            }
            Text {
                visible: root.sizeKey !== "compact"
                text: root.weekdayName + ", " + root.today.getDate() + " " + root.monthTitle(root.today) + " " + root.today.getFullYear()
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
        }
    }
}
