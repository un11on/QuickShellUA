import QtQuick
import QtQuick.Layouts
import "../../.."
import "../.."

// Style 5 — Wave: заголовок, поточний рядок із плавним переходом і
// візуалізація реального аудіосигналу знизу. Використовує спільний
// CavaService (один процес CAVA на всі екземпляри, лише під час музики).
Item {
    id: root
    property var host: null
    anchors.fill: parent
    clip: true

    readonly property real pad: Math.max(14, Math.min(24, Math.min(width, height) * 0.075))
    readonly property bool ready: root.host !== null && root.host.phase === "ready"
    readonly property int waveHeight: Math.max(26, Math.min(62, Math.round((root.host ? root.host.height : height) * 0.16)))
    property bool _cavaAcquired: false

    Component.onCompleted: root.syncCava()
    Component.onDestruction: {
        if (root._cavaAcquired) {
            root._cavaAcquired = false
            CavaService.release()
        }
    }
    onHostChanged: root.syncCava()

    function syncCava() {
        if (!root._cavaAcquired && root.host !== null && !root.host.previewMode) {
            root._cavaAcquired = true
            CavaService.acquire()
        }
    }

    // Симетрична хвиля: низькі частоти в центрі, дзеркально до країв.
    function levelAt(index) {
        var levels = CavaService.levels
        if (!levels || levels.length === 0)
            return 0
        var half = Math.floor(CavaService.barCount / 2)
        var src = index < half ? (half - 1 - index) : (index - half)
        if (src < 0 || src >= levels.length)
            return 0
        var v = Number(levels[src])
        return isFinite(v) ? Math.max(0, Math.min(1, v)) : 0
    }

    Rectangle {
        anchors.fill: parent
        radius: root.host ? root.host.radiusPx : 18
        color: root.host
               ? root.host.withAlpha(Theme.cfgSurface,
                                     Math.min(1, root.host.bgOpacity * Theme.glassOpacity))
               : "transparent"
        border.width: root.host && root.host.bgOpacity > 0.01 ? 1 : 0
        border.color: Theme.softBorder
        clip: true

        // Акцентна підсвітка внизу під хвилею.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: parent.height * 0.38
            visible: root.host !== null && root.host.bgOpacity > 0.01
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: root.host ? root.host.withAlpha(root.host.activeColor, 0.10) : "transparent" }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.pad
        spacing: Math.max(6, Math.round((root.host ? root.host.baseFontSize : 16) * 0.32))

        // --- Заголовок треку ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 9
            visible: root.host !== null
                     && (root.host.showTitle || (root.host.showArtist && root.host.artist.length > 0))

            Rectangle {
                visible: root.host !== null && root.host.showCover && root.host.hasCover
                Layout.preferredWidth: Math.max(24, Math.round((root.host ? root.host.baseFontSize : 16) * 1.55))
                Layout.preferredHeight: Layout.preferredWidth
                Layout.alignment: Qt.AlignVCenter
                radius: Math.min(9, width / 3)
                color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.85) : Theme.cfgSurface
                clip: true

                Image {
                    anchors.fill: parent
                    source: root.host ? root.host.artUrl : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 96
                    sourceSize.height: 96
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: root.host ? root.host.animDuration(220) : 0 } }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                Text {
                    Layout.fillWidth: true
                    visible: root.host !== null && root.host.showTitle
                    text: root.host ? root.host.title : ""
                    color: root.host ? root.host.textColor : Theme.text
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.pixelSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.86))
                    font.weight: Font.DemiBold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }

                Text {
                    Layout.fillWidth: true
                    visible: root.host !== null && root.host.showArtist && root.host.artist.length > 0
                    text: root.host ? root.host.artist : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.55) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.7))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }
            }
        }

        // --- Синхронізований текст ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.ready && root.host.useSynced

            ColumnLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.max(4, Math.round((root.host ? root.host.baseFontSize : 16) * 0.34))

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.prevLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.32) : Theme.textMuted
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.78))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }

                CrossfadeText {
                    Layout.fillWidth: true
                    text: root.host ? root.host.currentLineText : ""
                    color: root.host ? root.host.activeColor : Theme.accent
                    fontFamily: root.host ? root.host.fontFamily : Theme.fontUi
                    pixelSize: Math.max(13, Math.round((root.host ? root.host.baseFontSize : 16) * 1.28))
                    fontWeight: Font.DemiBold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    lineHeight: 1.16
                    duration: root.host ? root.host.animDuration(300) : 0
                    animateChanges: root.host ? root.host.animationsEnabled : false
                }

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.nextLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.5) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 0.88))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }
            }
        }

        // --- Звичайний текст ---
        PlainLyricsScroll {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.ready && !root.host.useSynced
            host: root.host
            fontPixelSize: Math.max(10, root.host ? root.host.baseFontSize : 16)
            textColor: root.host ? root.host.textColor : Theme.text
            lineHeight: 1.38
        }

        // --- Стани ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && !root.ready

            StatusView {
                anchors.fill: parent
                host: root.host
                iconSize: 28
                titleSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.82))
                hintSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.64))
            }
        }

        // --- Хвиля CAVA ---
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: root.waveHeight
            visible: root.ready

            Row {
                id: waveRow
                anchors.fill: parent
                spacing: 2
                visible: CavaService.available

                Repeater {
                    model: CavaService.barCount

                    delegate: Item {
                        id: barSlot
                        required property int index
                        width: Math.max(1, (waveRow.width - (CavaService.barCount - 1) * waveRow.spacing)
                                       / Math.max(1, CavaService.barCount))
                        height: waveRow.height

                        Rectangle {
                            anchors.bottom: parent.bottom
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            radius: width / 2
                            height: Math.max(2, root.levelAt(barSlot.index) * parent.height)
                            color: root.host
                                   ? root.host.withAlpha(root.host.activeColor,
                                                         0.34 + 0.66 * root.levelAt(barSlot.index))
                                   : Theme.accent

                            Behavior on height {
                                NumberAnimation {
                                    duration: root.host && root.host.animationsEnabled ? 90 : 0
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: !CavaService.available
                text: I18n.t("widgets.widgets.lyrics.wavestyle.cava_unavailable")
                color: root.host ? root.host.withAlpha(root.host.textColor, 0.45) : Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
            }
        }
    }
}
