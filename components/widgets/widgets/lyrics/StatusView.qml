import QtQuick
import QtQuick.Layouts
import "../../.."

// Акуратні стани очікування / завантаження / відсутності тексту + швидкий ручний пошук.
Item {
    id: root

    property var host: null
    property int iconSize: 26
    property int titleSize: 13
    property int hintSize: 10
    property color titleColor: host ? host.textColor : Theme.text
    property color hintColor: host ? host.withAlpha(host.textColor, 0.55) : Theme.textSub
    readonly property real hairline: DisplayScaleService.activeHairline

    function iconGlyph() {
        if (!root.host)
            return "󰝛"
        switch (root.host.phase) {
        case "waiting": return "󰝛"
        case "video": return "󰕧"
        case "loading": return "󰈙"
        case "unavailable": return "󰈙"
        case "error": return "󰅛"
        default: return "󰈙"
        }
    }

    function titleText() {
        if (!root.host)
            return ""
        switch (root.host.phase) {
        case "waiting": return I18n.t("widgets.widgets.lyrics.statusview.no_active_track")
        case "video": return I18n.t("widgets.widgets.lyrics.statusview.video_has_no_lyrics")
        case "loading": return I18n.t("mediaplayerpanel.searching_for_lyrics")
        case "unavailable": return I18n.t("mediaplayerpanel.lyrics_not_found")
        case "error": return I18n.t("mediaplayerpanel.failed_to_load_lyrics")
        default: return I18n.t("mediaplayerpanel.lyrics_not_loaded_yet")
        }
    }

    function hintText() {
        if (!root.host)
            return ""
        switch (root.host.phase) {
        case "waiting": return I18n.t("widgets.widgets.lyrics.statusview.play_music_to_see_lyrics")
        case "video": return I18n.t("widgets.widgets.lyrics.statusview.lyrics_are_available_for_music_tracks")
        case "unavailable": return I18n.t("mediaplayerpanel.not_found_manual_hint")
        case "error": return I18n.t("widgets.widgets.lyrics.statusview.click_to_try_again")
        default: return ""
        }
    }

    readonly property bool canRetry: root.host !== null
        && (root.host.phase === "unavailable" || root.host.phase === "error")

    ColumnLayout {
        anchors.centerIn: parent
        width: Math.min(Math.max(130, parent.width - 28), 460)
        spacing: Math.max(5, Math.round(root.titleSize * 0.45))

        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: root.iconGlyph()
            color: root.host ? root.host.withAlpha(root.host.activeColor, 0.82) : Theme.accent
            font.family: Theme.fontMono
            font.pixelSize: root.iconSize
            opacity: root.host && root.host.phase === "loading" ? 0.6 : 0.9
        }

        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: root.titleText()
            color: root.host && root.host.phase === "error" ? Theme.accentRed : root.titleColor
            font.family: root.host ? root.host.fontFamily : Theme.fontUi
            font.pixelSize: root.titleSize
            font.bold: true
            wrapMode: Text.WordWrap
        }

        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: root.hintText()
            visible: text.length > 0
            color: root.hintColor
            font.family: root.host ? root.host.fontFamily : Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: root.hintSize
            wrapMode: Text.WordWrap
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 2
            spacing: 6
            visible: root.canRetry && root.host && !root.host.previewMode

            Rectangle {
                Layout.preferredHeight: 26
                Layout.preferredWidth: manualLbl.implicitWidth + 18
                radius: 7
                color: manualMa.containsMouse
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                    : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                border.width: root.hairline
                border.color: Theme.accent

                Text {
                    id: manualLbl
                    anchors.centerIn: parent
                    text: I18n.t("mediaplayerpanel.search_manually")
                    color: Theme.accent
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: manualMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.host && typeof root.host.openManualSearch === "function") root.host.openManualSearch()
                }
            }

            Rectangle {
                Layout.preferredHeight: 26
                Layout.preferredWidth: retryLbl.implicitWidth + 16
                radius: 7
                color: retryMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface
                border.width: root.hairline
                border.color: Theme.softBorder

                Text {
                    id: retryLbl
                    anchors.centerIn: parent
                    text: I18n.t("mediaplayerpanel.try_again")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                }
                MouseArea {
                    id: retryMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.host) root.host.retry()
                }
            }
        }
    }
}
