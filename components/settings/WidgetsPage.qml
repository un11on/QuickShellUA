import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Quickshell
import ".."
import "../widgets"

Item {
    id: root
    anchors.fill: parent

    property string searchText: ""
    property string category: "All"
    property int activeTab: 0  // 0=Усі, 1=Системні, 2=Інструменти

    readonly property var tabSystemIds: ["system-monitor", "network-monitor", "battery", "storage-monitor", "system-uptime", "workspace-overview"]
    readonly property var tabToolIds: ["clock", "calendar", "pomodoro", "quick-notes", "tasks", "audio-visualizer", "audio-visualizer-v2", "quick-launcher", "lyrics"]
    property string selectedInstanceId: WidgetManager.selectedInstanceId
    property var screenNames: {
        var result = []
        var screens = Quickshell.screens
        for (var i = 0; i < screens.length; ++i)
            result.push(screens[i].name)
        return result
    }

    function selectedScreen() {
        if (monitorCombo.currentIndex < 0 || monitorCombo.currentIndex >= root.screenNames.length)
            return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
        return WidgetManager.screenByName(root.screenNames[monitorCombo.currentIndex])
    }

    function filteredDefinitions() {
        var result = []
        var needle = root.searchText.trim().toLowerCase()
        var definitions = WidgetRegistry.definitions
        for (var i = 0; i < definitions.length; ++i) {
            var definition = definitions[i]
            // Tab filtering
            if (root.activeTab === 1 && root.tabSystemIds.indexOf(definition.id) < 0)
                continue
            if (root.activeTab === 2 && root.tabToolIds.indexOf(definition.id) < 0)
                continue
            // Category dropdown filtering
            if (root.category !== "All" && definition.category !== root.category)
                continue
            var haystack = (definition.name + " " + definition.description + " "
                    + definition.category + " " + WidgetRegistry.categoryLabel(definition.category)).toLowerCase()
            if (needle && haystack.indexOf(needle) < 0)
                continue
            result.push(definition)
        }
        return result
    }

    Flickable {
        id: page
        anchors.fill: parent
        contentWidth: width
        contentHeight: content.implicitHeight + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: content
            width: Math.max(200, Math.min(page.width - 48, 680))
            x: Math.round((page.width - width) * 0.5)
            y: 12
            spacing: Theme.spaceLg

            // Header + controls split cleanly so RowLayout implicitWidth never exceeds page.width
            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: content.width
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: I18n.t("settingssidebar.widgets")
                    color: Theme.text
                    font.pixelSize: 22
                    font.bold: true
                    font.family: Theme.fontFamily
                    elide: Text.ElideRight
                }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: I18n.t("settings.widgetspage.desktop_widget_catalog_and_positions")
                    color: Theme.textMuted
                    font.pixelSize: 11
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    elide: Text.ElideRight
                }

                Flow {
                    Layout.fillWidth: true
                    Layout.maximumWidth: content.width
                    spacing: 8

                    WidgetComboBox {
                        id: monitorCombo
                        model: root.screenNames
                        width: 148
                    }
                    WidgetButton {
                        text: I18n.t("settings.widgetspage.auto_layout_calm")
                        enabled: root.selectedScreen() !== null
                        onClicked: WidgetManager.autoLayoutCalmZones(root.selectedScreen())
                    }
                    WidgetButton {
                        text: WidgetManager.editScreenKey ? I18n.t("settings.widgetspage.finish_editing") : I18n.t("settings.widgetspage.edit_desktop")
                        tone: WidgetManager.editScreenKey ? "accent" : "normal"
                        enabled: root.selectedScreen() !== null
                        onClicked: {
                            if (WidgetManager.editScreenKey)
                                WidgetManager.endEdit()
                            else
                                WidgetManager.beginEdit(root.selectedScreen())
                        }
                    }
                }
            }

            Rectangle {
                visible: WidgetStorage.errorMessage.length > 0
                Layout.fillWidth: true
                implicitHeight: storageError.implicitHeight + 20
                radius: Theme.radiusMd
                color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.14)
                border.color: Theme.accentRed
                Text {
                    font.weight: Theme.fontWeightRegular
                    font.family: Theme.fontUi
                    id: storageError
                    anchors.fill: parent
                    anchors.margins: 10
                    text: WidgetStorage.errorMessage
                    color: Theme.accentRed
                    wrapMode: Text.WordWrap
                }
            }

            DesktopIconsCard {
                Layout.fillWidth: true
            }

            RowLayout {
                Layout.fillWidth: true
                WidgetTextField {
                    Layout.fillWidth: true
                    placeholderText: I18n.t("settings.widgetspage.search_widgets")
                    onTextChanged: root.searchText = text
                }
                WidgetComboBox {
                    model: WidgetRegistry.categoryOptions()
                    textRole: "label"
                    currentIndex: WidgetRegistry.categoryIndex(root.category)
                    Layout.preferredWidth: 170
                    onActivated: function(index) {
                        var options = WidgetRegistry.categoryOptions()
                        if (index >= 0 && index < options.length)
                            root.category = options[index].key
                    }
                }
            }

            Text { text: I18n.t("settings.widgetspage.catalog"); color: Theme.textMuted; font.pixelSize: 10; font.bold: true ; font.family: Theme.fontUi; SettingsSearchAnchor { settingId: "widgets.catalog" } }

            Flow {
                Layout.fillWidth: true
                spacing: 12

                Repeater {
                    model: root.filteredDefinitions()
                    delegate: Rectangle {
                        id: catalogCard
                        required property var modelData
                        width: Math.max(220, Math.min(300, (content.width - 24) / 3))
                        height: 190
                        radius: Theme.radiusLg
                        color: Theme.glassCard
                        border.color: cardMouse.containsMouse ? Theme.glassBorderHover : Theme.softBorder

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 14
                            spacing: 7
                            RowLayout {
                                Layout.fillWidth: true
                                Rectangle {
                                    width: 42; height: 42; radius: 13
                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                    Text {
                                        anchors.centerIn: parent
                                        text: catalogCard.modelData.icon
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 22
                                    }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Text { text: catalogCard.modelData.name; color: Theme.text; font.bold: true; font.pixelSize: 14 ; font.family: Theme.fontUi }
                                    Text { text: WidgetRegistry.categoryLabel(catalogCard.modelData.category); color: Theme.accent; font.pixelSize: 10 ; font.family: Theme.fontUi }
                                }
                            }
                            Text {
                                font.family: Theme.fontUi
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                text: catalogCard.modelData.description
                                color: Theme.textSub
                                wrapMode: Text.WordWrap
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                            }
                            Text {
                                text: catalogCard.modelData.defaultWidth + "×" + catalogCard.modelData.defaultHeight
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            WidgetButton {
                                Layout.fillWidth: true
                                text: I18n.t("settings.widgetspage.add_to_value", {
                                    target: monitorCombo.currentText
                                        || I18n.t("workspaceoverview.screen_2")
                                })
                                tone: "accent"
                                enabled: root.selectedScreen() !== null && WidgetStorage.writable
                                onClicked: WidgetManager.addWidget(catalogCard.modelData.id, root.selectedScreen())
                            }
                        }
                        MouseArea { id: cardMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                    }
                }
            }

            Text { text: I18n.t("settings.widgetspage.my_widgets"); color: Theme.textMuted; font.pixelSize: 10; font.bold: true ; font.family: Theme.fontUi; SettingsSearchAnchor { settingId: "widgets.instances" } }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: content.width
                spacing: 8

                Text {
                    font.weight: Theme.fontWeightRegular
                    font.family: Theme.fontFamily
                    visible: WidgetManager.instanceModel.count === 0
                    Layout.fillWidth: true
                    text: I18n.t("settings.widgetspage.no_widgets_added_yet")
                    color: Theme.textMuted
                    horizontalAlignment: Text.AlignHCenter
                    padding: 20
                }

                Repeater {
                    model: WidgetManager.instanceModel
                    delegate: Rectangle {
                        id: instanceCard
                        required property string instanceId
                        required property string widgetId
                        required property string screenName
                        required property bool instanceEnabled
                        required property var instanceSettings

                        readonly property var definition: WidgetRegistry.get(widgetId)

                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumWidth: content.width
                        implicitHeight: 62
                        radius: Theme.radiusMd
                        clip: true
                        color: WidgetManager.selectedInstanceId === instanceId ? Theme.glassCardActive : Theme.glassCard
                        border.color: WidgetManager.selectedInstanceId === instanceId ? Theme.glassBorderFocus : Theme.softBorder

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            Text {
                                text: instanceCard.definition ? instanceCard.definition.icon : "?"
                                color: Theme.accent
                                font.family: Theme.iconFont
                                font.pixelSize: 18
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 2
                                Text {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: instanceCard.definition ? instanceCard.definition.name : instanceCard.widgetId
                                    color: Theme.text
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightBold
                                    font.pixelSize: 13
                                    elide: Text.ElideRight
                                }
                                Text {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: instanceCard.screenName + " · " + instanceCard.instanceId + (instanceCard.definition ? "" : I18n.t("settings.widgetspage.unknown_type"))
                                    color: Theme.textMuted
                                    font.pixelSize: 9
                                    elide: Text.ElideMiddle
                                    font.family: Theme.fontFamily
                                }
                            }
                            WidgetComboBox {
                                model: root.screenNames
                                Layout.preferredWidth: 104
                                currentIndex: Math.max(0, model.indexOf(instanceCard.screenName))
                                onActivated: function(index) {
                                    WidgetManager.moveToScreen(instanceCard.instanceId,
                                                               WidgetManager.screenByName(model[index]))
                                }
                            }
                            WidgetSwitch {
                                checked: instanceCard.instanceEnabled
                                onToggled: WidgetManager.setEnabled(instanceCard.instanceId, checked)
                            }
                            WidgetButton {
                                text: I18n.t("settings.widgetspage.configure")
                                visible: instanceCard.definition !== null
                                onClicked: WidgetManager.selectedInstanceId = instanceCard.instanceId
                            }
                            WidgetButton {
                                text: I18n.t("clipboard.clipboardmanager.delete")
                                tone: "danger"
                                onClicked: WidgetManager.removeWidget(instanceCard.instanceId)
                            }
                        }
                    }
                }
            }

            Rectangle {
                visible: WidgetManager.selectedInstanceId.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.maximumWidth: content.width
                implicitHeight: settingsEditor.implicitHeight + 28
                radius: Theme.radiusLg
                clip: true
                color: Theme.glassCard
                border.color: Theme.glassBorderFocus

                WidgetSettingEditor {
                    id: settingsEditor
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    instanceId: WidgetManager.selectedInstanceId
                    definition: {
                        var record = WidgetManager.snapshot(instanceId)
                        return record ? WidgetRegistry.get(record.widgetId) : null
                    }
                }
            }

            Item { Layout.preferredHeight: 20 }
        }
    }
}
