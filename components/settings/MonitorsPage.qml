import QtQuick
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "." 
import ".."

Item {
    id: root
    anchors.fill: parent
    Layout.fillWidth: true
    Layout.fillHeight: true

    property var manager: displayManager
    readonly property bool multi: manager && manager.draft ? manager.draft.length > 1 : false

    MonitorManager { id: displayManager }

    component ActionButton: Rectangle {
        id: ab
        property string label: ""
        property string icon: ""
        property bool primary: false
        property bool danger: false
        property bool enabled: true
        signal clicked()
        implicitWidth: abRow.implicitWidth + 22
        implicitHeight: 32
        radius: Theme.radiusSm
        opacity: enabled ? 1 : 0.45
        color: primary
            ? (abMa.containsMouse && enabled ? Theme.accentHover : Theme.accent)
            : (abMa.containsMouse && enabled ? Theme.glassCardHover : Theme.glassBg)
        border.color: primary ? Theme.accent : (danger ? Theme.accentRed : Theme.glassBorder)
        border.width: 1
        Behavior on color { ColorAnimation { duration: Theme.animFast } }

        RowLayout {
            id: abRow
            anchors.centerIn: parent
            spacing: 6
            Text {
                visible: ab.icon.length > 0
                text: ab.icon
                color: ab.primary ? Theme.textDark : (ab.danger ? Theme.accentRed : Theme.accent)
                font.family: Theme.fontMono
                font.pixelSize: 12
            }
            Text {
                text: ab.label
                color: ab.primary ? Theme.textDark : (ab.danger ? Theme.accentRed : Theme.text)
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }
        }
        MouseArea {
            id: abMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: ab.enabled
            cursorShape: ab.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: ab.clicked()
        }
    }

    Flickable {
        id: pageFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: pageColumn.implicitHeight + 36
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: pageColumn
            x: 20
            y: 18
            width: pageFlick.width - 40
            spacing: 12

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: I18n.t("settingssidebar.displays")
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 22
                        font.bold: true
                    }
                    Text {
                        Layout.fillWidth: true
                        text: {
                            if (!root.manager) return ""
                            if (root.manager.loading) return I18n.t("settings.monitorspage.loading_display_data")
                            return I18n.t("settings.monitorspage.active_summary", {
                                active: root.manager.activeCount(root.manager.draft),
                                total: root.manager.draft.length,
                                primary: root.manager.draftPrimary
                                    || I18n.t("wallpaperpicker.not_selected")
                            })
                        }
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }
                Rectangle {
                    visible: root.manager && root.manager.dirty
                    implicitWidth: draftTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 12
                    color: Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.16)
                    border.color: Theme.accentYellow
                    Text {
                        id: draftTxt
                        anchors.centerIn: parent
                        text: I18n.t("settings.keyboardpage.unsaved_changes")
                        color: Theme.accentYellow
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                    }
                }
            }

            // Confirmation banner
            Rectangle {
                Layout.fillWidth: true
                visible: root.manager.pendingConfirm
                implicitHeight: confirmRow.implicitHeight + 22
                radius: Theme.radiusMd
                color: Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.13)
                border.color: Theme.accentYellow
                border.width: 1

                RowLayout {
                    id: confirmRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 10
                    Text {
                        text: "󰀪"
                        color: Theme.accentYellow
                        font.family: Theme.fontMono
                        font.pixelSize: 18
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("settings.monitorspage.confirm_new_configuration", {
                                seconds: root.manager.confirmSeconds
                            })
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                        Text {
                            text: I18n.t("settings.monitorspage.if_the_picture_disappeared_or_became_uncomfo")
                            color: Theme.textMuted
                            font.pixelSize: 10
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }
                    }
                    ActionButton {
                        label: I18n.t("settings.monitorspage.revert")
                        icon: "󰕌"
                        danger: true
                        onClicked: root.manager.rollbackPending("settings.monitorspage.previous_configuration_restored")
                    }
                    ActionButton {
                        label: I18n.t("palette.commandpalette.confirm")
                        icon: "󰄬"
                        primary: true
                        onClicked: root.manager.confirmApply()
                    }
                }
            }

            // Action bar
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: actionsFlow.implicitHeight + 20
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                Flow {
                    id: actionsFlow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 8

                    ActionButton {
                        label: I18n.t("settings.monitorspage.auto_arrange")
                        icon: "󰒺"
                        enabled: !root.manager.pendingConfirm && !root.manager.applying && !root.manager.rollbackActive
                        onClicked: root.manager.autoArrangeDraft()
                    }
                    ActionButton {
                        label: I18n.t("settings.colorpickerpopup.apply")
                        icon: "󰄬"
                        primary: true
                        enabled: root.manager.dirty && !root.manager.pendingConfirm
                                 && !root.manager.applying && !root.manager.rollbackActive
                                 && root.manager.validationError.length === 0
                        onClicked: root.manager.applyDraft()
                    }
                    ActionButton {
                        label: I18n.t("wifimenu.cancel")
                        icon: "󰕌"
                        enabled: root.manager.dirty && !root.manager.pendingConfirm
                                 && !root.manager.applying && !root.manager.rollbackActive
                        onClicked: root.manager.cancelDraft()
                    }
                    ActionButton {
                        label: I18n.t("settings.displaysettingspanel.make_primary")
                        icon: "󰍹"
                        enabled: root.manager.selectedMonitor !== null
                                 && !root.manager.selectedMonitor.disabled
                                 && !root.manager.pendingConfirm
                                 && root.manager.draftPrimary !== root.manager.selectedMonitor.name
                        onClicked: root.manager.setDraftPrimary(root.manager.selectedMonitor.name)
                    }
                    ActionButton {
                        label: I18n.t("settings.monitorspage.restore_previous_configuration")
                        icon: "󰁯"
                        enabled: root.manager.previousAvailable && !root.manager.pendingConfirm
                                 && !root.manager.applying && !root.manager.rollbackActive
                        onClicked: root.manager.restorePrevious()
                    }
                }
            }

            // Validation / status line
            Text {
                Layout.fillWidth: true
                visible: root.manager.validationError.length > 0
                text: "⚠ " + root.manager.validationError
                color: Theme.accentRed
                font.family: Theme.fontUi
                font.pixelSize: 11
                wrapMode: Text.WordWrap
            }
            Text {
                Layout.fillWidth: true
                visible: root.manager.applyStatus.length > 0 || root.manager.applyError.length > 0
                text: root.manager.applyError.length > 0
                      ? root.manager.applyError : root.manager.applyStatus
                color: root.manager.applyError.length > 0 ? Theme.accentRed : Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                wrapMode: Text.WordWrap
            }

            // Selector chips (also include disabled displays)
            Text {
                text: I18n.t("settings.monitorspage.displays")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
                font.bold: true
                font.letterSpacing: 1.0
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: root.manager.draft || []
                    delegate: Rectangle {
                        id: chip
                        required property var modelData
                        readonly property bool selected: root.manager.selectedMonitor
                            && root.manager.selectedMonitor.name === modelData.name
                        readonly property bool primary: root.manager.draftPrimary === modelData.name
                        implicitWidth: chipRow.implicitWidth + 20
                        implicitHeight: 30
                        radius: 15
                        color: selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                            : Theme.glassBg
                        border.color: selected ? Theme.accent : (primary ? Theme.accentSecondary : Theme.glassBorder)
                        border.width: selected ? 2 : 1
                        opacity: modelData.disabled ? 0.55 : 1

                        RowLayout {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                text: modelData.name
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.bold: true
                            }
                            Text {
                                visible: chip.primary
                                text: "●"
                                color: Theme.accentSecondary
                                font.pixelSize: 9
                            }
                            Text {
                                visible: chip.modelData.disabled
                                text: I18n.t("palette.commandpalette.disabled")
                                color: Theme.accentRed
                                font.pixelSize: 9
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.manager.selectMonitor(chip.modelData.name)
                        }
                    }
                }
            }

            // Monitor schematic
            DisplayCanvas {
                Layout.fillWidth: true
                Layout.preferredHeight: 300
                manager: root.manager
                visible: root.manager.draft && root.manager.draft.length > 0
                onSelectRequested: function(name) { root.manager.selectMonitor(name) }
            }

            // No monitors
            Text {
                visible: root.manager.monitors && root.manager.monitors.length === 0 && !root.manager.loading
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: I18n.t("settings.monitorspage.no_monitors_detected")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 13
            }

            // Settings of selected monitor
            DisplaySettingsPanel {
                Layout.fillWidth: true
                manager: root.manager
                monitor: root.manager.selectedMonitor
            }

            // Existing multi-monitor TopBar mode remains available.
            Rectangle {
                visible: root.manager.draft && root.manager.draft.length > 1
                Layout.fillWidth: true
                implicitHeight: multiRow.implicitHeight + 20
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Config.monitorsMultiMonitorMode ? Theme.accent : Theme.glassBorder
                border.width: 1

                RowLayout {
                    id: multiRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 10
                    ToggleTile {
                        Layout.fillWidth: true
                        icon: "󰍹"
                        title: I18n.t("settings.monitorspage.multiple_monitor_mode")
                        subtitle: I18n.t("settings.monitorspage.pin_topbar_to_the_primary_display")
                        active: Config.monitorsMultiMonitorMode
                        onClicked: Config.setProp("Monitors.multiMonitorMode", !Config.monitorsMultiMonitorMode)
                    }
                    Text {
                        text: Config.monitorsMultiMonitorMode
                              ? I18n.t("settings.monitorspage.topbar_value", {
                                value: Config.monitorsPrimary || I18n.t("wallpaperpicker.not_selected")
                            })
                              : I18n.t("settings.monitorspage.topbar_follows_focus")
                        color: Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }
            }
        }
    }
}
