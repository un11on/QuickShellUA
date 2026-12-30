pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

// ============================================================================
// DockPage — окрема вкладка налаштувань нативного нижнього доку (AppDock).
// Анти-слоп дизайн: SettingsCard + SettingsRow, Sentence case, 1px hairline
// розділювачі (DisplayScaleService), вбудований легкий пікер .desktop-програм.
// ============================================================================
Item {
    id: dockPageRoot
    anchors.fill: parent
    Layout.fillWidth: true
    Layout.fillHeight: true

    property bool pickerOpen: false
    property string pickerQuery: ""
    property var pickerResults: []

    function refreshPickerResults() {
        if (!dockPageRoot.pickerOpen) {
            dockPageRoot.pickerResults = []
            return
        }
        dockPageRoot.pickerResults = DockService.searchInstalledApps(dockPageRoot.pickerQuery)
    }

    onPickerOpenChanged: dockPageRoot.refreshPickerResults()
    onPickerQueryChanged: dockPageRoot.refreshPickerResults()

    Connections {
        target: Config
        function onSettingsChanged() {
            if (dockPageRoot.pickerOpen)
                dockPageRoot.refreshPickerResults()
        }
    }

    readonly property var pinnedEntries: {
        const _rev = DockService.revision
        const pins = Config.dockPinnedApps || []
        const out = []
        for (let i = 0; i < pins.length; ++i) {
            const desc = DockService.describeApp(pins[i])
            out.push({
                index: i,
                rawId: String(pins[i]),
                appId: desc.appId,
                name: desc.name,
                iconSource: desc.iconSource
            })
        }
        return out
    }

    function initialColor(name) {
        const s = String(name || "")
        if (s === "")
            return Theme.accent
        let hash = 0
        for (let i = 0; i < s.length; ++i)
            hash = ((hash << 5) - hash + s.charCodeAt(i)) & 0xffff
        const palette = [
            Theme.accent, Theme.accentSecondary, Theme.accentTeal,
            Theme.accentSapphire, Theme.accentGreen, Theme.accentPink, Theme.accentPeach
        ]
        return palette[hash % palette.length]
    }

    Flickable {
        id: dockFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: mainCol.implicitHeight + Theme.spaceXl * 2
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
            width: 5
        }

        ColumnLayout {
            id: mainCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: Theme.spaceXl
            anchors.rightMargin: Theme.spaceXl
            anchors.topMargin: Theme.spaceMd
            spacing: Theme.spaceLg

            // ---- Шапка сторінки ----
            SettingsPageHeader {
                title: I18n.t("dock.page_title")
                subtitle: I18n.t("dock.page_subtitle")
                actionText: I18n.t("dock.reset")
                actionIcon: "󰑓"
                onActionClicked: Config.resetDock()
            }

            // ---- Спокійна підказка, якщо TopBar зараз унизу ----
            Rectangle {
                visible: Config.panelPosition === "bottom"
                Layout.fillWidth: true
                implicitHeight: warnRow.implicitHeight + 20
                radius: Theme.radiusMd
                color: Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.10)
                border.width: DisplayScaleService.activeHairline
                border.color: Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.42)

                RowLayout {
                    id: warnRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Theme.spaceMd
                    anchors.rightMargin: Theme.spaceMd
                    spacing: Theme.spaceSm

                    Text {
                        text: "󰀨"
                        color: Theme.accentYellow
                        font.family: Theme.fontMono
                        font.pixelSize: 15
                        Layout.alignment: Qt.AlignVCenter
                    }

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("dock.bottom_bar_hint")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Theme.fontWeightRegular
                        renderType: Theme.textRenderType
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // =================================================================
            // 1. Основне
            // =================================================================
            SettingsCard {
                id: generalCard
                title: I18n.t("dock.sec_general")
                listMode: true

                SettingsSearchAnchor {
                    settingId: "dock.general,dock.enabled,dock.visibility,dock.monitor"
                    scrollView: dockFlick
                }

                SettingsRow {
                    title: I18n.t("dock.enable_title")
                    subtitle: I18n.t("dock.enable_desc")
                    showDivider: true

                    SettingsSwitch {
                        checked: Config.dockEnabled
                        onToggled: function(v) { Config.setProp("Dock.enabled", v) }
                    }
                }

                SettingsRow {
                    title: I18n.t("dock.visibility_title")
                    subtitle: I18n.t("dock.visibility_desc")
                    showDivider: true
                    rowEnabled: Config.dockEnabled

                    Rectangle {
                        Layout.preferredHeight: 30
                        Layout.preferredWidth: visSegRow.implicitWidth + 6
                        radius: Theme.radiusSm
                        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.58)
                        border.width: DisplayScaleService.activeHairline
                        border.color: Theme.softBorder

                        Row {
                            id: visSegRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: [
                                    { key: "autohide", label: I18n.t("dock.vis_autohide") },
                                    { key: "dodge",    label: I18n.t("dock.vis_dodge") },
                                    { key: "always",   label: I18n.t("dock.vis_always") }
                                ]

                                delegate: Rectangle {
                                    id: visBtn
                                    required property var modelData
                                    readonly property bool active: Config.dockVisibilityMode === visBtn.modelData.key
                                    height: 24
                                    width: visLbl.implicitWidth + 14
                                    radius: 5
                                    color: visBtn.active
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : (visMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                                    border.width: visBtn.active ? DisplayScaleService.activeHairline : 0
                                    border.color: Theme.accent

                                    Text {
                                        id: visLbl
                                        anchors.centerIn: parent
                                        text: visBtn.modelData.label
                                        color: visBtn.active ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.weight: Theme.fontWeightMedium
                                        renderType: Theme.textRenderType
                                    }

                                    MouseArea {
                                        id: visMa
                                        anchors.fill: parent
                                        enabled: Config.dockEnabled
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setProp("Dock.visibilityMode", visBtn.modelData.key)
                                    }
                                }
                            }
                        }
                    }
                }

                SettingsRow {
                    title: I18n.t("dock.monitor_title")
                    subtitle: I18n.t("dock.monitor_desc")
                    showDivider: false
                    rowEnabled: Config.dockEnabled

                    Rectangle {
                        Layout.preferredHeight: 30
                        Layout.preferredWidth: monSegRow.implicitWidth + 6
                        radius: Theme.radiusSm
                        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.58)
                        border.width: DisplayScaleService.activeHairline
                        border.color: Theme.softBorder

                        Row {
                            id: monSegRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: [
                                    { key: "active",  label: I18n.t("dock.mon_active") },
                                    { key: "primary", label: I18n.t("dock.mon_primary") },
                                    { key: "all",     label: I18n.t("dock.mon_all") }
                                ]

                                delegate: Rectangle {
                                    id: monBtn
                                    required property var modelData
                                    readonly property bool active: Config.dockMonitorMode === monBtn.modelData.key
                                    height: 24
                                    width: monLbl.implicitWidth + 14
                                    radius: 5
                                    color: monBtn.active
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : (monMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                                    border.width: monBtn.active ? DisplayScaleService.activeHairline : 0
                                    border.color: Theme.accent

                                    Text {
                                        id: monLbl
                                        anchors.centerIn: parent
                                        text: monBtn.modelData.label
                                        color: monBtn.active ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.weight: Theme.fontWeightMedium
                                        renderType: Theme.textRenderType
                                    }

                                    MouseArea {
                                        id: monMa
                                        anchors.fill: parent
                                        enabled: Config.dockEnabled
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setProp("Dock.monitorMode", monBtn.modelData.key)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // =================================================================
            // 2. Вигляд і геометрія
            // =================================================================
            SettingsCard {
                id: appearanceCard
                title: I18n.t("dock.sec_appearance")
                listMode: true

                SettingsSearchAnchor {
                    settingId: "dock.appearance,dock.style,dock.iconSize,dock.magnification"
                    scrollView: dockFlick
                }

                SettingsRow {
                    title: I18n.t("dock.style_title")
                    subtitle: I18n.t("dock.style_desc")
                    showDivider: true
                    rowEnabled: Config.dockEnabled

                    Rectangle {
                        Layout.preferredHeight: 30
                        Layout.preferredWidth: styleSegRow.implicitWidth + 6
                        radius: Theme.radiusSm
                        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.58)
                        border.width: DisplayScaleService.activeHairline
                        border.color: Theme.softBorder

                        Row {
                            id: styleSegRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: [
                                    { key: "floating", label: I18n.t("dock.style_floating") },
                                    { key: "attached", label: I18n.t("dock.style_attached") }
                                ]

                                delegate: Rectangle {
                                    id: styleBtn
                                    required property var modelData
                                    readonly property bool active: Config.dockStyle === styleBtn.modelData.key
                                    height: 24
                                    width: styleLbl.implicitWidth + 14
                                    radius: 5
                                    color: styleBtn.active
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : (styleMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                                    border.width: styleBtn.active ? DisplayScaleService.activeHairline : 0
                                    border.color: Theme.accent

                                    Text {
                                        id: styleLbl
                                        anchors.centerIn: parent
                                        text: styleBtn.modelData.label
                                        color: styleBtn.active ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.weight: Theme.fontWeightMedium
                                        renderType: Theme.textRenderType
                                    }

                                    MouseArea {
                                        id: styleMa
                                        anchors.fill: parent
                                        enabled: Config.dockEnabled
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setProp("Dock.style", styleBtn.modelData.key)
                                    }
                                }
                            }
                        }
                    }
                }

                SettingsRow {
                    title: I18n.t("dock.icon_size_title")
                    showDivider: true
                    rowEnabled: Config.dockEnabled

                    SettingsSlider {
                        trackWidth: 164
                        valueWidth: 64
                        from: 32
                        to: 56
                        stepSize: 2
                        value: Config.dockIconSize
                        valueText: String(Config.dockIconSize) + " px"
                        onMoved: function(v) { Config.setProp("Dock.iconSize", Math.round(v)) }
                    }
                }

                SettingsRow {
                    title: I18n.t("dock.bottom_margin_title")
                    subtitle: Config.dockStyle === "attached" ? I18n.t("dock.bottom_margin_desc") : ""
                    showDivider: true
                    rowEnabled: Config.dockEnabled && Config.dockStyle === "floating"

                    SettingsSlider {
                        trackWidth: 164
                        valueWidth: 64
                        from: 0
                        to: 20
                        stepSize: 1
                        value: Config.dockBottomMargin
                        valueText: String(Config.dockBottomMargin) + " px"
                        onMoved: function(v) { Config.setProp("Dock.bottomMargin", Math.round(v)) }
                    }
                }

                SettingsRow {
                    title: I18n.t("dock.magnification_title")
                    subtitle: I18n.t("dock.magnification_desc")
                    showDivider: Config.dockMagnificationEnabled
                    rowEnabled: Config.dockEnabled

                    SettingsSwitch {
                        checked: Config.dockMagnificationEnabled
                        switchEnabled: Config.dockEnabled
                        onToggled: function(v) { Config.setProp("Dock.magnificationEnabled", v) }
                    }
                }

                SettingsRow {
                    visible: Config.dockMagnificationEnabled
                    title: I18n.t("dock.magnification_scale_title")
                    showDivider: false
                    rowEnabled: Config.dockEnabled

                    SettingsSlider {
                        trackWidth: 164
                        valueWidth: 64
                        from: 1.0
                        to: 1.45
                        stepSize: 0.05
                        value: Config.dockMagnificationScale
                        valueText: Config.dockMagnificationScale.toFixed(2) + "×"
                        onMoved: function(v) {
                            Config.setProp("Dock.magnificationScale", Math.round(v * 100) / 100)
                        }
                    }
                }
            }

            // =================================================================
            // 3. Елементи
            // =================================================================
            SettingsCard {
                id: elementsCard
                title: I18n.t("dock.sec_elements")
                listMode: true

                SettingsSearchAnchor {
                    settingId: "dock.elements,dock.running,dock.indicators,dock.launcher"
                    scrollView: dockFlick
                }

                SettingsRow {
                    title: I18n.t("dock.show_running_title")
                    subtitle: I18n.t("dock.show_running_desc")
                    showDivider: true
                    rowEnabled: Config.dockEnabled

                    SettingsSwitch {
                        checked: Config.dockShowRunningApps
                        switchEnabled: Config.dockEnabled
                        onToggled: function(v) { Config.setProp("Dock.showRunningApps", v) }
                    }
                }

                SettingsRow {
                    title: I18n.t("dock.show_indicators_title")
                    subtitle: I18n.t("dock.show_indicators_desc")
                    showDivider: true
                    rowEnabled: Config.dockEnabled

                    SettingsSwitch {
                        checked: Config.dockShowIndicators
                        switchEnabled: Config.dockEnabled
                        onToggled: function(v) { Config.setProp("Dock.showIndicators", v) }
                    }
                }

                SettingsRow {
                    title: I18n.t("dock.show_launcher_title")
                    subtitle: I18n.t("dock.show_launcher_desc")
                    showDivider: false
                    rowEnabled: Config.dockEnabled

                    SettingsSwitch {
                        checked: Config.dockShowLauncherButton
                        switchEnabled: Config.dockEnabled
                        onToggled: function(v) { Config.setProp("Dock.showLauncherButton", v) }
                    }
                }
            }

            // =================================================================
            // 4. Закріплені програми
            // =================================================================
            SettingsCard {
                id: pinnedCard
                title: I18n.t("dock.sec_pinned")
                hint: I18n.t("dock.pinned_hint", { count: dockPageRoot.pinnedEntries.length })
                listMode: true

                SettingsSearchAnchor {
                    settingId: "dock.pinned"
                    scrollView: dockFlick
                }

                // Порожній стан
                Item {
                    visible: dockPageRoot.pinnedEntries.length === 0
                    Layout.fillWidth: true
                    implicitHeight: emptyTxt.implicitHeight + 28

                    Text {
                        id: emptyTxt
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        text: I18n.t("dock.pinned_empty")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Theme.fontWeightRegular
                        renderType: Theme.textRenderType
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spaceLg
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: DisplayScaleService.activeHairline
                        color: Theme.softBorder
                        opacity: 0.7
                    }
                }

                // Список закріплених програм із кнопками порядку (↑ / ↓) та видалення (×)
                Repeater {
                    model: dockPageRoot.pinnedEntries

                    delegate: Rectangle {
                        id: pinRow
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        implicitHeight: 48
                        Layout.preferredHeight: 48
                        color: "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spaceLg
                            anchors.rightMargin: Theme.spaceMd
                            spacing: Theme.spaceMd

                            // Іконка програми
                            Item {
                                Layout.preferredWidth: 26
                                Layout.preferredHeight: 26
                                Layout.alignment: Qt.AlignVCenter

                                Image {
                                    id: pinImg
                                    anchors.fill: parent
                                    source: pinRow.modelData.iconSource
                                    visible: pinRow.modelData.iconSource !== "" && status === Image.Ready
                                    smooth: true
                                    mipmap: true
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                    sourceSize.width: 52
                                    sourceSize.height: 52
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    visible: !pinImg.visible
                                    radius: 6
                                    color: Qt.rgba(dockPageRoot.initialColor(pinRow.modelData.name).r,
                                                   dockPageRoot.initialColor(pinRow.modelData.name).g,
                                                   dockPageRoot.initialColor(pinRow.modelData.name).b, 0.24)
                                    border.width: DisplayScaleService.activeHairline
                                    border.color: Qt.rgba(dockPageRoot.initialColor(pinRow.modelData.name).r,
                                                          dockPageRoot.initialColor(pinRow.modelData.name).g,
                                                          dockPageRoot.initialColor(pinRow.modelData.name).b, 0.5)

                                    Text {
                                        anchors.centerIn: parent
                                        text: pinRow.modelData.name.length > 0
                                            ? pinRow.modelData.name.charAt(0).toUpperCase() : "?"
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: pinRow.modelData.name
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: Theme.fontWeightMedium
                                    renderType: Theme.textRenderType
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: pinRow.modelData.appId
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    renderType: Theme.textRenderType
                                    elide: Text.ElideRight
                                }
                            }

                            // Кнопка ↑
                            Rectangle {
                                Layout.preferredWidth: 26
                                Layout.preferredHeight: 26
                                radius: 6
                                opacity: pinRow.index > 0 ? 1.0 : 0.32
                                color: (upMa.containsMouse && pinRow.index > 0)
                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                    : "transparent"
                                border.width: (upMa.containsMouse && pinRow.index > 0)
                                    ? DisplayScaleService.activeHairline : 0
                                border.color: Theme.softBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: "↑"
                                    color: Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: upMa
                                    anchors.fill: parent
                                    enabled: pinRow.index > 0
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: DockService.movePinned(pinRow.index, pinRow.index - 1)
                                }
                            }

                            // Кнопка ↓
                            Rectangle {
                                Layout.preferredWidth: 26
                                Layout.preferredHeight: 26
                                radius: 6
                                opacity: pinRow.index < dockPageRoot.pinnedEntries.length - 1 ? 1.0 : 0.32
                                color: (downMa.containsMouse && pinRow.index < dockPageRoot.pinnedEntries.length - 1)
                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                    : "transparent"
                                border.width: (downMa.containsMouse && pinRow.index < dockPageRoot.pinnedEntries.length - 1)
                                    ? DisplayScaleService.activeHairline : 0
                                border.color: Theme.softBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: "↓"
                                    color: Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: downMa
                                    anchors.fill: parent
                                    enabled: pinRow.index < dockPageRoot.pinnedEntries.length - 1
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: DockService.movePinned(pinRow.index, pinRow.index + 1)
                                }
                            }

                            // Кнопка × (відкріпити)
                            Rectangle {
                                Layout.preferredWidth: 26
                                Layout.preferredHeight: 26
                                radius: 6
                                color: rmMa.containsMouse
                                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                                    : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: rmMa.containsMouse ? Theme.accentRed : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: 15
                                }

                                MouseArea {
                                    id: rmMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: DockService.unpinAt(pinRow.index)
                                }
                            }
                        }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spaceLg
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: DisplayScaleService.activeHairline
                            color: Theme.softBorder
                            opacity: 0.7
                        }
                    }
                }

                // Нижній рядок із кнопкою «+ Додати програму»
                Item {
                    Layout.fillWidth: true
                    implicitHeight: 48

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        spacing: Theme.spaceSm

                        Rectangle {
                            Layout.preferredHeight: 30
                            Layout.preferredWidth: addBtnRow.implicitWidth + 18
                            radius: Theme.radiusSm
                            color: dockPageRoot.pickerOpen
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : (addBtnMa.containsMouse
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                                    : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55))
                            border.width: DisplayScaleService.activeHairline
                            border.color: (dockPageRoot.pickerOpen || addBtnMa.containsMouse)
                                ? Theme.accent : Theme.softBorder

                            Row {
                                id: addBtnRow
                                anchors.centerIn: parent
                                spacing: 6

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: dockPageRoot.pickerOpen ? "−" : "+"
                                    color: Theme.accent
                                    font.family: Theme.fontUi
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: dockPageRoot.pickerOpen
                                        ? I18n.t("dock.close_picker")
                                        : I18n.t("dock.add_app")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: Theme.fontWeightMedium
                                    renderType: Theme.textRenderType
                                }
                            }

                            MouseArea {
                                id: addBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    dockPageRoot.pickerOpen = !dockPageRoot.pickerOpen
                                    if (dockPageRoot.pickerOpen) {
                                        Qt.callLater(function() { appSearchInput.forceActiveFocus() })
                                    } else {
                                        dockPageRoot.pickerQuery = ""
                                        appSearchInput.text = ""
                                    }
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }
                }

                // Вбудований легкий пікер встановлених .desktop-програм
                ColumnLayout {
                    visible: dockPageRoot.pickerOpen
                    Layout.fillWidth: true
                    spacing: 0

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: DisplayScaleService.activeHairline
                        color: Theme.softBorder
                        opacity: 0.75
                    }

                    // Поле пошуку
                    Item {
                        Layout.fillWidth: true
                        implicitHeight: 50

                        Rectangle {
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spaceLg
                            anchors.rightMargin: Theme.spaceLg
                            anchors.topMargin: 8
                            anchors.bottomMargin: 8
                            radius: Theme.radiusSm
                            color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                            border.width: DisplayScaleService.activeHairline
                            border.color: appSearchInput.activeFocus ? Theme.accent : Theme.softBorder

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 8

                                Text {
                                    text: "󰍉"
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                TextInput {
                                    id: appSearchInput
                                    Layout.fillWidth: true
                                    verticalAlignment: Text.AlignVCenter
                                    color: Theme.text
                                    selectionColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                                    selectedTextColor: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    clip: true
                                    onTextChanged: dockPageRoot.pickerQuery = text

                                    Text {
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        text: I18n.t("dock.search_apps_placeholder")
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        visible: appSearchInput.text.length === 0
                                    }
                                }

                                Text {
                                    visible: appSearchInput.text.length > 0
                                    text: "✕"
                                    color: Theme.textMuted
                                    font.pixelSize: 11

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -4
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: appSearchInput.text = ""
                                    }
                                }
                            }
                        }
                    }

                    // Список знайдених програм (макс. 240px з прокруткою)
                    Item {
                        Layout.fillWidth: true
                        implicitHeight: dockPageRoot.pickerResults.length > 0
                            ? Math.min(240, dockPageRoot.pickerResults.length * 42 + 8)
                            : 44

                        Text {
                            visible: dockPageRoot.pickerResults.length === 0
                            anchors.centerIn: parent
                            text: I18n.t("dock.no_apps_found")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            renderType: Theme.textRenderType
                        }

                        ListView {
                            id: pickerList
                            visible: dockPageRoot.pickerResults.length > 0
                            anchors.fill: parent
                            anchors.bottomMargin: 8
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: dockPageRoot.pickerResults

                            ScrollBar.vertical: ScrollBar {
                                policy: ScrollBar.AsNeeded
                                width: 4
                            }

                            delegate: Rectangle {
                                id: pickRow
                                required property var modelData
                                width: pickerList.width
                                height: 42
                                color: (pickMa.containsMouse && !pickRow.modelData.alreadyPinned)
                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05)
                                    : "transparent"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spaceLg
                                    anchors.rightMargin: Theme.spaceLg
                                    spacing: Theme.spaceMd

                                    Item {
                                        Layout.preferredWidth: 22
                                        Layout.preferredHeight: 22
                                        Layout.alignment: Qt.AlignVCenter

                                        Image {
                                            id: pickImg
                                            anchors.fill: parent
                                            source: pickRow.modelData.iconSource
                                            visible: pickRow.modelData.iconSource !== "" && status === Image.Ready
                                            smooth: true
                                            mipmap: true
                                            fillMode: Image.PreserveAspectFit
                                            asynchronous: true
                                            sourceSize.width: 44
                                            sourceSize.height: 44
                                        }

                                        Rectangle {
                                            anchors.fill: parent
                                            visible: !pickImg.visible
                                            radius: 5
                                            color: Qt.rgba(dockPageRoot.initialColor(pickRow.modelData.name).r,
                                                           dockPageRoot.initialColor(pickRow.modelData.name).g,
                                                           dockPageRoot.initialColor(pickRow.modelData.name).b, 0.24)
                                            Text {
                                                anchors.centerIn: parent
                                                text: pickRow.modelData.name.length > 0
                                                    ? pickRow.modelData.name.charAt(0).toUpperCase() : "?"
                                                color: Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                            }
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 0

                                        Text {
                                            Layout.fillWidth: true
                                            text: pickRow.modelData.name
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                            font.weight: Theme.fontWeightMedium
                                            renderType: Theme.textRenderType
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: pickRow.modelData.appId
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            renderType: Theme.textRenderType
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Text {
                                        text: pickRow.modelData.alreadyPinned
                                            ? I18n.t("dock.already_pinned")
                                            : "+"
                                        color: pickRow.modelData.alreadyPinned ? Theme.textMuted : Theme.accent
                                        font.family: Theme.fontUi
                                        font.pixelSize: pickRow.modelData.alreadyPinned ? 10 : 15
                                        font.weight: Font.DemiBold
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                }

                                MouseArea {
                                    id: pickMa
                                    anchors.fill: parent
                                    enabled: !pickRow.modelData.alreadyPinned
                                    hoverEnabled: true
                                    cursorShape: pickRow.modelData.alreadyPinned ? Qt.ArrowCursor : Qt.PointingHandCursor
                                    onClicked: {
                                        DockService.pinApp(pickRow.modelData.appId)
                                        dockPageRoot.refreshPickerResults()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
