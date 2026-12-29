import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Quickshell.Hyprland
import ".."

// ============================================================================
// WorkspaceProfilesPage — окрема вкладка «Профілі» у розділі «Панель і простір».
// Дозволяє налаштовувати 3 профілі робочих столів для Super+Tab → Профілі:
// іконку, назву, список програм (Стіл 1–10, Команда, Тихий запуск) і швидкий
// тестовий запуск прямо з налаштувань. 0.0% idle CPU/GPU.
// ============================================================================
Item {
    id: profilesRoot
    anchors.fill: parent
    Layout.fillWidth: true
    Layout.fillHeight: true

    property int activeProfileIdx: 0
    property string launchStatus: ""
    property bool launchStatusOk: true

    readonly property var profilesList: Config.workspaceProfiles || []
    readonly property var currentProfile: profilesList[Math.max(0, Math.min(profilesList.length - 1, activeProfileIdx))] || null
    readonly property var currentApps: currentProfile && Array.isArray(currentProfile.apps) ? currentProfile.apps : []

    function launchProfile(profile) {
        if (!profile) return
        var apps = Array.isArray(profile.apps) ? profile.apps : []
        var validApps = []
        for (var i = 0; i < apps.length; ++i) {
            if (apps[i] && String(apps[i].cmd || "").trim() !== "")
                validApps.push(apps[i])
        }
        if (validApps.length === 0) {
            profilesRoot.launchStatusOk = false
            profilesRoot.launchStatus = I18n.t("workspaceoverview.profile_empty_hint", { name: String(profile.name || "") })
            statusClearTimer.restart()
            return
        }
        var cmds = []
        for (var j = 0; j < validApps.length; ++j) {
            var a = validApps[j]
            var ws = Math.max(1, Math.min(10, Math.round(Number(a.workspace) || 1)))
            var cmd = String(a.cmd).trim()
            var silentSuffix = a.silent === false ? "" : " silent"
            cmds.push("dispatch exec [workspace " + ws + silentSuffix + "] " + cmd)
        }
        if (HyprService.active && cmds.length > 0) {
            HyprService.batch(cmds)
        } else {
            for (var k = 0; k < validApps.length; ++k) {
                var ak = validApps[k]
                var wsk = Math.max(1, Math.min(10, Math.round(Number(ak.workspace) || 1)))
                var sfx = ak.silent === false ? "" : " silent"
                Hyprland.dispatch("exec [workspace " + wsk + sfx + "] " + String(ak.cmd).trim())
            }
        }
        profilesRoot.launchStatusOk = true
        profilesRoot.launchStatus = I18n.t("workspaceoverview.profile_launched", {
            name: String(profile.name || ""),
            count: validApps.length
        })
        statusClearTimer.restart()
    }

    Timer {
        id: statusClearTimer
        interval: 3200
        repeat: false
        onTriggered: profilesRoot.launchStatus = ""
    }

    Flickable {
        id: pageScroll
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentCol.implicitHeight + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
            contentItem: Rectangle {
                implicitWidth: 4
                radius: 2
                color: Theme.textMuted
                opacity: 0.4
            }
        }

        ColumnLayout {
            id: contentCol
            width: Math.min(pageScroll.width - 48, 680)
            x: Math.round((pageScroll.width - width) * 0.5)
            y: 12
            spacing: Theme.spaceLg

            SettingsPageHeader {
                title: I18n.t("settings.panelpage.ws_profiles_title")
                subtitle: I18n.t("settings.panelpage.ws_profiles_hint")
            }

            SettingsSearchAnchor { settingId: "panel.workspace_profiles" }

            // ---- 3 сегментовані кнопки вибору профілю ----
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Repeater {
                    model: profilesRoot.profilesList

                    delegate: Rectangle {
                        id: profTab
                        required property var modelData
                        required property int index
                        readonly property bool active: profilesRoot.activeProfileIdx === index
                        readonly property int appCount: {
                            var arr = modelData && Array.isArray(modelData.apps) ? modelData.apps : []
                            var cnt = 0
                            for (var i = 0; i < arr.length; ++i) {
                                if (arr[i] && String(arr[i].cmd || "").trim() !== "") cnt++
                            }
                            return cnt
                        }

                        Layout.fillWidth: true
                        Layout.preferredHeight: 42
                        radius: Theme.radiusMd
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                            : (profTabMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                        border.width: 1
                        border.color: active ? Theme.accent : Theme.softBorder

                        Behavior on color {
                            enabled: Theme.animEnabled
                            ColorAnimation { duration: Theme.animFast }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 8

                            Text {
                                text: String(profTab.modelData.icon || "󰍹")
                                color: profTab.active ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }

                            Text {
                                Layout.fillWidth: true
                                text: String(profTab.modelData.name || profTab.modelData.id)
                                color: profTab.active ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.weight: profTab.active ? Font.DemiBold : Font.Normal
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                visible: profTab.appCount > 0
                                Layout.preferredHeight: 18
                                Layout.preferredWidth: Math.max(18, cntTxt.implicitWidth + 8)
                                radius: 9
                                color: profTab.active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                                    : Theme.bgSurface

                                Text {
                                    id: cntTxt
                                    anchors.centerIn: parent
                                    text: String(profTab.appCount)
                                    color: profTab.active ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        MouseArea {
                            id: profTabMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                profilesRoot.activeProfileIdx = profTab.index
                                profilesRoot.launchStatus = ""
                            }
                        }
                    }
                }
            }

            // ---- Картка редагування обраного профілю ----
            SettingsCard {
                visible: profilesRoot.currentProfile !== null
                title: profilesRoot.currentProfile ? String(profilesRoot.currentProfile.name || "") : ""
                listMode: true

                // Рядок іконки та назви
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: metaRow.implicitHeight + 24
                    color: "transparent"

                    RowLayout {
                        id: metaRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        spacing: 10

                        Text {
                            text: I18n.t("settings.panelpage.ws_profile_icon")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                        }

                        TextField {
                            Layout.preferredWidth: 50
                            Layout.preferredHeight: 32
                            horizontalAlignment: Text.AlignHCenter
                            text: profilesRoot.currentProfile ? String(profilesRoot.currentProfile.icon || "") : ""
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 15
                            background: Rectangle {
                                radius: 8
                                color: Theme.bgSurface
                                border.width: 1
                                border.color: parent.activeFocus ? Theme.accent : Theme.softBorder
                            }
                            onEditingFinished: {
                                if (profilesRoot.currentProfile)
                                    Config.setWorkspaceProfileProp(profilesRoot.currentProfile.id, "icon", text)
                            }
                        }

                        Text {
                            Layout.leftMargin: 6
                            text: I18n.t("settings.panelpage.ws_profile_name")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                        }

                        TextField {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            text: profilesRoot.currentProfile ? String(profilesRoot.currentProfile.name || "") : ""
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            leftPadding: 10
                            rightPadding: 10
                            background: Rectangle {
                                radius: 8
                                color: Theme.bgSurface
                                border.width: 1
                                border.color: parent.activeFocus ? Theme.accent : Theme.softBorder
                            }
                            onEditingFinished: {
                                if (profilesRoot.currentProfile && text.trim() !== "")
                                    Config.setWorkspaceProfileProp(profilesRoot.currentProfile.id, "name", text)
                            }
                        }
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spaceLg
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.softBorder
                        opacity: 0.7
                    }
                }

                // Список програм профілю
                Repeater {
                    model: profilesRoot.currentApps

                    delegate: Rectangle {
                        id: appRowWrap
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        implicitHeight: 54
                        color: "transparent"

                        RowLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: Theme.spaceLg
                            anchors.rightMargin: Theme.spaceLg
                            spacing: 8

                            ComboBox {
                                Layout.preferredWidth: 78
                                Layout.preferredHeight: 32
                                model: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
                                currentIndex: Math.max(0, Math.min(9, Number(appRowWrap.modelData.workspace || 1) - 1))
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                onActivated: {
                                    if (profilesRoot.currentProfile)
                                        Config.setWorkspaceProfileAppProp(profilesRoot.currentProfile.id, appRowWrap.index, "workspace", currentIndex + 1)
                                }
                                background: Rectangle {
                                    radius: 8
                                    color: Theme.bgSurface
                                    border.width: 1
                                    border.color: Theme.softBorder
                                }
                                contentItem: Text {
                                    text: I18n.t("settings.panelpage.ws_short") + " " + (parent.currentIndex + 1)
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    verticalAlignment: Text.AlignVCenter
                                    leftPadding: 10
                                }
                            }

                            TextField {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                text: String(appRowWrap.modelData.cmd || "")
                                placeholderText: I18n.t("settings.panelpage.ws_profile_cmd_placeholder")
                                placeholderTextColor: Theme.textMuted
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                leftPadding: 10
                                rightPadding: 10
                                background: Rectangle {
                                    radius: 8
                                    color: Theme.bgSurface
                                    border.width: 1
                                    border.color: parent.activeFocus ? Theme.accent : Theme.softBorder
                                }
                                onEditingFinished: {
                                    if (profilesRoot.currentProfile)
                                        Config.setWorkspaceProfileAppProp(profilesRoot.currentProfile.id, appRowWrap.index, "cmd", text)
                                }
                            }

                            // Перемикач «Тихий запуск»
                            Rectangle {
                                id: silentChip
                                Layout.preferredHeight: 32
                                Layout.preferredWidth: silentTxt.implicitWidth + 18
                                radius: 8
                                color: appRowWrap.modelData.silent !== false
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                    : Theme.bgSurface
                                border.width: 1
                                border.color: appRowWrap.modelData.silent !== false ? Theme.accent : Theme.softBorder

                                Text {
                                    id: silentTxt
                                    anchors.centerIn: parent
                                    text: I18n.t("settings.panelpage.ws_profile_silent")
                                    color: appRowWrap.modelData.silent !== false ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (profilesRoot.currentProfile) {
                                            Config.setWorkspaceProfileAppProp(
                                                profilesRoot.currentProfile.id,
                                                appRowWrap.index,
                                                "silent",
                                                appRowWrap.modelData.silent === false
                                            )
                                        }
                                    }
                                }
                            }

                            // Кнопка видалення рядка
                            Rectangle {
                                Layout.preferredWidth: 32
                                Layout.preferredHeight: 32
                                radius: 8
                                color: delMa.containsMouse
                                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                                    : "transparent"
                                border.width: 1
                                border.color: delMa.containsMouse ? Theme.accentRed : Theme.softBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅖"
                                    color: delMa.containsMouse ? Theme.accentRed : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: delMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (profilesRoot.currentProfile)
                                            Config.removeWorkspaceProfileApp(profilesRoot.currentProfile.id, appRowWrap.index)
                                    }
                                }
                            }
                        }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spaceLg
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.softBorder
                            opacity: 0.7
                        }
                    }
                }

                // Порожній стан
                Rectangle {
                    visible: profilesRoot.currentApps.length === 0
                    Layout.fillWidth: true
                    implicitHeight: 54
                    color: "transparent"

                    Text {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        text: I18n.t("settings.panelpage.ws_profile_empty")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spaceLg
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.softBorder
                        opacity: 0.7
                    }
                }

                // Нижній рядок дій: статус + Запустити профіль + Додати програму
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 56
                    color: "transparent"

                    RowLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: profilesRoot.launchStatus
                            color: profilesRoot.launchStatusOk ? Theme.accentGreen : Theme.accentYellow
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }

                        StudioButton {
                            label: I18n.t("settings.panelpage.ws_profile_launch")
                            primary: false
                            onClicked: profilesRoot.launchProfile(profilesRoot.currentProfile)
                        }

                        StudioButton {
                            label: "+ " + I18n.t("settings.panelpage.ws_profile_add_app")
                            primary: true
                            onClicked: {
                                if (!profilesRoot.currentProfile) return
                                var nextWs = profilesRoot.currentApps.length + 1
                                Config.addWorkspaceProfileApp(
                                    profilesRoot.currentProfile.id,
                                    Math.min(10, nextWs),
                                    "",
                                    nextWs > 1
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
