import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

Item {
    id: animRoot

    readonly property var presetList: [
        { id: "minimal",   icon: "󱐋", tag: "75 ms",   titleKey: "settings.animationspage.preset_minimal",   descKey: "settings.animationspage.preset_minimal_desc" },
        { id: "snappy",    icon: "󰓅", tag: "125 ms",  titleKey: "settings.animationspage.preset_snappy",    descKey: "settings.animationspage.preset_snappy_desc" },
        { id: "smooth",    icon: "󰘚", tag: "200 ms",  titleKey: "settings.animationspage.preset_smooth",    descKey: "settings.animationspage.preset_smooth_desc" },
        { id: "bouncy",    icon: "󰔟", tag: "Spring",  titleKey: "settings.animationspage.preset_bouncy",    descKey: "settings.animationspage.preset_bouncy_desc" },
        { id: "cinematic", icon: "󰿎", tag: "285 ms",  titleKey: "settings.animationspage.preset_cinematic", descKey: "settings.animationspage.preset_cinematic_desc" }
    ]

    function resetAnimations() {
        Config.setAnimationProp("syncHyprland", true)
        Config.applyAnimationPreset("snappy")
    }

    // ============ Slider row (calm compact slider right-aligned, auto-switches preset to "custom") ============
    component AnimSlider: RowLayout {
        id: asRoot

        property string label: ""
        property real from: 0
        property real to: 100
        property real value: 0
        property string subKey: ""
        property real step: 1
        property var format: null
        enabled: true

        Layout.fillWidth: true
        Layout.minimumHeight: 36
        spacing: Theme.spaceMd
        opacity: enabled ? 1.0 : 0.45

        Text {
            font.family: Theme.fontUi
            text: asRoot.label
            color: asRoot.enabled ? Theme.text : Theme.textMuted
            font.weight: Theme.fontWeightMedium
            font.pixelSize: 12
            Layout.fillWidth: true
            elide: Text.ElideRight
        }

        SettingsSlider {
            trackWidth: 172
            valueWidth: 72
            from: asRoot.from
            to: asRoot.to
            stepSize: asRoot.step
            value: asRoot.value
            sliderEnabled: asRoot.enabled
            valueText: asRoot.format
                ? String(asRoot.format(asRoot.value))
                : String(Math.round(asRoot.value * 10) / 10)
            onMoved: function(v) { Config.setAnimationProp(asRoot.subKey, Math.round(v * 100) / 100) }
        }
    }

    // ============ Page body ============
    Flickable {
        id: pageScroll
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentCol.implicitHeight + 56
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
                title: I18n.t("settingssidebar.animations")
                subtitle: I18n.t("settings.animationspage.adjust_the_speed_and_style_of_shell_transiti")
            }

            // --- 1. Master Power + Hyprland Sync bar ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: masterRow.implicitHeight + 24
                radius: Theme.radiusMd
                color: Config.animationsEnabled
                    ? Theme.glassCard
                    : Qt.rgba(Theme.cfgWarning.r, Theme.cfgWarning.g, Theme.cfgWarning.b, 0.10)
                border.color: Config.animationsEnabled
                    ? Theme.softBorder
                    : Qt.rgba(Theme.cfgWarning.r, Theme.cfgWarning.g, Theme.cfgWarning.b, 0.45)
                border.width: 1

                RowLayout {
                    id: masterRow
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 12

                    // Prominent one-click ON/OFF button
                    Rectangle {
                        id: masterBtn
                        Layout.preferredHeight: 40
                        Layout.fillWidth: true
                        radius: Theme.radiusSm
                        color: Config.animationsEnabled
                            ? (masterMa.containsMouse
                                ? Qt.rgba(Theme.cfgError.r, Theme.cfgError.g, Theme.cfgError.b, 0.20)
                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14))
                            : (masterMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18))
                        border.color: Config.animationsEnabled
                            ? (masterMa.containsMouse ? Theme.cfgError : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45))
                            : Theme.accent
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 8

                            Text {
                                text: Config.animationsEnabled ? "󰚀" : "󰚃"
                                color: Config.animationsEnabled ? Theme.accent : Theme.cfgWarning
                                font.family: Theme.fontMono
                                font.pixelSize: 16
                            }

                            Text {
                                Layout.fillWidth: true
                                text: Config.animationsEnabled
                                    ? I18n.t("settings.animationspage.disable_all_btn")
                                    : I18n.t("settings.animationspage.enable_all_btn")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                implicitWidth: statusLbl.implicitWidth + 14
                                implicitHeight: 20
                                radius: 10
                                color: Config.animationsEnabled
                                    ? Qt.rgba(Theme.cfgSuccess.r, Theme.cfgSuccess.g, Theme.cfgSuccess.b, 0.20)
                                    : Qt.rgba(Theme.cfgWarning.r, Theme.cfgWarning.g, Theme.cfgWarning.b, 0.22)
                                Text {
                                    id: statusLbl
                                    anchors.centerIn: parent
                                    text: Config.animationsEnabled ? "ON" : "OFF"
                                    color: Config.animationsEnabled ? Theme.cfgSuccess : Theme.cfgWarning
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }
                        }

                        MouseArea {
                            id: masterMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.toggleAnimations()
                        }
                    }

                    // Hyprland Sync toggle card
                    Rectangle {
                        visible: CompositorService.hasCapability("animSync")
                        Layout.preferredHeight: 40
                        Layout.preferredWidth: 230
                        radius: Theme.radiusSm
                        color: Theme.bgSurface
                        border.color: Config.animationsSyncHyprland
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)
                            : Theme.softBorder
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                Text {
                                    text: I18n.t("settings.animationspage.sync_hyprland")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Text {
                                    text: I18n.t("settings.animationspage.sync_hyprland_desc")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }

                            Rectangle {
                                width: 38; height: 22; radius: 11
                                color: Config.animationsSyncHyprland ? Theme.accent : Theme.textMuted
                                Rectangle {
                                    width: 16; height: 16; radius: 8
                                    y: 3
                                    x: Config.animationsSyncHyprland ? 19 : 3
                                    color: Theme.textDark
                                    Behavior on x {
                                        enabled: Theme.animEnabled
                                        NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
                                    }
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.setAnimationProp("syncHyprland", !Config.animationsSyncHyprland)
                        }
                    }
                }
            }

            // --- 2. 5 Presets grid ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: presetsCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1
                opacity: Config.animationsEnabled ? 1.0 : 0.45
                enabled: Config.animationsEnabled

                ColumnLayout {
                    id: presetsCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: I18n.t("settings.animationspage.presets_title")
                            color: Theme.textSub
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            font.family: Theme.fontUi
                        }

                        Rectangle {
                            visible: Config.animationsPreset === "custom"
                            implicitWidth: customLbl.implicitWidth + 12
                            implicitHeight: 18
                            radius: 9
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)
                            border.width: 1
                            Text {
                                id: customLbl
                                anchors.centerIn: parent
                                text: I18n.t("settings.animationspage.preset_custom")
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 5
                        columnSpacing: 8
                        rowSpacing: 8

                        Repeater {
                            model: animRoot.presetList

                            delegate: Rectangle {
                                id: presetCard
                                required property var modelData
                                readonly property bool selected: Config.animationsPreset === modelData.id

                                Layout.fillWidth: true
                                Layout.preferredHeight: 74
                                radius: Theme.radiusSm
                                color: selected
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                    : (pMa.containsMouse
                                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06)
                                        : Theme.bgSurface)
                                border.color: selected ? Theme.accent : Theme.softBorder
                                border.width: selected ? 1.5 : 1

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 3

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text {
                                            text: presetCard.modelData.icon
                                            color: presetCard.selected ? Theme.accent : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 14
                                        }
                                        Item { Layout.fillWidth: true }
                                        Text {
                                            text: presetCard.modelData.tag
                                            color: presetCard.selected ? Theme.accent : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            font.bold: true
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: I18n.t(presetCard.modelData.titleKey)
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.weight: presetCard.selected ? Font.DemiBold : Font.Medium
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: I18n.t(presetCard.modelData.descKey)
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    id: pMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.applyAnimationPreset(presetCard.modelData.id)
                                }
                            }
                        }
                    }
                }
            }

            // --- 3. General ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: generalCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1
                opacity: Config.animationsEnabled ? 1.0 : 0.45
                enabled: Config.animationsEnabled

                ColumnLayout {
                    id: generalCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 12

                    SettingsSearchAnchor { settingId: "animations.general,animations.curve" }

                    Text {
                        text: I18n.t("settings.animationspage.general")
                        color: Theme.textSub
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.family: Theme.fontUi
                    }

                    AnimSlider {
                        label: I18n.t("settings.animationspage.duration")
                        subKey: "duration"
                        from: 50
                        to: 400
                        step: 5
                        value: Config.animationsDuration
                        format: function(v) { return Math.round(v) + " ms" }
                    }

                    // Standard / Spring mode selector (calm muted active pill)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            font.family: Theme.fontUi
                            text: I18n.t("settings.animationspage.behavior")
                            color: Theme.text
                            font.weight: Theme.fontWeightMedium
                            font.pixelSize: 12
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            Layout.preferredWidth: 252
                            height: 30
                            radius: Theme.radiusSm
                            color: Theme.bgSurface
                            border.color: Theme.softBorder
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 3
                                spacing: 4

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 1
                                    Layout.fillHeight: true
                                    radius: Theme.radiusSm - 2
                                    color: !Config.animationsSpringEnabled
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : (stdMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05) : "transparent")
                                    border.width: !Config.animationsSpringEnabled ? 1 : 0
                                    border.color: Theme.accent
                                    MouseArea {
                                        id: stdMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setAnimationProp("springEnabled", false)
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        text: I18n.t("settings.animationspage.standard")
                                        color: !Config.animationsSpringEnabled ? Theme.text : Theme.textSub
                                        font.pixelSize: 11
                                        font.weight: Theme.fontWeightMedium
                                        font.family: Theme.fontUi
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 1
                                    Layout.fillHeight: true
                                    radius: Theme.radiusSm - 2
                                    color: Config.animationsSpringEnabled
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : (sprMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05) : "transparent")
                                    border.width: Config.animationsSpringEnabled ? 1 : 0
                                    border.color: Theme.accent
                                    MouseArea {
                                        id: sprMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setAnimationProp("springEnabled", true)
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        text: I18n.t("settings.animationspage.spring")
                                        color: Config.animationsSpringEnabled ? Theme.text : Theme.textSub
                                        font.pixelSize: 11
                                        font.weight: Theme.fontWeightMedium
                                        font.family: Theme.fontUi
                                    }
                                }
                            }
                        }
                    }

                    AnimSlider {
                        label: I18n.t("settings.animationspage.spring_stiffness")
                        subKey: "springStiffness"
                        from: 50
                        to: 500
                        step: 10
                        value: Config.animationsSpringStiffness
                        enabled: Config.animationsSpringEnabled
                    }

                    AnimSlider {
                        label: I18n.t("settings.animationspage.spring_damping")
                        subKey: "springDamping"
                        from: 5
                        to: 60
                        step: 1
                        value: Config.animationsSpringDamping
                        enabled: Config.animationsSpringEnabled
                    }

                    AnimSlider {
                        label: I18n.t("settings.animationspage.overshoot")
                        subKey: "overshoot"
                        from: 0.5
                        to: 2.0
                        step: 0.05
                        value: Config.animationsOvershoot
                        enabled: Config.animationsSpringEnabled
                        format: function(v) { return v.toFixed(2) }
                    }
                }
            }

            // --- 4. Category multipliers ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: catsCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1
                opacity: Config.animationsEnabled ? 1.0 : 0.45
                enabled: Config.animationsEnabled

                ColumnLayout {
                    id: catsCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 4

                    SettingsSearchAnchor { settingId: "animations.categories" }

                    Text {
                        text: I18n.t("settings.animationspage.category")
                        color: Theme.textSub
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.family: Theme.fontUi
                        Layout.bottomMargin: 4
                    }

                    AnimSlider {
                        label: I18n.t("settings.animationspage.windows")
                        subKey: "window"
                        from: 0.25; to: 2.0; step: 0.05
                        value: Config.animationsWindow
                        format: function(v) { return v.toFixed(2) + " ×" }
                    }
                    AnimSlider {
                        label: I18n.t("settings.animationspage.popups_and_menus")
                        subKey: "popup"
                        from: 0.25; to: 2.0; step: 0.05
                        value: Config.animationsPopup
                        format: function(v) { return v.toFixed(2) + " ×" }
                    }
                    AnimSlider {
                        label: I18n.t("settings.animationspage.element_appearance")
                        subKey: "element"
                        from: 0.25; to: 2.0; step: 0.05
                        value: Config.animationsElement
                        format: function(v) { return v.toFixed(2) + " ×" }
                    }
                    AnimSlider {
                        label: I18n.t("settings.animationspage.tab_switching")
                        subKey: "tab"
                        from: 0.25; to: 2.0; step: 0.05
                        value: Config.animationsTab
                        format: function(v) { return v.toFixed(2) + " ×" }
                    }
                    AnimSlider {
                        label: I18n.t("settings.animationspage.hover_and_press")
                        subKey: "hover"
                        from: 0.25; to: 2.0; step: 0.05
                        value: Config.animationsHover
                        format: function(v) { return v.toFixed(2) + " ×" }
                    }
                    AnimSlider {
                        label: I18n.t("settings.animationspage.panels")
                        subKey: "panel"
                        from: 0.25; to: 2.0; step: 0.05
                        value: Config.animationsPanel
                        format: function(v) { return v.toFixed(2) + " ×" }
                    }
                }
            }

            // --- 5. Reset (neutral tonal button) ---
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    implicitWidth: resetAnimLbl.implicitWidth + 24
                    height: 32
                    radius: Theme.radiusSm
                    color: resetAnimMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent"
                    border.color: Theme.softBorder; border.width: 1
                    MouseArea {
                        id: resetAnimMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: animRoot.resetAnimations()
                    }
                    Text {
                        id: resetAnimLbl
                        anchors.centerIn: parent
                        text: I18n.t("settings.animationspage.reset_to_defaults")
                        color: Theme.textSub
                        font.pixelSize: 12
                        font.family: Theme.fontUi
                    }
                }

                Item { Layout.fillWidth: true }
            }

            Item { Layout.fillHeight: true }
        }
    }
}
