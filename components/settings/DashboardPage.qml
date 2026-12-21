import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."
import "../widgets"

// DashboardPage — settings for the separate main Dashboard only.
// Control Center settings remain on their own pages.
Item {
    id: root

    readonly property var hotkeyOptions: [
        { combo: "CTRL + SHIFT + D", label: "Ctrl + Shift + D" },
        { combo: "SUPER + SHIFT + D", label: "Super + Shift + D" },
        { combo: "CTRL + ALT + D", label: "Ctrl + Alt + D" },
        { combo: "SUPER + ALT + D", label: "Super + Alt + D" },
        { combo: "", label: I18n.t("dashboard.hotkey_off") }
    ]
    readonly property var sizeOptions: [
        { key: "compact", label: I18n.t("dashboard.size_short_compact") },
        { key: "normal", label: I18n.t("dashboard.size_short_normal") },
        { key: "wide", label: I18n.t("dashboard.size_short_wide") },
        { key: "large", label: I18n.t("dashboard.size_short_large") }
    ]
    readonly property var layoutItems: Config.dashboardItems
    readonly property var absentDefinitions: {
        var items = Config.dashboardItems
        var present = {}
        for (var i = 0; i < items.length; ++i)
            present[items[i].id] = true
        var result = []
        var defs = DashboardRegistry.definitions
        for (var d = 0; d < defs.length; ++d) {
            if (!present[defs[d].id])
                result.push(defs[d])
        }
        return result
    }
    readonly property string hotkeyError: DashboardHotkey.lastError
    readonly property string hotkeySuccess: DashboardHotkey.lastSuccess

    function resetLayout() {
        Config.resetDashboardLayout()
    }

    component SectionTitle: Text {
        color: Theme.textMuted
        font.family: Theme.fontMono
        font.pixelSize: 10
        font.bold: true
        font.letterSpacing: 0.5
    }

    component SizeChip: Rectangle {
        id: chip
        property string label: ""
        property bool selected: false
        signal clicked()

        implicitWidth: 40
        implicitHeight: 26
        radius: 8
        color: chip.selected
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            : (chipMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface)
        border.color: chip.selected ? Theme.accent : (chipMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
        border.width: chip.selected ? 1.5 : 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        Text {
            anchors.centerIn: parent
            text: chip.label
            color: chip.selected ? Theme.accent : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 8
            font.bold: chip.selected
        }

        MouseArea {
            id: chipMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    component RowIconButton: Rectangle {
        id: iconBtn
        property string glyph: ""
        property bool danger: false
        signal clicked()

        implicitWidth: 26
        implicitHeight: 26
        radius: 8
        color: iconMa.containsMouse
            ? (iconBtn.danger ? Qt.rgba(Theme.cfgError.r, Theme.cfgError.g, Theme.cfgError.b, 0.16) : Theme.glassCardHover)
            : Theme.bgSurface
        border.color: iconMa.containsMouse
            ? (iconBtn.danger ? Theme.cfgError : Theme.glassBorderHover)
            : Theme.glassBorder
        border.width: 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        Text {
            anchors.centerIn: parent
            text: iconBtn.glyph
            color: iconBtn.danger && iconMa.containsMouse ? Theme.accentRed : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 12
            font.bold: true
        }

        MouseArea {
            id: iconMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: iconBtn.clicked()
        }
    }

    component InfoCard: Rectangle {
        id: card
        default property alias content: cardColumn.data
        property string title: ""

        Layout.fillWidth: true
        implicitHeight: cardColumn.implicitHeight + 30
        radius: Theme.radiusLg
        color: Theme.glassCard
        border.color: Theme.softBorder
        border.width: 1

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: parent.radius
            anchors.rightMargin: parent.radius
            height: 1
            color: Theme.topHighlight
        }

        ColumnLayout {
            id: cardColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 15
            spacing: 11

            SectionTitle {
                visible: card.title !== ""
                text: card.title
            }
        }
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
            x: 20
            y: 20
            width: pageScroll.width - 40
            spacing: 16

            Text {
                text: I18n.t("dashboard.settings_title")
                color: Theme.text
                font.pixelSize: 22
                font.bold: true
                font.family: Theme.fontMono
            }
            Text {
                Layout.fillWidth: true
                text: I18n.t("dashboard.settings_desc")
                color: Theme.textSub
                font.pixelSize: 12
                font.family: Theme.fontUi
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            // ===== General =====
            InfoCard {
                title: I18n.t("dashboard.settings_general")

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3
                        Text {
                            text: I18n.t("dashboard.settings_enable")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.bold: true
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("dashboard.settings_enable_hint")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                    }

                    WidgetSwitch {
                        checked: Config.dashboardEnabled
                        onCheckedChanged: {
                            if (checked !== Config.dashboardEnabled)
                                Config.setProp("Dashboard.enabled", checked)
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.glassBorder
                }

                Text {
                    text: I18n.t("dashboard.settings_hotkey")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                    font.bold: true
                }
                Text {
                    Layout.fillWidth: true
                    text: I18n.t("dashboard.settings_hotkey_hint")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 8
                    enabled: !DashboardHotkey.busy

                    Repeater {
                        model: root.hotkeyOptions

                        delegate: Rectangle {
                            id: hotkeyOption
                            required property var modelData
                            readonly property bool selected: (Config.dashboardHotkey || "") === modelData.combo

                            width: optionText.implicitWidth + 28
                            height: 36
                            radius: Theme.radiusMd
                            opacity: enabled ? 1 : 0.5
                            color: selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                : (optionMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface)
                            border.color: selected ? Theme.accent : (optionMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
                            border.width: selected ? 1.5 : 1

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                id: optionText
                                anchors.centerIn: parent
                                text: hotkeyOption.modelData.label
                                color: hotkeyOption.selected ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.bold: hotkeyOption.selected
                            }

                            MouseArea {
                                id: optionMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: DashboardHotkey.applyHotkey(hotkeyOption.modelData.combo)
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: root.hotkeyError !== ""
                    text: root.hotkeyError
                    color: Theme.accentRed
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }
                Text {
                    Layout.fillWidth: true
                    visible: root.hotkeySuccess !== "" && root.hotkeyError === ""
                    text: root.hotkeySuccess
                    color: Theme.accentGreen
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                }
            }

            // ===== Weather card =====
            InfoCard {
                title: I18n.t("dashboard.settings_weather")

                Text {
                    Layout.fillWidth: true
                    text: I18n.t("dashboard.settings_weather_hint")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    WidgetTextField {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 36
                        placeholderText: I18n.t("dashboard.settings_city_placeholder")
                        text: Config.dashboardWeatherCity
                        onTextEdited: Config.setProp("Dashboard.weatherCity", text)
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        text: I18n.t("dashboard.settings_unit")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        Layout.fillWidth: true
                    }

                    SizeChip {
                        label: I18n.t("dashboard.settings_celsius")
                        selected: Config.dashboardWeatherUnit !== "fahrenheit"
                        implicitWidth: celsiusText.implicitWidth + 24
                        onClicked: Config.setProp("Dashboard.weatherUnit", "celsius")
                        Text { id: celsiusText; visible: false; text: I18n.t("dashboard.settings_celsius") }
                    }
                    SizeChip {
                        label: I18n.t("dashboard.settings_fahrenheit")
                        selected: Config.dashboardWeatherUnit === "fahrenheit"
                        implicitWidth: fahrenheitText.implicitWidth + 24
                        onClicked: Config.setProp("Dashboard.weatherUnit", "fahrenheit")
                        Text { id: fahrenheitText; visible: false; text: I18n.t("dashboard.settings_fahrenheit") }
                    }
                }
            }

            // ===== Cards and layout =====
            InfoCard {
                title: I18n.t("dashboard.settings_cards")

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("dashboard.settings_cards_hint")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                    WidgetButton {
                        text: I18n.t("dashboard.settings_reset")
                        tone: "danger"
                        controlHeight: 32
                        onClicked: root.resetLayout()
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: I18n.t("dashboard.settings_reset_hint")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.glassBorder
                }

                SectionTitle { text: I18n.t("dashboard.settings_order") }

                Text {
                    Layout.fillWidth: true
                    visible: root.layoutItems.length === 0
                    text: I18n.t("dashboard.settings_order_empty")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 7

                    Repeater {
                        model: root.layoutItems

                        delegate: Rectangle {
                            id: layoutRow
                            required property var modelData
                            required property int index
                            readonly property var def: DashboardRegistry.get(modelData.id)
                            readonly property color rowTone: {
                                var tone = def ? def.tone : "accent"
                                if (tone === "secondary") return Theme.accentSecondary
                                if (tone === "sapphire") return Theme.accentSapphire
                                if (tone === "green") return Theme.accentGreen
                                if (tone === "yellow") return Theme.accentYellow
                                if (tone === "peach") return Theme.accentPeach
                                if (tone === "teal") return Theme.accentTeal
                                return Theme.accent
                            }

                            Layout.fillWidth: true
                            implicitHeight: 58
                            radius: Theme.radiusMd
                            color: modelData.enabled ? Theme.glassCard : Theme.bgSurface
                            border.color: Theme.softBorder
                            border.width: 1
                            opacity: modelData.enabled ? 1 : 0.72

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 6

                                ColumnLayout {
                                    Layout.preferredWidth: 52
                                    spacing: 2
                                    RowIconButton {
                                        glyph: "▲"
                                        enabled: layoutRow.index > 0
                                        opacity: enabled ? 1 : 0.35
                                        onClicked: Config.moveDashboardItem(layoutRow.modelData.id, -1)
                                    }
                                    RowIconButton {
                                        glyph: "▼"
                                        enabled: layoutRow.index < root.layoutItems.length - 1
                                        opacity: enabled ? 1 : 0.35
                                        onClicked: Config.moveDashboardItem(layoutRow.modelData.id, 1)
                                    }
                                }

                                Rectangle {
                                    Layout.preferredWidth: 30
                                    Layout.preferredHeight: 30
                                    radius: 9
                                    color: Qt.rgba(layoutRow.rowTone.r, layoutRow.rowTone.g, layoutRow.rowTone.b, 0.14)
                                    Text {
                                        anchors.centerIn: parent
                                        text: layoutRow.def ? layoutRow.def.icon : "󰕮"
                                        color: layoutRow.rowTone
                                        font.family: Theme.fontMono
                                        font.pixelSize: 15
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Text {
                                        Layout.fillWidth: true
                                        text: layoutRow.def ? layoutRow.def.name : layoutRow.modelData.id
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        font.bold: true
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: layoutRow.modelData.enabled
                                            ? I18n.t("dashboard.state_active")
                                            : I18n.t("dashboard.state_hidden")
                                        color: layoutRow.modelData.enabled ? Theme.accentGreen : Theme.accentYellow
                                        font.family: Theme.fontMono
                                        font.pixelSize: 8
                                        font.bold: true
                                    }
                                }

                                Row {
                                    spacing: 4
                                    Repeater {
                                        model: root.sizeOptions
                                        delegate: SizeChip {
                                            required property var modelData
                                            label: modelData.label
                                            selected: layoutRow.modelData.size === modelData.key
                                            onClicked: Config.setDashboardItemSize(layoutRow.modelData.id, modelData.key)
                                        }
                                    }
                                }

                                RowIconButton {
                                    glyph: layoutRow.modelData.enabled ? "󰈉" : "󰈈"
                                    onClicked: Config.setDashboardItemEnabled(layoutRow.modelData.id, !layoutRow.modelData.enabled)
                                }
                                RowIconButton {
                                    glyph: "✕"
                                    danger: true
                                    onClicked: Config.removeDashboardItem(layoutRow.modelData.id)
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.glassBorder
                }

                SectionTitle { text: I18n.t("dashboard.settings_absent") }

                Text {
                    Layout.fillWidth: true
                    visible: root.absentDefinitions.length === 0
                    text: I18n.t("dashboard.settings_no_cards")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 7

                    Repeater {
                        model: root.absentDefinitions

                        delegate: Rectangle {
                            id: absentRow
                            required property var modelData
                            readonly property color rowTone: {
                                var tone = modelData.tone
                                if (tone === "secondary") return Theme.accentSecondary
                                if (tone === "sapphire") return Theme.accentSapphire
                                if (tone === "green") return Theme.accentGreen
                                if (tone === "yellow") return Theme.accentYellow
                                if (tone === "peach") return Theme.accentPeach
                                if (tone === "teal") return Theme.accentTeal
                                return Theme.accent
                            }

                            Layout.fillWidth: true
                            implicitHeight: 54
                            radius: Theme.radiusMd
                            color: Theme.bgSurface
                            border.color: Theme.softBorder
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 9
                                spacing: 9

                                Rectangle {
                                    Layout.preferredWidth: 30
                                    Layout.preferredHeight: 30
                                    radius: 9
                                    color: Qt.rgba(absentRow.rowTone.r, absentRow.rowTone.g, absentRow.rowTone.b, 0.14)
                                    Text {
                                        anchors.centerIn: parent
                                        text: absentRow.modelData.icon
                                        color: absentRow.rowTone
                                        font.family: Theme.fontMono
                                        font.pixelSize: 15
                                    }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Text {
                                        Layout.fillWidth: true
                                        text: absentRow.modelData.name
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        font.bold: true
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: absentRow.modelData.description
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }
                                WidgetButton {
                                    text: I18n.t("dashboard.add")
                                    tone: "accent"
                                    controlHeight: 30
                                    onClicked: Config.addDashboardItem(absentRow.modelData.id)
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.preferredHeight: 8 }
        }
    }
}
