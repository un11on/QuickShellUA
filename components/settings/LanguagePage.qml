import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

Item {
    id: languageRoot

    readonly property string currentLanguage: Config.interfaceLanguage

    readonly property var options: [
        { code: "uk", codeLabel: I18n.t("language.uk_code"), label: I18n.t("language.native_uk"), description: I18n.t("language.uk_description") },
        { code: "en", codeLabel: I18n.t("language.en_code"), label: I18n.t("language.native_en"), description: I18n.t("language.en_description") }
    ]

    readonly property var fontPresets: [
        { id: "clean",           titleKey: "language.font_preset_clean",           boldBadge: false, weight: Font.Normal,   titleWeight: Font.Medium },
        { id: "bold_ui",         titleKey: "language.font_preset_bold_ui",         boldBadge: true,  weight: Font.DemiBold, titleWeight: Font.Bold },
        { id: "serif_bold",      titleKey: "language.font_preset_serif_bold",      boldBadge: true,  weight: Font.DemiBold, titleWeight: Font.Bold },
        { id: "expressive",      titleKey: "language.font_preset_expressive",      boldBadge: false, weight: Font.Normal,   titleWeight: Font.Medium },
        { id: "mono",            titleKey: "language.font_preset_mono",            boldBadge: false, weight: Font.Normal,   titleWeight: Font.Medium },
        { id: "mono_bold",       titleKey: "language.font_preset_mono_bold",       boldBadge: true,  weight: Font.DemiBold, titleWeight: Font.Bold },
        { id: "serif_clean",     titleKey: "language.font_preset_serif_clean",     boldBadge: false, weight: Font.Normal,   titleWeight: Font.Medium },
        { id: "condensed",       titleKey: "language.font_preset_condensed",       boldBadge: false, weight: Font.Normal,   titleWeight: Font.Medium },
        { id: "soft_ui",         titleKey: "language.font_preset_soft_ui",         boldBadge: false, weight: Font.Normal,   titleWeight: Font.Medium },
        { id: "expressive_bold", titleKey: "language.font_preset_expressive_bold", boldBadge: true,  weight: Font.Bold,     titleWeight: Font.Bold }
    ]

    Flickable {
        id: pageScroll
        anchors.fill: parent
        contentHeight: contentCol.implicitHeight + 28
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
            spacing: Theme.spaceMd

            SettingsPageHeader {
                title: I18n.t("settingssidebar.language_fonts")
                subtitle: I18n.t("language.description")
            }

            // --- 1. Compact 2-column Language Row (58 px) ---
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                SettingsSearchAnchor { settingId: "language.interface" }

                Repeater {
                    model: languageRoot.options

                    delegate: Rectangle {
                        id: optionCard
                        required property var modelData
                        readonly property bool selected: languageRoot.currentLanguage === modelData.code

                        Layout.fillWidth: true
                        Layout.preferredHeight: 58
                        radius: Theme.radiusMd
                        color: selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                            : (optionMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                        border.color: selected ? Theme.accent : Theme.softBorder
                        border.width: selected ? 1.5 : 1

                        Behavior on color { enabled: Theme.animEnabled; ColorAnimation { duration: Theme.animFast } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 10

                            Rectangle {
                                Layout.preferredWidth: 34
                                Layout.preferredHeight: 34
                                radius: 9
                                color: optionCard.selected
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                    : Theme.glassSurface
                                border.color: optionCard.selected ? Theme.accent : Theme.softBorder
                                border.width: 1

                                Text {
                                    anchors.centerIn: parent
                                    text: optionCard.modelData.codeLabel
                                    color: optionCard.selected ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                    font.bold: true
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: optionCard.modelData.label
                                    color: Theme.text
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 13
                                    font.weight: Theme.fontWeightBold
                                    elide: Text.ElideRight
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: optionCard.modelData.description
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 10
                                    font.weight: Theme.fontWeightRegular
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                visible: optionCard.selected
                                Layout.preferredWidth: 20
                                Layout.preferredHeight: 20
                                radius: 10
                                color: Theme.accent

                                Text {
                                    anchors.centerIn: parent
                                    text: "✓"
                                    color: Theme.textDark
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                            }
                        }

                        MouseArea {
                            id: optionMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.setInterfaceLanguage(optionCard.modelData.code)
                        }
                    }
                }
            }

            // --- 2. Compact 10-Preset Fonts Grid (2 cols × 5 rows, 54 px tiles) ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: fontsCol.implicitHeight + 22
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                ColumnLayout {
                    id: fontsCol
                    anchors.fill: parent
                    anchors.margins: 11
                    spacing: 9

                    SettingsSearchAnchor { settingId: "language.fonts" }

                    // Single-line header: icon + title + active font + Reset
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: "󰛖"
                            color: Theme.accent
                            font.family: Theme.iconFont
                            font.pixelSize: 16
                        }

                        Text {
                            text: I18n.t("language.fonts_title")
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            font.weight: Theme.fontWeightBold
                        }

                        Text {
                            Layout.fillWidth: true
                            text: "· " + Theme.fontFamily
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            font.weight: Theme.fontWeightRegular
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            implicitWidth: resetLbl.implicitWidth + 14
                            implicitHeight: 24
                            radius: Theme.radiusSm - 1
                            color: resetMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                            border.color: Theme.softBorder
                            border.width: 1

                            Text {
                                id: resetLbl
                                anchors.centerIn: parent
                                text: I18n.t("language.fonts_reset")
                                color: Theme.textSub
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.weight: Theme.fontWeightMedium
                            }

                            MouseArea {
                                id: resetMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.applyFontPreset("clean")
                            }
                        }
                    }

                    // 2 columns × 5 rows = 10 ultra-compact tiles (54 px each)
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 8
                        rowSpacing: 8

                        Repeater {
                            model: languageRoot.fontPresets

                            delegate: Rectangle {
                                id: fCard
                                required property var modelData
                                readonly property bool selected: Config.typographyFontPreset === modelData.id
                                readonly property string resolvedFamily: Theme.presetResolvedFamily(modelData.id)

                                Layout.fillWidth: true
                                Layout.preferredHeight: 54
                                radius: Theme.radiusSm + 2
                                color: selected
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                    : (fMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface)
                                border.color: selected ? Theme.accent : Theme.softBorder
                                border.width: selected ? 1.5 : 1

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    anchors.topMargin: 7
                                    anchors.bottomMargin: 7
                                    spacing: 2

                                    // Line 1: preset name (own font & weight) + Bold badge / active check
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Text {
                                            Layout.fillWidth: true
                                            text: I18n.t(fCard.modelData.titleKey)
                                            color: Theme.text
                                            font.family: fCard.resolvedFamily
                                            font.pixelSize: 12
                                            font.weight: fCard.modelData.titleWeight
                                            elide: Text.ElideRight
                                        }

                                        Rectangle {
                                            visible: fCard.modelData.boldBadge
                                            implicitWidth: boldBadgeTxt.implicitWidth + 8
                                            implicitHeight: 15
                                            radius: 7
                                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                            Text {
                                                id: boldBadgeTxt
                                                anchors.centerIn: parent
                                                text: I18n.t("language.fonts_badge_bold")
                                                color: Theme.accent
                                                font.family: Theme.fontMono
                                                font.pixelSize: 8
                                                font.bold: true
                                            }
                                        }

                                        Text {
                                            visible: fCard.selected
                                            text: "✓"
                                            color: Theme.accent
                                            font.pixelSize: 11
                                            font.bold: true
                                        }
                                    }

                                    // Line 2: font name + live Ukrainian preview in preset's font & weight
                                    Text {
                                        Layout.fillWidth: true
                                        text: fCard.resolvedFamily + " • Київ 12:34"
                                        color: fCard.selected ? Theme.textSub : Theme.textMuted
                                        font.family: fCard.resolvedFamily
                                        font.pixelSize: 10
                                        font.weight: fCard.modelData.weight
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    id: fMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.applyFontPreset(fCard.modelData.id)
                                }
                            }
                        }
                    }
                }
            }

            // --- 3. Авто-адаптація DPI та шрифтів (DisplayScaleService) ---
            SettingsCard {
                Layout.fillWidth: true

                SettingsToggleRow {
                    title: I18n.t("display_scale.auto_adapt_title")
                    subtitle: DisplayScaleService.activeSummary
                    checked: Config.displayAutoAdaptDpi
                    onToggled: Config.setProp("Display.autoAdaptDpi", !Config.displayAutoAdaptDpi)
                }
            }

            // --- 4. Single compact footer note ---
            Text {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                Layout.rightMargin: 4
                text: I18n.t("language.fonts_instant_note")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }
    }
}
