import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import ".."

// ============================================================================
// WinterAtmosphereTab — вкладка «Зима» у Зовнішньому вигляді.
// Стримана, анти-слоп зимова атмосфера: 6 чистих атмосферних перемикачів
// (без бурульок, снігових шапок, сніговиків і ялинок) + плавний слайдер
// «Насиченість» і пресети настрою/гірлянди.
// ============================================================================
ColumnLayout {
    id: winterRoot
    spacing: Theme.spaceLg

    SettingsSearchAnchor { settingId: "appearance.winter" }

    readonly property bool effectiveEnabled: Theme.winterActive
    readonly property bool anyFeatureOn: Theme.winterSnowfallActive
        || Theme.winterFrostGlassActive
        || Theme.winterBokehActive
        || Theme.winterAuroraActive
        || Theme.winterGarlandActive
        || Theme.winterMoodActive
        || Theme.winterBaublesActive
        || Theme.winterFestiveDecorActive
        || Theme.winterBarDecorActive
    readonly property bool allFeaturesOn: Config.winterAtmosphereEnabled
        && Theme.winterSnowfallActive
        && Theme.winterFrostGlassActive
        && Theme.winterBokehActive
        && Theme.winterAuroraActive
        && Theme.winterGarlandActive
        && Theme.winterMoodActive
        && Theme.winterBaublesActive
        && Theme.winterFestiveDecorActive
        && Theme.winterBarDecorActive

    function _toggleMaster(nextVal) {
        if (nextVal) {
            if (!Config.winterAtmosphereSnowfall && !Config.winterAtmosphereFrostGlass
                    && !Config.winterAtmosphereWinterBokeh && !Config.winterAtmosphereAurora
                    && !Config.winterAtmosphereGarland && !Config.winterAtmosphereWinterMood
                    && !Config.winterAtmosphereWinterBaubles && !Config.winterAtmosphereWinterFestiveDecor
                    && !Config.winterAtmosphereWinterBarDecor) {
                Config.enableAllWinterAtmosphere()
            } else {
                Config.setProp("winterAtmosphere.enabled", true)
            }
        } else {
            Config.setProp("winterAtmosphere.enabled", false)
        }
    }

    function _toggleFeature(key, nextVal) {
        if (nextVal && !Config.winterAtmosphereEnabled)
            Config.setProp("winterAtmosphere.enabled", true)
        Config.setProp("winterAtmosphere." + key, nextVal)
    }

    // ---------------- 1. Майстер-перемикач ----------------
    SettingsCard {
        title: I18n.t("settings.appearancepage.winter_title")
        listMode: true

        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_hero_title")
            subtitle: I18n.t("settings.appearancepage.winter_hero_subtitle")
            showDivider: true

            SettingsSwitch {
                checked: Config.winterAtmosphereEnabled && winterRoot.anyFeatureOn
                onToggled: function(v) { winterRoot._toggleMaster(v) }
            }
        }

        SettingsRow {
            title: {
                if (Theme.winterFromTheme && !Config.winterAtmosphereEnabled)
                    return I18n.t("settings.appearancepage.winter_status_synced", { theme: Theme.activeThemeDisplayName })
                if (Config.winterAtmosphereEnabled && !winterRoot.anyFeatureOn)
                    return I18n.t("settings.appearancepage.winter_status_all_off")
                if (Config.winterAtmosphereEnabled)
                    return I18n.t("settings.appearancepage.winter_status_overlay", { theme: Theme.activeThemeDisplayName })
                return I18n.t("settings.appearancepage.winter_status_off")
            }

            Rectangle {
                implicitHeight: 28
                implicitWidth: Math.ceil(toggleAllLbl.implicitWidth) + 18
                radius: Theme.radiusSm
                color: toggleAllMa.containsMouse
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                    : "transparent"
                border.width: DisplayScaleService.activeHairline
                border.color: Theme.softBorder

                Text {
                    id: toggleAllLbl
                    anchors.centerIn: parent
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    font.weight: Theme.fontWeightMedium
                    color: winterRoot.allFeaturesOn ? Theme.textSub : Theme.accent
                    text: winterRoot.allFeaturesOn
                        ? I18n.t("settings.appearancepage.winter_disable_all")
                        : I18n.t("settings.appearancepage.winter_enable_all")
                }

                MouseArea {
                    id: toggleAllMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (winterRoot.allFeaturesOn)
                            Config.disableAllWinterAtmosphere()
                        else
                            Config.enableAllWinterAtmosphere()
                    }
                }
            }
        }
    }

    // ---------------- 2. Шість естетичних зимових ефектів ----------------
    SettingsCard {
        title: I18n.t("settings.appearancepage.winter_customize_hint")
        listMode: true

        Repeater {
            model: [
                {
                    key: "snowfall",
                    titleKey: "settings.appearancepage.winter_card_snowfall",
                    descKey: "settings.appearancepage.winter_card_snowfall_desc"
                },
                {
                    key: "frostGlass",
                    titleKey: "settings.appearancepage.winter_card_frost_glass",
                    descKey: "settings.appearancepage.winter_card_frost_glass_desc"
                },
                {
                    key: "winterBokeh",
                    titleKey: "settings.appearancepage.winter_card_bokeh",
                    descKey: "settings.appearancepage.winter_card_bokeh_desc"
                },
                {
                    key: "aurora",
                    titleKey: "settings.appearancepage.winter_card_aurora",
                    descKey: "settings.appearancepage.winter_card_aurora_desc"
                },
                {
                    key: "garland",
                    titleKey: "settings.appearancepage.winter_card_garland",
                    descKey: "settings.appearancepage.winter_card_garland_desc"
                },
                {
                    key: "winterMood",
                    titleKey: "settings.appearancepage.winter_card_mood",
                    descKey: "settings.appearancepage.winter_card_mood_desc"
                }
            ]

            delegate: SettingsRow {
                id: featRow
                required property var modelData
                required property int index
                readonly property bool isOn: {
                    var k = modelData.key
                    if (k === "snowfall") return Theme.winterSnowfallActive
                    if (k === "frostGlass") return Theme.winterFrostGlassActive
                    if (k === "winterBokeh") return Theme.winterBokehActive
                    if (k === "aurora") return Theme.winterAuroraActive
                    if (k === "garland") return Theme.winterGarlandActive
                    if (k === "winterMood") return Theme.winterMoodActive
                    return false
                }

                title: I18n.t(modelData.titleKey)
                subtitle: I18n.t(modelData.descKey)
                showDivider: index < 5

                SettingsSwitch {
                    checked: featRow.isOn
                    onToggled: function(v) { winterRoot._toggleFeature(featRow.modelData.key, v) }
                }
            }
        }
    }

    // ---------------- 2B. Святковий декор (2 чисті статичні елементи, 0% CPU) ----------------
    SettingsCard {
        title: I18n.t("settings.appearancepage.winter_festive_decor_section")
        listMode: true

        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_card_baubles")
            subtitle: I18n.t("settings.appearancepage.winter_card_baubles_desc")
            showDivider: true

            SettingsSwitch {
                checked: Theme.winterBaublesActive
                onToggled: function(v) { winterRoot._toggleFeature("winterBaubles", v) }
            }
        }

        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_card_festive_decor")
            subtitle: I18n.t("settings.appearancepage.winter_card_festive_decor_desc")
            showDivider: true

            SettingsSwitch {
                checked: Theme.winterFestiveDecorActive
                onToggled: function(v) { winterRoot._toggleFeature("winterFestiveDecor", v) }
            }
        }

        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_card_bar_decor")
            subtitle: I18n.t("settings.appearancepage.winter_card_bar_decor_desc")
            showDivider: false

            SettingsSwitch {
                checked: Theme.winterBarDecorActive
                onToggled: function(v) { winterRoot._toggleFeature("winterBarDecor", v) }
            }
        }
    }

    // ---------------- 3. Параметри відображення (Насиченість, Настрій, Гірлянда, Частинки) ----------------
    SettingsCard {
        title: I18n.t("settings.appearancepage.winter_settings_section")
        listMode: true

        // Плавний слайдер «Насиченість» (масштабує прозорість/інтенсивність усіх 6 ефектів)
        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_richness")
            subtitle: I18n.t("settings.appearancepage.winter_richness_desc")
            showDivider: true

            SettingsSlider {
                Layout.preferredWidth: 230
                from: 0.20
                to: 1.00
                stepSize: 0.05
                value: Config.winterAtmosphereIntensityScale
                valueText: Math.round(Config.winterAtmosphereIntensityScale * 100) + "%"
                onMoved: function(v) { Config.setWinterIntensityScale(v) }
            }
        }

        // Палітра «Зимовий настрій» (3 пресети)
        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_mood_palette")
            showDivider: true

            Repeater {
                model: [
                    { id: "arctic_night", key: "settings.appearancepage.winter_mood_arctic_night" },
                    { id: "frost_dawn",   key: "settings.appearancepage.winter_mood_frost_dawn" },
                    { id: "cozy_evening", key: "settings.appearancepage.winter_mood_cozy_evening" }
                ]
                delegate: Rectangle {
                    id: moodChip
                    required property var modelData
                    readonly property bool active: Config.winterAtmosphereWinterMoodPreset === modelData.id
                    implicitHeight: 28
                    implicitWidth: Math.ceil(moodLabel.implicitWidth) + 18
                    radius: Theme.radiusSm
                    color: active
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (moodMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                    border.width: DisplayScaleService.activeHairline
                    border.color: active ? Theme.accent : Theme.softBorder

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                    Text {
                        id: moodLabel
                        anchors.centerIn: parent
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Theme.fontWeightMedium
                        color: moodChip.active ? Theme.text : Theme.textSub
                        text: I18n.t(moodChip.modelData.key)
                    }

                    MouseArea {
                        id: moodMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!Config.winterAtmosphereEnabled)
                                Config.setProp("winterAtmosphere.enabled", true)
                            if (!Config.winterAtmosphereWinterMood)
                                Config.setProp("winterAtmosphere.winterMood", true)
                            Config.setProp("winterAtmosphere.winterMoodPreset", moodChip.modelData.id)
                        }
                    }
                }
            }
        }

        // Колір гірлянди (мікро-LED)
        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_garland_color")
            showDivider: true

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
                    implicitWidth: Math.ceil(palLabel.implicitWidth) + 18
                    radius: Theme.radiusSm
                    color: active
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (palMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                    border.width: DisplayScaleService.activeHairline
                    border.color: active ? Theme.accent : Theme.softBorder

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                    Text {
                        id: palLabel
                        anchors.centerIn: parent
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Theme.fontWeightMedium
                        color: palChip.active ? Theme.text : Theme.textSub
                        text: I18n.t(palChip.modelData.key)
                    }

                    MouseArea {
                        id: palMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Config.setProp("winterAtmosphere.garlandPalette", palChip.modelData.id)
                    }
                }
            }
        }

        // Режим частинок (FastParticles: Snow / Rain / Sakura / Fireflies)
        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_particle_mode")

            Repeater {
                model: [
                    { id: "snow",      key: "settings.appearancepage.particle_snow" },
                    { id: "rain",      key: "settings.appearancepage.particle_rain" },
                    { id: "sakura",    key: "settings.appearancepage.particle_sakura" },
                    { id: "fireflies", key: "settings.appearancepage.particle_fireflies" }
                ]
                delegate: Rectangle {
                    id: modeChip
                    required property var modelData
                    readonly property bool active: Config.winterAtmosphereParticleMode === modelData.id
                    implicitHeight: 28
                    implicitWidth: Math.ceil(modeLabel.implicitWidth) + 18
                    radius: Theme.radiusSm
                    color: active
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (modeMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                    border.width: DisplayScaleService.activeHairline
                    border.color: active ? Theme.accent : Theme.softBorder

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                    Text {
                        id: modeLabel
                        anchors.centerIn: parent
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Theme.fontWeightMedium
                        color: modeChip.active ? Theme.text : Theme.textSub
                        text: I18n.t(modeChip.modelData.key)
                    }

                    MouseArea {
                        id: modeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!Config.winterAtmosphereEnabled)
                                Config.setProp("winterAtmosphere.enabled", true)
                            if (!Config.winterAtmosphereSnowfall)
                                Config.setProp("winterAtmosphere.snowfall", true)
                            Config.setProp("winterAtmosphere.particleMode", modeChip.modelData.id)
                        }
                    }
                }
            }
        }
    }
}
