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
        enabled: true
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
            width: Math.min(pageFlick.width - 48, 680)
            x: Math.round((pageFlick.width - width) * 0.5)
            y: 12
            spacing: Theme.spaceLg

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

            // Read-only compositor hint when runtime monitor apply is unsupported
            Rectangle {
                Layout.fillWidth: true
                visible: root.manager && !root.manager.canApply
                implicitHeight: roRow.implicitHeight + 18
                radius: Theme.radiusMd
                color: Theme.bgSurface
                border.color: Theme.softBorder
                border.width: 1

                RowLayout {
                    id: roRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 9
                    spacing: 8
                    Text {
                        text: "󰋼"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 15
                    }
                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("settings.monitorspage.readonly_compositor_hint")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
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
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                        Text {
                            text: I18n.t("settings.monitorspage.if_the_picture_disappeared_or_became_uncomfo")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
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
                        enabled: root.manager.canApply
                                 && root.manager.dirty && !root.manager.pendingConfirm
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
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
                wrapMode: Text.WordWrap
            }

            // Selector chips (also include disabled displays)
            Text {
                text: I18n.t("settings.monitorspage.displays")
                SettingsSearchAnchor { settingId: "monitors.displays" }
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
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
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
                        SettingsSearchAnchor { settingId: "monitors.multimonitor" }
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

            // ================================================================
            // Lock Screen (built-in WlSessionLock + Wayland IdleMonitor)
            // ================================================================
            Rectangle {
                id: lockCard
                Layout.fillWidth: true
                implicitHeight: lockCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                ColumnLayout {
                    id: lockCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 12

                    // Card Header + "Lock now" button
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: "󰌾"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 16
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.lock_screen_title")
                                SettingsSearchAnchor { settingId: "monitors.lockscreen" }
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.bold: true
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.lock_screen_desc")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }

                        Rectangle {
                            height: 30
                            width: lockNowRow.implicitWidth + 18
                            radius: Theme.radiusSm
                            opacity: Config.lockScreenEnabled ? 1.0 : 0.45
                            color: (Config.lockScreenEnabled && lockNowMa.containsMouse)
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                            border.color: Theme.accent
                            border.width: 1

                            RowLayout {
                                id: lockNowRow
                                anchors.centerIn: parent
                                spacing: 6
                                Text {
                                    text: "󰌾"
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }
                                Text {
                                    text: I18n.t("settings.monitorspage.lock_now")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                            }

                            MouseArea {
                                id: lockNowMa
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: Config.lockScreenEnabled
                                cursorShape: Config.lockScreenEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: LockService.lock()
                            }
                        }
                    }

                    // Toggle 1: Built-in lock screen enabled
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.lock_builtin_label")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                            }
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.lock_builtin_hint")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }

                        SolarSwitch {
                            checked: Config.lockScreenEnabled
                            onToggled: Config.setProp("LockScreen.enabled", !Config.lockScreenEnabled)
                        }
                    }

                    // Sub-settings (dimmed when built-in lock screen is disabled)
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        opacity: Config.lockScreenEnabled ? 1.0 : 0.45
                        enabled: Config.lockScreenEnabled

                        // Auto-lock timeout label + current value
                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.lock_timeout_label")
                                SettingsSearchAnchor { settingId: "monitors.lock_timeout,monitors.lock_suspend" }
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                            }
                            Text {
                                text: Config.lockScreenTimeoutSec <= 0
                                    ? I18n.t("settings.monitorspage.lock_timeout_never")
                                    : I18n.t("settings.monitorspage.lock_timeout_min_value", {
                                        count: Math.max(1, Math.round(Config.lockScreenTimeoutSec / 60))
                                    })
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.bold: true
                            }
                        }

                        // Quick preset pills
                        Flow {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: [
                                    { sec: 0,    label: I18n.t("settings.monitorspage.lock_timeout_never") },
                                    { sec: 60,   label: I18n.t("settings.monitorspage.lock_timeout_min_value", { count: 1 }) },
                                    { sec: 180,  label: I18n.t("settings.monitorspage.lock_timeout_min_value", { count: 3 }) },
                                    { sec: 300,  label: I18n.t("settings.monitorspage.lock_timeout_min_value", { count: 5 }) },
                                    { sec: 600,  label: I18n.t("settings.monitorspage.lock_timeout_min_value", { count: 10 }) },
                                    { sec: 900,  label: I18n.t("settings.monitorspage.lock_timeout_min_value", { count: 15 }) },
                                    { sec: 1800, label: I18n.t("settings.monitorspage.lock_timeout_min_value", { count: 30 }) }
                                ]
                                delegate: Rectangle {
                                    id: pill
                                    required property var modelData
                                    readonly property bool active: Config.lockScreenTimeoutSec === modelData.sec
                                    height: 26
                                    width: pillText.implicitWidth + 18
                                    radius: 13
                                    color: active
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                                        : (pillMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                                    border.color: active ? Theme.accent : Theme.softBorder
                                    border.width: 1

                                    Text {
                                        id: pillText
                                        anchors.centerIn: parent
                                        text: pill.modelData.label
                                        color: pill.active ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        font.bold: pill.active
                                    }

                                    MouseArea {
                                        id: pillMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setProp("LockScreen.timeoutSec", pill.modelData.sec)
                                    }
                                }
                            }
                        }

                        // Custom timeout slider (0..60 min)
                        StyledSlider {
                            Layout.fillWidth: true
                            from: 0
                            to: 60
                            stepSize: 1
                            value: Math.round(Config.lockScreenTimeoutSec / 60)
                            onMoved: Config.setProp("LockScreen.timeoutSec", Math.round(value) * 60)
                        }

                        // Toggle 2: Lock before sleep
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 2
                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.monitorspage.lock_on_suspend_label")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 12
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.monitorspage.lock_on_suspend_hint")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                    wrapMode: Text.WordWrap
                                }
                            }
                            SolarSwitch {
                                checked: Config.lockScreenOnSuspend
                                onToggled: Config.setProp("LockScreen.lockOnSuspend", !Config.lockScreenOnSuspend)
                            }
                        }

                        // Toggle 3: Skip auto-lock in fullscreen
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 2
                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.monitorspage.lock_inhibit_fs_label")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 12
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.monitorspage.lock_inhibit_fs_hint")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                    wrapMode: Text.WordWrap
                                }
                            }
                            SolarSwitch {
                                checked: Config.lockScreenInhibitFullscreen
                                onToggled: Config.setProp("LockScreen.inhibitFullscreen", !Config.lockScreenInhibitFullscreen)
                            }
                        }

                        // DPMS Screen-Off Timeout
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 2
                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.monitorspage.dpms_timeout_label")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 12
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.monitorspage.dpms_timeout_hint")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                    wrapMode: Text.WordWrap
                                }
                            }
                            RowLayout {
                                spacing: 4
                                Repeater {
                                    model: [
                                        { sec: 0, label: I18n.t("settings.monitorspage.dpms_off") },
                                        { sec: 300, label: "5m" },
                                        { sec: 600, label: "10m" },
                                        { sec: 900, label: "15m" }
                                    ]
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool sel: Number((Config.settings.LockScreen || {}).dpmsTimeoutSec || 0) === modelData.sec
                                        height: 26
                                        implicitWidth: dpmsLbl.implicitWidth + 14
                                        radius: 7
                                        color: sel ? Theme.accent : Theme.bgSurface
                                        border.width: 1
                                        border.color: sel ? Theme.accent : Theme.glassBorder
                                        Text {
                                            id: dpmsLbl
                                            anchors.centerIn: parent
                                            text: parent.modelData.label
                                            color: parent.sel ? Theme.bgCrust : Theme.text
                                            font.family: Theme.fontMono
                                            font.pixelSize: 10
                                            font.bold: parent.sel
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Config.setProp("LockScreen.dpmsTimeoutSec", parent.modelData.sec)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ================================================================
            // Night Light (Native Hyprland CTM Control v1)
            // ================================================================
            Rectangle {
                id: nightLightCard
                Layout.fillWidth: true
                implicitHeight: nlCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: CtrlService.nightLightEnabled ? Theme.accent : Theme.glassBorder
                border.width: 1

                readonly property var nlCfg: Config.settings && Config.settings.NightLight ? Config.settings.NightLight : ({})
                readonly property int nlTemp: Number(nlCfg.temperature || CtrlService.nightLightTemperature || 4500)

                function applyNl(patch) {
                    if (patch.enabled !== undefined) Config.setProp("NightLight.enabled", patch.enabled)
                    if (patch.temperature !== undefined) Config.setProp("NightLight.temperature", patch.temperature)
                    if (patch.scheduleEnabled !== undefined) Config.setProp("NightLight.scheduleEnabled", patch.scheduleEnabled)
                    if (patch.pauseOnFullscreen !== undefined) Config.setProp("NightLight.pauseOnFullscreen", patch.pauseOnFullscreen)
                    CtrlService.nightLightSet(patch)
                }

                ColumnLayout {
                    id: nlCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: "󰖔"
                            color: CtrlService.nightLightEnabled ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 16
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.night_light_title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.bold: true
                            }
                            Text {
                                Layout.fillWidth: true
                                text: CtrlService.nightLightBlocked
                                    ? I18n.t("settings.monitorspage.night_light_blocked")
                                    : I18n.t("settings.monitorspage.night_light_desc")
                                color: CtrlService.nightLightBlocked ? Theme.accentRed : Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }

                        SolarSwitch {
                            checked: CtrlService.nightLightEnabled
                            onToggled: nightLightCard.applyNl({ enabled: !CtrlService.nightLightEnabled })
                        }
                    }

                    // Temperature slider (2000K..6500K)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Text {
                            text: I18n.t("settings.monitorspage.night_light_temp")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                        }
                        StyledSlider {
                            Layout.fillWidth: true
                            from: 2000
                            to: 6500
                            stepSize: 100
                            value: nightLightCard.nlTemp
                            onMoved: nightLightCard.applyNl({ temperature: Math.round(value) })
                        }
                        Text {
                            text: nightLightCard.nlTemp + "K"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.bold: true
                            Layout.preferredWidth: 48
                            horizontalAlignment: Text.AlignRight
                        }
                    }

                    // Schedule & Fullscreen pause toggles
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 16
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.night_light_schedule")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                            SolarSwitch {
                                checked: nightLightCard.nlCfg.scheduleEnabled === true
                                onToggled: nightLightCard.applyNl({ scheduleEnabled: !(nightLightCard.nlCfg.scheduleEnabled === true) })
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.monitorspage.night_light_pause_fs")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                            SolarSwitch {
                                checked: nightLightCard.nlCfg.pauseOnFullscreen !== false
                                onToggled: nightLightCard.applyNl({ pauseOnFullscreen: !(nightLightCard.nlCfg.pauseOnFullscreen !== false) })
                            }
                        }
                    }
                }
            }

            // ================================================================
            // External Monitors DDC/CI Brightness
            // ================================================================
            Rectangle {
                id: ddcCard
                Layout.fillWidth: true
                implicitHeight: ddcCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                ColumnLayout {
                    id: ddcCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Text {
                            text: "󰍹"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 16
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            Text {
                                text: I18n.t("settings.monitorspage.ddc_title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.bold: true
                            }
                            Text {
                                text: CtrlService.ddcPermissionHint !== ""
                                    ? CtrlService.ddcPermissionHint
                                    : (CtrlService.externalDisplays.length > 0
                                        ? I18n.t("settings.monitorspage.ddc_found", { count: CtrlService.externalDisplays.length })
                                        : I18n.t("settings.monitorspage.ddc_empty"))
                                color: CtrlService.ddcPermissionHint !== "" ? Theme.accentRed : Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                                Layout.fillWidth: true
                            }
                        }
                        StudioButton {
                            label: I18n.t("settings.monitorspage.ddc_scan")
                            onClicked: CtrlService.brightnessList()
                        }
                    }

                    Repeater {
                        model: CtrlService.externalDisplays
                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 10
                            Text {
                                text: String(modelData.name || modelData.id || "DDC")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                Layout.preferredWidth: 140
                                elide: Text.ElideRight
                            }
                            StyledSlider {
                                Layout.fillWidth: true
                                from: 0
                                to: 100
                                stepSize: 1
                                value: Number(modelData.percent || 50)
                                onMoved: CtrlService.setExternalBrightness(modelData.bus, Math.round(value))
                            }
                            Text {
                                text: Math.round(Number(modelData.percent || 0)) + "%"
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                Layout.preferredWidth: 38
                                horizontalAlignment: Text.AlignRight
                            }
                        }
                    }
                }
            }
        }
    }
}
