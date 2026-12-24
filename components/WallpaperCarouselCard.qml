import QtQuick
import "."

// Одна карточка-слайд горизонтальної каруселі Wallpaper Studio.
// Центральна карточка одночасно є точним «моніторним» передпросмотром:
// враховує пропорції вибраного екрана та режим fill / fit / stretch / center.
Item {
    id: card

    property string path: ""
    property string thumbPath: ""
    property string name: ""
    property int itemIndex: -1
    property bool valid: path !== ""
    property bool isCurrent: false
    property bool isCenterCard: false
    property real centerness: 0.0
    property string fillMode: "fill"
    property real imageWidth: 0
    property real imageHeight: 0
    property real monitorPixelWidth: 0
    property real monitorPixelHeight: 0
    property string monitorLabel: ""
    property string modeLabel: ""

    signal activated()
    signal pressedAt(real x, real y)
    signal movedAt(real x, real y)
    signal releasedAt(real x, real y)
    signal canceled()
    signal wheeled(real angleY, real pixelY)

    readonly property bool hovered: pointer.containsMouse && valid
    readonly property bool ready: imageItem.status === Image.Ready
    readonly property bool failed: valid && imageItem.status === Image.Error
    readonly property bool loading: valid && imageItem.status === Image.Loading
    readonly property bool centerNative: fillMode === "center"
            && imageWidth > 0 && imageHeight > 0
            && monitorPixelWidth > 0 && monitorPixelHeight > 0
    readonly property real bezel: Math.max(4, Math.min(7, height * 0.016))
    readonly property real outerRadius: Math.max(12, Math.min(20, height * 0.05))
    readonly property real innerRadius: Math.max(8, outerRadius - bezel)
    readonly property color accent: Theme.accent
    readonly property color onImageText: Theme.mixColor(Theme.cfgBg, "#ffffff", 0.92)
    readonly property int fadeMs: Math.max(1, Theme.animDurFor("element", 220))

    // М'яка тінь-підкладка (без розмиття, лише зміщення й прозорість).
    Rectangle {
        anchors.fill: parent
        anchors.topMargin: 10
        anchors.bottomMargin: -6
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        radius: card.outerRadius
        color: Qt.rgba(0, 0, 0, 0.34)
    }

    // Чиста картка прев'ю без подвійної рамки й ореолу.
    Rectangle {
        id: slab
        anchors.fill: parent
        radius: card.outerRadius
        color: Theme.mixColor(Theme.cfgBg, "#000000", 0.52)
        border.width: 1
        border.color: card.hovered && !card.isCenterCard
                ? Qt.rgba(card.accent.r, card.accent.g, card.accent.b, 0.55)
                : Qt.rgba(card.accent.r, card.accent.g, card.accent.b,
                           0.10 + 0.38 * card.centerness)
        clip: true

        Behavior on border.color {
            ColorAnimation { duration: Math.max(1, Theme.animFast) }
        }

        // Полотно зображення.
        Item {
            id: screenRect
            anchors.fill: parent
            anchors.margins: 1
            clip: true

            // Фон-заглушка (темне полотно як у hyprpaper для fit/center).
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: Theme.mixColor(Theme.cfgSurface, "#000000", 0.42)
                    }
                    GradientStop {
                        position: 1.0
                        color: Theme.mixColor(Theme.cfgBg, "#000000", 0.58)
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: !card.ready && !card.failed
                text: "󰸉"
                color: Qt.rgba(card.onImageText.r, card.onImageText.g, card.onImageText.b, 0.07)
                font.family: Theme.fontMono
                font.pixelSize: Math.max(22, Math.min(64, card.height * 0.16))
            }

            Image {
                id: imageItem
                x: card.centerNative ? (screenRect.width - width) * 0.5 : 0
                y: card.centerNative ? (screenRect.height - height) * 0.5 : 0
                width: card.centerNative
                       ? Math.max(1, screenRect.width * card.imageWidth / card.monitorPixelWidth)
                       : screenRect.width
                height: card.centerNative
                       ? Math.max(1, screenRect.height * card.imageHeight / card.monitorPixelHeight)
                       : screenRect.height

                source: card.valid
                        ? WallpaperService.fileUrl(card.thumbPath !== "" ? card.thumbPath : card.path)
                        : ""
                sourceSize.width: 560
                sourceSize.height: 420
                asynchronous: true
                cache: false
                smooth: true
                autoTransform: true

                fillMode: card.fillMode === "fill"
                          || (card.fillMode === "center" && !card.centerNative)
                          ? Image.PreserveAspectCrop
                        : card.fillMode === "fit" ? Image.PreserveAspectFit
                        : card.fillMode === "stretch" ? Image.Stretch
                        : Image.Stretch

                visible: card.valid && status !== Image.Error
                opacity: status === Image.Ready ? 1 : 0

                Behavior on opacity {
                    NumberAnimation {
                        duration: card.fadeMs
                        easing.type: Theme.easingStandard
                    }
                }
            }

            // Мініатюрна мітка поточних шпалер (тільки якщо активні).
            Rectangle {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 8
                visible: card.isCurrent && opacity > 0.01
                opacity: Math.max(0, Math.min(1, card.centerness * 1.7 - 0.3))
                implicitWidth: currentRow.implicitWidth + 12
                implicitHeight: 18
                radius: 9
                color: Qt.rgba(0, 0, 0, 0.52)
                border.width: 1
                border.color: Qt.rgba(Theme.cfgSuccess.r, Theme.cfgSuccess.g,
                                      Theme.cfgSuccess.b, 0.5)

                Row {
                    id: currentRow
                    anchors.centerIn: parent
                    spacing: 4

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 5
                        height: 5
                        radius: 2.5
                        color: Theme.cfgSuccess
                    }
                    Text {
                        text: I18n.t("wallpapercarouselcard.current")
                        color: Theme.cfgSuccess
                        font.family: Theme.fontMono
                        font.pixelSize: 8
                        font.bold: true
                    }
                }
            }

            // Індикатор завантаження (тільки для центральної/близької картки).
            Text {
                anchors.centerIn: parent
                visible: card.loading && card.centerness > 0.2
                opacity: Math.max(0, Math.min(1, (card.centerness - 0.2) * 1.6))
                text: "󰔟"
                color: card.accent
                font.family: Theme.fontMono
                font.pixelSize: 22

                RotationAnimator on rotation {
                    from: 0
                    to: 360
                    duration: 1000
                    loops: Animation.Infinite
                    running: card.loading && card.centerness > 0.2
                }
            }

            // Стан помилки декодування.
            Rectangle {
                anchors.fill: parent
                visible: card.failed
                color: Qt.rgba(0, 0, 0, 0.55)

                Column {
                    anchors.centerIn: parent
                    spacing: 6

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "󰋩"
                        color: card.onImageText
                        font.family: Theme.fontMono
                        font.pixelSize: Math.max(18, Math.min(36, card.height * 0.095))
                        opacity: 0.85
                    }
                    Text {
                        visible: card.centerness > 0.3
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: I18n.t("wallpapercard.no_preview")
                        color: Qt.rgba(card.onImageText.r, card.onImageText.g,
                                       card.onImageText.b, 0.72)
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                }
            }

            // Легке підсвічування при наведенні на бічну картку.
            Rectangle {
                anchors.fill: parent
                radius: card.innerRadius
                color: Qt.rgba(1, 1, 1, card.hovered && !card.isCenterCard ? 0.055 : 0)

                Behavior on color {
                    ColorAnimation { duration: Math.max(1, Theme.animFast) }
                }
            }
        }
    }

    MouseArea {
        id: pointer
        anchors.fill: parent
        hoverEnabled: true
        enabled: card.valid
        acceptedButtons: Qt.LeftButton
        cursorShape: card.valid && !card.isCenterCard
                     ? Qt.PointingHandCursor : Qt.ArrowCursor

        property real downX: 0
        property real downY: 0
        property bool moved: false
        property bool down: false

        onPressed: function(mouse) {
            down = true
            moved = false
            downX = mouse.x
            downY = mouse.y
            var pt = card.mapToItem(card.parent, mouse.x, mouse.y)
            card.pressedAt(pt.x, pt.y)
        }
        onPositionChanged: function(mouse) {
            if (!down)
                return
            if (Math.abs(mouse.x - downX) > 6 || Math.abs(mouse.y - downY) > 6)
                moved = true
            var pt = card.mapToItem(card.parent, mouse.x, mouse.y)
            card.movedAt(pt.x, pt.y)
        }
        onReleased: function(mouse) {
            down = false
            var pt = card.mapToItem(card.parent, mouse.x, mouse.y)
            card.releasedAt(pt.x, pt.y)
        }
        onCanceled: {
            down = false
            card.canceled()
        }
        onClicked: function(mouse) {
            if (!moved)
                card.activated()
        }
        onWheel: function(wheel) {
            card.wheeled(wheel.angleDelta.y, wheel.pixelDelta.y)
            wheel.accepted = true
        }
    }
}
