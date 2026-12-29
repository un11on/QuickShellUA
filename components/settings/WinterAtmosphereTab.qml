import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import ".."

// ============================================================================
// WinterAtmosphereTab — вкладка «Зима» у Зовнішньому вигляді.
// Чистий 1-рівневий Libadwaita-список (SettingsCard + SettingsRow + 1px делители)
// без «матрьошки» з рамок і декоративних емодзі-плиток.
// ============================================================================
ColumnLayout {
    id: winterRoot
    spacing: Theme.spaceLg

    readonly property bool effectiveEnabled: Theme.winterActive
    readonly property bool anyFeatureOn: Theme.winterGarlandActive
        || Theme.winterSnowfallActive
        || Theme.winterSnowmenActive
        || Theme.winterFrostCapsActive
        || Theme.winterAuroraActive

    function _toggleMaster(nextVal) {
        if (nextVal) {
            Config.enableAllWinterAtmosphere()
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
                visible: Config.winterAtmosphereEnabled && !(Theme.winterGarlandActive
                    && Theme.winterSnowfallActive && Theme.winterSnowmenActive
                    && Theme.winterFrostCapsActive && Theme.winterAuroraActive)
                implicitHeight: 28
                implicitWidth: enableAllLbl.implicitWidth + 18
                radius: Theme.radiusSm
                color: enableAllMa.containsMouse
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                    : "transparent"
                border.width: 1
                border.color: Theme.softBorder

                Text {
                    id: enableAllLbl
                    anchors.centerIn: parent
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    font.weight: Theme.fontWeightMedium
                    color: Theme.accent
                    text: I18n.t("settings.appearancepage.winter_enable_all")
                }

                MouseArea {
                    id: enableAllMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Config.enableAllWinterAtmosphere()
                }
            }
        }
    }

    // ---------------- 2. Окремі елементи (єдиний список з 1px делителями) ----------------
    SettingsCard {
        title: I18n.t("settings.appearancepage.winter_customize_hint")
        listMode: true

        Repeater {
            model: [
                {
                    key: "garland",
                    titleKey: "settings.appearancepage.winter_card_garland",
                    descKey: "settings.appearancepage.winter_card_garland_desc"
                },
                {
                    key: "snowfall",
                    titleKey: "settings.appearancepage.winter_card_snowfall",
                    descKey: "settings.appearancepage.winter_card_snowfall_desc"
                },
                {
                    key: "snowmen",
                    titleKey: "settings.appearancepage.winter_card_snowmen",
                    descKey: "settings.appearancepage.winter_card_snowmen_desc"
                },
                {
                    key: "frostCaps",
                    titleKey: "settings.appearancepage.winter_card_frost",
                    descKey: "settings.appearancepage.winter_card_frost_desc"
                },
                {
                    key: "aurora",
                    titleKey: "settings.appearancepage.winter_card_aurora",
                    descKey: "settings.appearancepage.winter_card_aurora_desc"
                }
            ]

            delegate: SettingsRow {
                id: featRow
                required property var modelData
                required property int index
                readonly property bool isOn: {
                    var k = modelData.key
                    if (k === "garland") return Theme.winterGarlandActive
                    if (k === "snowfall") return Theme.winterSnowfallActive
                    if (k === "snowmen") return Theme.winterSnowmenActive
                    if (k === "frostCaps") return Theme.winterFrostCapsActive
                    if (k === "aurora") return Theme.winterAuroraActive
                    return false
                }

                title: I18n.t(modelData.titleKey)
                subtitle: I18n.t(modelData.descKey)
                showDivider: index < 4

                SettingsSwitch {
                    checked: featRow.isOn
                    onToggled: function(v) { winterRoot._toggleFeature(featRow.modelData.key, v) }
                }
            }
        }
    }

    // ---------------- 3. Параметри відображення (1px делители, без вкладених рамок) ----------------
    SettingsCard {
        title: I18n.t("settings.appearancepage.winter_richness")
        listMode: true

        // Колір гірлянди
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
                    implicitWidth: palLabel.implicitWidth + 18
                    radius: Theme.radiusSm
                    color: active
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (palMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                    border.width: 1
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

        // Насиченість
        SettingsRow {
            title: I18n.t("settings.appearancepage.winter_richness")
            showDivider: true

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
                    implicitWidth: intLabel.implicitWidth + 18
                    radius: Theme.radiusSm
                    color: active
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (intMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                    border.width: 1
                    border.color: active ? Theme.accent : Theme.softBorder

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                    Text {
                        id: intLabel
                        anchors.centerIn: parent
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Theme.fontWeightMedium
                        color: intChip.active ? Theme.text : Theme.textSub
                        text: I18n.t(intChip.modelData.key)
                    }

                    MouseArea {
                        id: intMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Config.setProp("winterAtmosphere.intensity", intChip.modelData.id)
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
                    implicitWidth: modeLabel.implicitWidth + 18
                    radius: Theme.radiusSm
                    color: active
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (modeMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                    border.width: 1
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
