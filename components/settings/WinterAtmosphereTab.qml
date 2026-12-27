import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import ".."

// ============================================================================
// WinterAtmosphereTab — 5-та вкладка Appearance Studio («Зима» / «Winter»).
// 1 клік по головному тумблеру миттєво вмикає ВСІ новорічні ефекти поверх
// будь-якої теми, а 6 карток нижче дозволяють вимкнути зайве.
// ============================================================================
ColumnLayout {
    id: winterRoot
    spacing: 12

    readonly property bool effectiveEnabled: Theme.winterActive
    readonly property bool anyFeatureOn: Theme.winterGarlandActive
        || Theme.winterSnowfallActive
        || Theme.winterSnowmenActive
        || Theme.winterFrostCapsActive
        || Theme.winterAuroraActive

    function _toggleMaster() {
        if (!Config.winterAtmosphereEnabled) {
            Config.enableAllWinterAtmosphere()
        } else {
            Config.setProp("winterAtmosphere.enabled", false)
        }
    }

    function _toggleFeature(key, currentVal) {
        var nextVal = !currentVal
        if (nextVal && !Config.winterAtmosphereEnabled)
            Config.setProp("winterAtmosphere.enabled", true)
        Config.setProp("winterAtmosphere." + key, nextVal)
    }

    // ---------------- 1. HERO CARD: 1 CLICK ENABLES EVERYTHING ----------------
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: heroCol.implicitHeight + 28
        radius: Theme.radiusLg
        color: winterRoot.effectiveEnabled
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
            : Theme.glassCard
        border.color: winterRoot.effectiveEnabled
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)
            : Theme.softBorder
        border.width: 1

        ColumnLayout {
            id: heroCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    width: 42; height: 42; radius: 12
                    color: winterRoot.effectiveEnabled ? Theme.accent : Theme.bgSurface
                    border.color: winterRoot.effectiveEnabled ? Theme.accent : Theme.softBorder
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        text: "❄"
                        font.pixelSize: 20
                        color: winterRoot.effectiveEnabled ? Theme.contrastText(Theme.accent) : Theme.textSub
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    Text {
                        font.family: Theme.fontUi
                        text: I18n.t("settings.appearancepage.winter_hero_title")
                        color: Theme.text
                        font.pixelSize: 15
                        font.weight: Font.Bold
                    }

                    Text {
                        Layout.fillWidth: true
                        font.family: Theme.fontUi
                        text: I18n.t("settings.appearancepage.winter_hero_subtitle")
                        color: Theme.textSub
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }
                }

                SolarSwitch {
                    checked: Config.winterAtmosphereEnabled && winterRoot.anyFeatureOn
                    onToggled: winterRoot._toggleMaster()
                }
            }

            // Live status strip + quick "Enable all again" button when partially off
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: statusRow.implicitHeight + 10
                    radius: Theme.radiusSm
                    color: Theme.bgSurface
                    border.color: winterRoot.effectiveEnabled
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                        : Theme.softBorder
                    border.width: 1

                    RowLayout {
                        id: statusRow
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        anchors.topMargin: 5
                        anchors.bottomMargin: 5
                        spacing: 8

                        Rectangle {
                            width: 8; height: 8; radius: 4
                            color: winterRoot.effectiveEnabled && winterRoot.anyFeatureOn
                                ? Theme.accent : Theme.textMuted
                        }

                        Text {
                            Layout.fillWidth: true
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            color: Theme.text
                            elide: Text.ElideRight
                            text: {
                                if (Config.winterAtmosphereEnabled && !winterRoot.anyFeatureOn)
                                    return I18n.t("settings.appearancepage.winter_status_all_off")
                                if (Config.winterAtmosphereEnabled)
                                    return I18n.t("settings.appearancepage.winter_status_overlay", { theme: Theme.activeThemeDisplayName })
                                if (Theme.isWinterTheme && Theme.effectsEnabled)
                                    return I18n.t("settings.appearancepage.winter_status_synced", { theme: Theme.activeThemeDisplayName })
                                return I18n.t("settings.appearancepage.winter_status_off")
                            }
                        }
                    }
                }

                Rectangle {
                    visible: Config.winterAtmosphereEnabled && !(Theme.winterGarlandActive
                        && Theme.winterSnowfallActive
                        && Theme.winterSnowmenActive && Theme.winterFrostCapsActive && Theme.winterAuroraActive)
                    implicitHeight: 28
                    implicitWidth: enableAllLabel.implicitWidth + 18
                    radius: Theme.radiusSm
                    color: Theme.accent

                    Text {
                        id: enableAllLabel
                        anchors.centerIn: parent
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Theme.contrastText(Theme.accent)
                        text: I18n.t("settings.appearancepage.winter_enable_all")
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Config.enableAllWinterAtmosphere()
                    }
                }
            }
        }
    }

    // ---------------- 2. 6 CLEAR TOGGLE CARDS (2 COLUMNS) ----------------
    Text {
        font.family: Theme.fontUi
        text: I18n.t("settings.appearancepage.winter_customize_hint")
        color: Theme.textSub
        font.pixelSize: 11
        font.weight: Font.DemiBold
        Layout.leftMargin: 2
    }

    GridLayout {
        Layout.fillWidth: true
        columns: 2
        columnSpacing: 10
        rowSpacing: 10

        Repeater {
            model: [
                {
                    key: "garland",
                    icon: "✨",
                    titleKey: "settings.appearancepage.winter_card_garland",
                    descKey: "settings.appearancepage.winter_card_garland_desc",
                    span: 1
                },
                {
                    key: "snowfall",
                    icon: "🌨",
                    titleKey: "settings.appearancepage.winter_card_snowfall",
                    descKey: "settings.appearancepage.winter_card_snowfall_desc",
                    span: 1
                },
                {
                    key: "snowmen",
                    icon: "⛄",
                    titleKey: "settings.appearancepage.winter_card_snowmen",
                    descKey: "settings.appearancepage.winter_card_snowmen_desc",
                    span: 1
                },
                {
                    key: "frostCaps",
                    icon: "🧊",
                    titleKey: "settings.appearancepage.winter_card_frost",
                    descKey: "settings.appearancepage.winter_card_frost_desc",
                    span: 1
                },
                {
                    key: "aurora",
                    icon: "🌌",
                    titleKey: "settings.appearancepage.winter_card_aurora",
                    descKey: "settings.appearancepage.winter_card_aurora_desc",
                    span: 2
                }
            ]

            delegate: Rectangle {
                id: card
                required property var modelData
                readonly property bool isOn: {
                    var k = modelData.key
                    if (k === "garland") return Theme.winterGarlandActive
                    if (k === "snowfall") return Theme.winterSnowfallActive
                    if (k === "snowmen") return Theme.winterSnowmenActive
                    if (k === "frostCaps") return Theme.winterFrostCapsActive
                    if (k === "aurora") return Theme.winterAuroraActive
                    return false
                }

                Layout.fillWidth: true
                Layout.columnSpan: modelData.span || 1
                implicitHeight: cardInner.implicitHeight + 20
                radius: Theme.radiusMd
                color: isOn
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.11)
                    : Theme.glassCard
                border.width: 1
                border.color: isOn
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42)
                    : Theme.softBorder

                RowLayout {
                    id: cardInner
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 10

                    Rectangle {
                        width: 34; height: 34; radius: 9
                        color: card.isOn
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : Theme.bgSurface
                        border.width: 1
                        border.color: card.isOn ? Theme.accent : Theme.softBorder

                        Text {
                            anchors.centerIn: parent
                            text: card.modelData.icon
                            font.pixelSize: 16
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            font.family: Theme.fontUi
                            text: I18n.t(card.modelData.titleKey)
                            color: Theme.text
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            font.family: Theme.fontUi
                            text: I18n.t(card.modelData.descKey)
                            color: Theme.textSub
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            wrapMode: Text.WordWrap
                        }
                    }

                    SolarSwitch {
                        checked: card.isOn
                        onToggled: winterRoot._toggleFeature(card.modelData.key, card.isOn)
                    }
                }
            }
        }
    }

    // ---------------- 3. 2 COMPACT CHIP ROWS (GARLAND COLOR + INTENSITY) ----------------
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: chipsCol.implicitHeight + 22
        radius: Theme.radiusMd
        color: Theme.glassCard
        border.color: Theme.softBorder
        border.width: 1

        ColumnLayout {
            id: chipsCol
            anchors.fill: parent
            anchors.margins: 11
            spacing: 10

            // Row 1: Garland color
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    font.family: Theme.fontUi
                    text: I18n.t("settings.appearancepage.winter_garland_color")
                    color: Theme.text
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    Layout.preferredWidth: 130
                }

                Repeater {
                    model: [
                        { id: "classic", key: "settings.appearancepage.winter_palette_classic" },
                        { id: "theme",   key: "settings.appearancepage.winter_palette_theme" },
                        { id: "icy",     key: "settings.appearancepage.winter_palette_icy" }
                    ]
                    delegate: Rectangle {
                        id: palChip
                        required property var modelData
                        readonly property bool active: Config.winterAtmosphereGarlandPalette === modelData.id
                        implicitHeight: 28
                        implicitWidth: palLabel.implicitWidth + 22
                        radius: 14
                        color: active ? Theme.accent : Theme.bgSurface
                        border.width: 1
                        border.color: active ? Theme.accent : Theme.softBorder

                        Text {
                            id: palLabel
                            anchors.centerIn: parent
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: palChip.active ? Font.DemiBold : Font.Normal
                            color: palChip.active ? Theme.contrastText(Theme.accent) : Theme.text
                            text: I18n.t(palChip.modelData.key)
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.setProp("winterAtmosphere.garlandPalette", palChip.modelData.id)
                        }
                    }
                }

                Item { Layout.fillWidth: true }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.softBorder; opacity: 0.55 }

            // Row 2: Richness / Intensity
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    font.family: Theme.fontUi
                    text: I18n.t("settings.appearancepage.winter_richness")
                    color: Theme.text
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    Layout.preferredWidth: 130
                }

                Repeater {
                    model: [
                        { id: "gentle",  key: "settings.appearancepage.intensity_gentle" },
                        { id: "festive", key: "settings.appearancepage.intensity_festive" },
                        { id: "max",     key: "settings.appearancepage.intensity_max" }
                    ]
                    delegate: Rectangle {
                        id: intChip
                        required property var modelData
                        readonly property bool active: Config.winterAtmosphereIntensity === modelData.id
                        implicitHeight: 28
                        implicitWidth: intLabel.implicitWidth + 22
                        radius: 14
                        color: active ? Theme.accent : Theme.bgSurface
                        border.width: 1
                        border.color: active ? Theme.accent : Theme.softBorder

                        Text {
                            id: intLabel
                            anchors.centerIn: parent
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: intChip.active ? Font.DemiBold : Font.Normal
                            color: intChip.active ? Theme.contrastText(Theme.accent) : Theme.text
                            text: I18n.t(intChip.modelData.key)
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.setProp("winterAtmosphere.intensity", intChip.modelData.id)
                        }
                    }
                }

                Item { Layout.fillWidth: true }
            }
        }
    }
}
