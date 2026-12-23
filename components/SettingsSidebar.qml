import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15

Rectangle {
    id: sidebar

    signal pageRequested(string pageName)
    property string currentPage: "monitors"

    Layout.preferredWidth: 208
    Layout.fillHeight: true
    radius: Theme.radiusLg
    color: Theme.glassCard
    border.color: Theme.glassBorder
    border.width: 1

    // Прокручиваем активный раздел в видимую область списка
    function ensureCurrentVisible() {
        for (var i = 0; i < navRepeater.count; ++i) {
            var item = navRepeater.itemAt(i)
            if (!item || item.modelData.key !== sidebar.currentPage)
                continue
            var maxY = Math.max(0, navFlick.contentHeight - navFlick.height)
            if (item.y < navFlick.contentY)
                navFlick.contentY = item.y
            else if (item.y + item.height > navFlick.contentY + navFlick.height)
                navFlick.contentY = Math.min(item.y + item.height - navFlick.height, maxY)
            return
        }
    }

    onCurrentPageChanged: Qt.callLater(ensureCurrentVisible)
    Component.onCompleted: Qt.callLater(ensureCurrentVisible)

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 0

        // --- Логотип ---
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            Layout.bottomMargin: 10
            spacing: 8

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: "󰒓"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 22
                verticalAlignment: Text.AlignVCenter
            }
            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: I18n.t("dashboardmenu.settings")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 14
                font.bold: true
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
            }
        }

        // --- Навігація ---
        Flickable {
            id: navFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            clip: true
            contentWidth: width
            contentHeight: navColumn.height
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick

            ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
                interactive: true
                contentItem: Rectangle {
                    implicitWidth: 4
                    radius: 2
                    color: Theme.textMuted
                    opacity: 0.4
                }
            }

            Column {
                id: navColumn
                width: navFlick.width
                spacing: 4

                Repeater {
                    id: navRepeater
                    model: [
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
                        id: navItem
                        required property var modelData
                        readonly property bool active: sidebar.currentPage === modelData.key

                        width: navColumn.width
                        height: 34
                        radius: Theme.radiusSm
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                            : (navMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.055)
                                : "transparent")
                        border.width: active ? 1 : 0
                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                        // Левый акцентный маркер-капсула для активного пункта
                        Rectangle {
                            anchors.left: parent.left
                            anchors.leftMargin: 2
                            anchors.verticalCenter: parent.verticalCenter
                            width: 3
                            height: navItem.active ? 16 : 0
                            radius: 1.5
                            color: Theme.accent
                            opacity: navItem.active ? 1 : 0
                            Behavior on height { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                            Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 10
                            spacing: 10

                            // Фіксована область іконки — усі іконки на одній осі
                            Item {
                                Layout.preferredWidth: 18
                                Layout.minimumWidth: 18
                                Layout.maximumWidth: 18
                                Layout.preferredHeight: 18
                                Layout.alignment: Qt.AlignVCenter

                                Text {
                                    anchors.centerIn: parent
                                    text: navItem.modelData.icon
                                    color: navItem.active ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 16
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                text: navItem.modelData.label
                                color: navItem.active ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.bold: navItem.active
                                wrapMode: Text.NoWrap
                                elide: Text.ElideRight
                                verticalAlignment: Text.AlignVCenter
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
            }
        }

        // --- Версія ---
        Text {
            Layout.fillWidth: true
            Layout.topMargin: 8
            horizontalAlignment: Text.AlignHCenter
            text: "QuickShellUA v" + AppVersion.displayVersion
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 10
            elide: Text.ElideRight
        }
    }
}
