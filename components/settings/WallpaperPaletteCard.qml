import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "."

// ============================================================================
// WallpaperPaletteCard — native Rust `qsua palette` 4-harmony picker and
// opt-in Kitty / GTK include-file synchronization card in AppearancePage.
// Zero idle CPU: extracts strictly once per wallpaper on open/refresh.
// ============================================================================
SettingsCard {
    id: card

    property string selectedHarmony: Config.paletteHarmony

    title: I18n.t("wallPalette.card_title")
    hint: WallpaperPaletteService.extracting
        ? "…"
        : (WallpaperPaletteService.activeWallpaperPath.length > 0
            ? WallpaperPaletteService.activeWallpaperPath.split("/").pop()
            : "")

    Component.onCompleted: {
        card.selectedHarmony = Config.paletteHarmony
        if (WallpaperPaletteService.activeWallpaperPath.length > 0)
            WallpaperPaletteService.extractAndPreview(WallpaperPaletteService.activeWallpaperPath, false)
    }

    Connections {
        target: WallpaperPaletteService
        function onActiveWallpaperPathChanged() {
            if (card.visible && WallpaperPaletteService.activeWallpaperPath.length > 0)
                WallpaperPaletteService.extractAndPreview(WallpaperPaletteService.activeWallpaperPath, false)
        }
    }

    SettingsSearchAnchor {
        settingId: "appearance.wallpaper_palette"
    }

    readonly property var harmonyDefs: [
        { id: "calm",       titleKey: "wallPalette.harmony_calm",       descKey: "wallPalette.harmony_calm_desc" },
        { id: "vibrant",    titleKey: "wallPalette.harmony_vibrant",    descKey: "wallPalette.harmony_vibrant_desc" },
        { id: "monochrome", titleKey: "wallPalette.harmony_monochrome", descKey: "wallPalette.harmony_monochrome_desc" },
        { id: "contrast",   titleKey: "wallPalette.harmony_contrast",   descKey: "wallPalette.harmony_contrast_desc" }
    ]

    Text {
        visible: WallpaperPaletteService.activeWallpaperPath.length === 0
        Layout.fillWidth: true
        text: I18n.t("wallPalette.no_wallpaper")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: 11
        wrapMode: Text.WordWrap
    }

    // ---- 4 Harmony preview cards (2x2 grid) ----
    GridLayout {
        visible: WallpaperPaletteService.activeWallpaperPath.length > 0
        Layout.fillWidth: true
        columns: width >= 460 ? 2 : 1
        columnSpacing: 8
        rowSpacing: 8

        Repeater {
            model: card.harmonyDefs

            delegate: Rectangle {
                id: hCard
                required property var modelData
                readonly property string hId: modelData.id
                readonly property bool selected: card.selectedHarmony === hId
                readonly property var pal: (WallpaperPaletteService.harmonies && WallpaperPaletteService.harmonies[hId])
                    ? WallpaperPaletteService.harmonies[hId] : null

                Layout.fillWidth: true
                implicitHeight: hCol.implicitHeight + 18
                radius: Theme.radiusSm
                color: selected
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                    : (hMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface)
                border.width: selected ? 1.5 : Theme.hairline
                border.color: selected ? Theme.accent : Theme.softBorder

                Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                ColumnLayout {
                    id: hCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 9
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t(hCard.modelData.titleKey)
                            color: hCard.selected ? Theme.accent : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        // Contrast ratio badge for Contrast harmony (or any loaded palette)
                        Rectangle {
                            visible: hCard.pal !== null && Number(hCard.pal.contrastRatio || 0) > 0
                            Layout.preferredHeight: 18
                            Layout.preferredWidth: crTxt.implicitWidth + 10
                            radius: 5
                            color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)

                            Text {
                                id: crTxt
                                anchors.centerIn: parent
                                text: hCard.pal ? (Number(hCard.pal.contrastRatio).toFixed(1) + ":1") : ""
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t(hCard.modelData.descKey)
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    // 5 color preview dots (bg, surface, card, accent, accentSoft, text)
                    Row {
                        spacing: 5
                        visible: hCard.pal !== null

                        Repeater {
                            model: hCard.pal
                                ? [hCard.pal.bg, hCard.pal.surface, hCard.pal.card, hCard.pal.accent, hCard.pal.accentSoft, hCard.pal.text]
                                : []

                            delegate: Rectangle {
                                required property string modelData
                                width: 16
                                height: 16
                                radius: 8
                                color: modelData
                                border.width: Theme.hairline
                                border.color: Qt.rgba(1, 1, 1, 0.22)
                            }
                        }
                    }
                }

                MouseArea {
                    id: hMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        card.selectedHarmony = hCard.hId
                        Config.setProp("Palette.harmony", hCard.hId)
                    }
                }
            }
        }
    }

    // ---- Apply & Refresh row ----
    RowLayout {
        visible: WallpaperPaletteService.activeWallpaperPath.length > 0
        Layout.fillWidth: true
        spacing: 8

        StudioButton {
            label: WallpaperPaletteService.applying
                ? I18n.t("wallPalette.applying")
                : I18n.t("wallPalette.apply_btn")
            primary: true
            enabled: !WallpaperPaletteService.applying && !WallpaperPaletteService.extracting
            onClicked: WallpaperPaletteService.applyHarmony(card.selectedHarmony, WallpaperPaletteService.activeWallpaperPath)
        }

        StudioButton {
            label: I18n.t("wallPalette.refresh_btn")
            primary: false
            enabled: !WallpaperPaletteService.extracting
            onClicked: WallpaperPaletteService.extractAndPreview(WallpaperPaletteService.activeWallpaperPath, true)
        }

        Item { Layout.fillWidth: true }

        Text {
            visible: WallpaperPaletteService.lastSynced && WallpaperPaletteService.lastSynced.length > 0
            text: I18n.t("wallPalette.synced_notice", {
                targets: (WallpaperPaletteService.lastSynced || []).join(", ").toUpperCase()
            })
            color: Theme.accentGreen
            font.family: Theme.fontMono
            font.pixelSize: 10
        }
    }

    // ---- Error line ----
    Text {
        visible: WallpaperPaletteService.lastError.length > 0
        Layout.fillWidth: true
        text: WallpaperPaletteService.lastError
        color: Theme.accentRed
        font.family: Theme.fontMono
        font.pixelSize: 10
        wrapMode: Text.WordWrap
    }

    Rectangle {
        Layout.fillWidth: true
        height: Theme.hairline
        color: Theme.softBorder
        opacity: 0.7
    }

    // ---- Opt-in toggles (all default false) ----
    SettingsToggleRow {
        icon: "󰏘"
        title: I18n.t("wallPalette.auto_extract_title")
        subtitle: I18n.t("wallPalette.auto_extract_desc")
        checked: Config.paletteAutoExtract
        onToggled: function(v) { Config.setProp("Palette.autoExtract", v) }
    }

    SettingsToggleRow {
        icon: "󰆍"
        title: I18n.t("wallPalette.sync_kitty_title")
        subtitle: I18n.t("wallPalette.sync_kitty_desc")
        checked: Config.paletteSyncKitty
        onToggled: function(v) { Config.setProp("Palette.syncKitty", v) }
    }

    SettingsToggleRow {
        icon: "󰕮"
        title: I18n.t("wallPalette.sync_gtk_title")
        subtitle: I18n.t("wallPalette.sync_gtk_desc")
        checked: Config.paletteSyncGtk
        onToggled: function(v) { Config.setProp("Palette.syncGtk", v) }
    }
}
