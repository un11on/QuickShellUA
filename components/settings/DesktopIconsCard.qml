import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "."

// ============================================================================
// DesktopIconsCard — Settings card for Interactive Desktop Icons in WidgetsPage.
// Controls enabled (unloads layer + inotify watcher when off), icon size,
// sort mode, show hidden files, image thumbnails, and reset grid layout.
// ============================================================================
SettingsCard {
    id: card

    title: I18n.t("desktopIcons.card_title")
    hint: DesktopIconsService.desktopDir.length > 0
        ? DesktopIconsService.desktopDir
        : ""

    SettingsSearchAnchor {
        settingId: "widgets.desktop_icons"
    }

    component OptionChip: Rectangle {
        id: chip
        property string label: ""
        property bool active: false
        signal clicked()

        implicitHeight: 28
        implicitWidth: Math.max(58, chipTxt.implicitWidth + 18)
        Layout.preferredHeight: implicitHeight
        Layout.preferredWidth: implicitWidth
        radius: 8
        color: chip.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            : (chipMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface)
        border.width: Theme.hairline
        border.color: chip.active ? Theme.accent : Theme.softBorder

        Text {
            id: chipTxt
            anchors.centerIn: parent
            text: chip.label
            color: chip.active ? Theme.accent : Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 11
            font.weight: chip.active ? Font.DemiBold : Font.Normal
        }

        MouseArea {
            id: chipMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    SettingsToggleRow {
        icon: "󰍹"
        title: I18n.t("desktopIcons.enable_title")
        subtitle: I18n.t("desktopIcons.enable_desc")
        checked: Config.desktopIconsEnabled
        onToggled: function(v) { Config.setProp("DesktopIcons.enabled", v) }
    }

    ColumnLayout {
        visible: Config.desktopIconsEnabled
        Layout.fillWidth: true
        spacing: Theme.spaceMd

        Rectangle {
            Layout.fillWidth: true
            height: Theme.hairline
            color: Theme.softBorder
            opacity: 0.7
        }

        // Icon size
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                Layout.fillWidth: true
                text: I18n.t("desktopIcons.size_title")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 12
                font.weight: Theme.fontWeightMedium
            }

            OptionChip {
                label: I18n.t("desktopIcons.size_compact")
                active: Config.desktopIconsSize === "compact"
                onClicked: Config.setProp("DesktopIcons.iconSize", "compact")
            }
            OptionChip {
                label: I18n.t("desktopIcons.size_normal")
                active: Config.desktopIconsSize === "normal"
                onClicked: Config.setProp("DesktopIcons.iconSize", "normal")
            }
            OptionChip {
                label: I18n.t("desktopIcons.size_large")
                active: Config.desktopIconsSize === "large"
                onClicked: Config.setProp("DesktopIcons.iconSize", "large")
            }
        }

        // Sort mode
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Text {
                Layout.fillWidth: true
                text: I18n.t("desktopIcons.sort_title")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 12
                font.weight: Theme.fontWeightMedium
            }

            Flow {
                spacing: 6
                Layout.maximumWidth: 380

                Repeater {
                    model: [
                        { id: "manual", key: "desktopIcons.sort_manual" },
                        { id: "name",   key: "desktopIcons.sort_name" },
                        { id: "date",   key: "desktopIcons.sort_date" },
                        { id: "type",   key: "desktopIcons.sort_type" },
                        { id: "size",   key: "desktopIcons.sort_size" }
                    ]
                    delegate: OptionChip {
                        required property var modelData
                        label: I18n.t(modelData.key)
                        active: Config.desktopIconsSortBy === modelData.id
                        onClicked: Config.setProp("DesktopIcons.sortBy", modelData.id)
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: Theme.hairline
            color: Theme.softBorder
            opacity: 0.7
        }

        SettingsToggleRow {
            icon: "󰋩"
            title: I18n.t("desktopIcons.thumbs_title")
            subtitle: I18n.t("desktopIcons.thumbs_desc")
            checked: Config.desktopIconsShowThumbnails
            onToggled: function(v) { Config.setProp("DesktopIcons.showThumbnails", v) }
        }

        SettingsToggleRow {
            icon: "󰈉"
            title: I18n.t("desktopIcons.hidden_title")
            subtitle: I18n.t("desktopIcons.hidden_desc")
            checked: Config.desktopIconsShowHidden
            onToggled: function(v) { Config.setProp("DesktopIcons.showHidden", v) }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            StudioButton {
                label: I18n.t("desktopIcons.open_folder_btn")
                primary: false
                onClicked: DesktopIconsService.openFileManager()
            }

            StudioButton {
                label: I18n.t("desktopIcons.reset_grid_btn")
                primary: false
                onClicked: DesktopIconsService.clearManualPositions()
            }

            Item { Layout.fillWidth: true }
        }
    }
}
