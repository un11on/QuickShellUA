import QtQuick 2.15
import QtQuick.Layouts 1.15

Rectangle {
    id: sidebar

    signal pageRequested(string pageName)
    property string currentPage: "monitors"

    Layout.preferredWidth: 200
    Layout.fillHeight: true
    radius: Theme.radiusLg
    color: Theme.glassCard
    border.color: Theme.glassBorder
    border.width: 1

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 2

        // --- Логотип ---
        RowLayout {
            Layout.fillWidth: true
            Layout.bottomMargin: 6
            spacing: 8

            Text {
                text: "󰒓"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 22
            }
            Text {
                text: I18n.t("dashboardmenu.settings")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 14
                font.bold: true
            }
        }

        // --- Навігація ---
        Repeater {
            model: [
                { key: "dashboard",   icon: "󰕮", label: I18n.t("settingssidebar.dashboard") },
                { key: "monitoring",  icon: "󰐰", label: I18n.t("settingssidebar.system") },
                { key: "appearance",  icon: "󰏘", label: I18n.t("settingssidebar.appearance") },
                { key: "panel",       icon: "󰠳", label: I18n.t("settingssidebar.panel") },
                { key: "media",       icon: "󰎆", label: I18n.t("settingssidebar.media_player") },
                { key: "notifications", icon: "󰂚", label: I18n.t("notificationtoastcard.notifications") },
                { key: "keyboard",    icon: "󰌌", label: I18n.t("bluetoothmenu.keyboard") },
                { key: "monitors",    icon: "󰍹", label: I18n.t("settingssidebar.displays") },
                { key: "cursor",      icon: "󰍽", label: I18n.t("settingssidebar.cursor") },
                { key: "wallpaper",   icon: "󰸉", label: I18n.t("settingssidebar.wallpapers") },
                { key: "widgets",     icon: "󰘦", label: I18n.t("settingssidebar.widgets") },
                { key: "animations",  icon: "󰑮", label: I18n.t("settingssidebar.animations") },
                { key: "language",    icon: "󰗊", label: I18n.t("common.language") },
                { key: "about",       icon: "󰋗", label: I18n.t("settingssidebar.about") }
            ]

            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                height: 30
                radius: Theme.radiusMd
                color: sidebar.currentPage === modelData.key
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                    : (navMa.containsMouse ? Theme.glassBgHover : "transparent")
                border.color: "transparent"
                border.width: 0

                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                // Левый акцентный маркер-капсула для активного пункта
                Rectangle {
                    anchors.left: parent.left
                    anchors.leftMargin: 3
                    anchors.verticalCenter: parent.verticalCenter
                    width: 3
                    height: sidebar.currentPage === modelData.key ? 18 : 0
                    radius: 2
                    color: Theme.accent
                    opacity: sidebar.currentPage === modelData.key ? 1 : 0
                    Behavior on height { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                    Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    Text {
                        text: modelData.icon
                        color: sidebar.currentPage === modelData.key ? Theme.accent : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 16
                    }
                    Text {
                        text: modelData.label
                        color: sidebar.currentPage === modelData.key ? Theme.text : Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        font.bold: sidebar.currentPage === modelData.key
                        Layout.fillWidth: true
                    }
                }

                MouseArea {
                    id: navMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        sidebar.currentPage = modelData.key
                        sidebar.pageRequested(modelData.key)
                    }
                }
            }
        }

        Item { Layout.fillHeight: true }

        // --- Версія ---
        Text {
            text: "QuickShellUA v" + AppVersion.displayVersion
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 10
            Layout.alignment: Qt.AlignHCenter
        }
    }
}
