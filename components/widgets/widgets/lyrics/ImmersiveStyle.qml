import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import "../../.."
import "../.."

// Style 3 — Immersive: обкладинка треку на фоні з розмиттям і затемненням,
// крупний текст, плавні переходи, інформація про композицію.
Item {
    id: root
    property var host: null
    anchors.fill: parent
    clip: true

    readonly property real pad: Math.max(14, Math.min(26, Math.min(width, height) * 0.08))
    readonly property bool hasArt: root.host !== null && root.host.showCover
        && root.host.artUrl.length > 0
    readonly property real overlayAlpha: root.host
        ? Math.max(0.18, Math.min(0.94, root.host.bgOpacity * 0.88 + 0.08))
        : 0.82

    Rectangle {
        anchors.fill: parent
        radius: root.host ? root.host.radiusPx : 20
        color: root.host
               ? root.host.withAlpha(Theme.cfgBg, 0.85)
               : Theme.cfgBg
        clip: true

        // --- Розмитий фон із обкладинки ---
        Image {
            id: bgSource
            anchors.fill: parent
            visible: false
            source: root.host ? root.host.artUrl : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            sourceSize.width: 256
            sourceSize.height: 256
            smooth: true
            sourceSize.width: 256
            sourceSize.height: 256
            opacity: status === Image.Ready ? 1 : 0
        }

        MultiEffect {
            anchors.fill: parent
            visible: root.hasArt && bgSource.status === Image.Ready
            source: bgSource
            autoPaddingEnabled: false
            blurEnabled: true
            blur: 0.86
            blurMax: 32
            saturation: -0.22
            brightness: -0.28
            layer.enabled: visible
        }

        // --- Тематичний градієнт-затемнення (fallback без обкладинки) ---
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.55) : Theme.cfgSurface }
                GradientStop { position: 0.55; color: root.host ? root.host.withAlpha(Theme.cfgBg, 0.45) : Theme.cfgBg }
                GradientStop { position: 1.0; color: root.host ? root.host.withAlpha(Theme.cfgBg, 0.92) : Theme.cfgBg }
            }
            visible: !(root.hasArt && bgSource.status === Image.Ready)
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.cfgBg
            opacity: root.overlayAlpha
        }

        // Легкий акцентний відблиск у верхньому куті.
        Rectangle {
            anchors.fill: parent
            opacity: 0.55
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: root.host ? root.host.withAlpha(root.host.activeColor, 0.18) : "transparent" }
                GradientStop { position: 0.45; color: "transparent" }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.pad
        spacing: 8

        // --- Верхня інформація про трек ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            visible: root.host !== null

            Rectangle {
                visible: root.host !== null && root.host.showCover && root.host.hasCover
                Layout.preferredWidth: 44
                Layout.preferredHeight: 44
                Layout.alignment: Qt.AlignVCenter
                radius: 10
                color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.75) : Theme.cfgSurface
                border.color: root.host ? root.host.withAlpha(Theme.text, 0.18) : Theme.softBorder
                border.width: 1
                clip: true

                Image {
                    anchors.fill: parent
                    source: root.host ? root.host.artUrl : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 128
                    sourceSize.height: 128
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: root.host ? root.host.animDuration(260) : 0 } }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                visible: root.host !== null
                         && (root.host.showTitle || (root.host.showArtist && root.host.artist.length > 0))

                Text {
                    Layout.fillWidth: true
                    visible: root.host !== null && root.host.showTitle
                    text: root.host ? root.host.title : ""
                    color: root.host ? root.host.textColor : Theme.text
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.pixelSize: Math.max(12, Math.round((root.host ? root.host.baseFontSize : 16) * 0.9))
                    font.weight: Font.DemiBold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                    style: Text.Outline
                    styleColor: root.host ? root.host.withAlpha(Theme.cfgBg, 0.55) : "transparent"
                }
                Text {
                    Layout.fillWidth: true
                    visible: root.host !== null && root.host.showArtist && root.host.artist.length > 0
                    text: root.host ? root.host.artist : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.72) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 0.72))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                }
            }
        }

        // --- Синхронізований крупний текст ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase === "ready" && root.host.useSynced

            ColumnLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.max(6, Math.round((root.host ? root.host.baseFontSize : 16) * 0.45))

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.prevLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.46) : Theme.textMuted
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 0.9))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    style: Text.Outline
                    styleColor: root.host ? root.host.withAlpha(Theme.cfgBg, 0.45) : "transparent"
                }

                CrossfadeText {
                    Layout.fillWidth: true
                    text: root.host ? root.host.currentLineText : ""
                    color: Theme.text
                    fontFamily: root.host ? root.host.fontFamily : Theme.fontUi
                    pixelSize: Math.max(15, Math.round((root.host ? root.host.baseFontSize : 16) * 1.62))
                    fontWeight: Font.Bold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    lineHeight: 1.14
                    outlineColor: root.host ? root.host.withAlpha(Theme.cfgBg, 0.65) : "transparent"
                    duration: root.host ? root.host.animDuration(360) : 0
                    animateChanges: root.host ? root.host.animationsEnabled : false
                }

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.nextLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.58) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 0.96))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    style: Text.Outline
                    styleColor: root.host ? root.host.withAlpha(Theme.cfgBg, 0.45) : "transparent"
                }
            }
        }

        // --- Звичайний текст ---
        PlainLyricsScroll {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase === "ready" && !root.host.useSynced
            host: root.host
            fontPixelSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 1.05))
            textColor: root.host ? root.host.textColor : Theme.text
            lineHeight: 1.42
        }

        // --- Стани ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase !== "ready"

            StatusView {
                anchors.fill: parent
                host: root.host
                iconSize: 30
                titleSize: Math.max(12, Math.round((root.host ? root.host.baseFontSize : 16) * 0.86))
                hintSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.68))
            }
        }

        // --- Тонка смуга прогресу ---
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 2
            visible: root.host !== null && root.host.trackLength > 0
            radius: 1
            color: root.host ? root.host.withAlpha(root.host.textColor, 0.18) : Theme.softBorder

            Rectangle {
                height: parent.height
                radius: 1
                width: parent.width * (root.host ? Math.max(0, Math.min(1, root.host.trackProgress)) : 0)
                color: root.host ? root.host.activeColor : Theme.accent
                Behavior on width { NumberAnimation { duration: root.host ? root.host.animDuration(260) : 0 } }
            }
        }
    }
}
