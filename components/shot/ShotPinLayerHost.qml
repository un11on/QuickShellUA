import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."

// ============================================================================
// ShotPinLayerHost — static fullscreen transparent PanelWindow host for a
// single WlrLayer (Top or Bottom) with `mask: Region` restricted to pin cards.
// ============================================================================
PanelWindow {
    id: hostWin

    property var pinMgr: null
    property var layerPins: []
    property int wlrLayer: WlrLayer.Top
    property string layerNs: "qsua-shot-pin-top"
    property bool suspended: false

    property int draggingPinId: 0
    property var menuPin: null
    property real menuX: 0
    property real menuY: 0

    visible: !hostWin.suspended && hostWin.layerPins.length > 0
    color: "transparent"

    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: hostWin.wlrLayer
    WlrLayershell.namespace: hostWin.layerNs
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.exclusiveZone: -1
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Click-through mask: only pin cards receive input; expands to full window ONLY during drag/menu
    mask: Region {
        item: (hostWin.draggingPinId !== 0 || hostWin.menuPin !== null) ? hostRoot : null
        regions: hostWin.draggingPinId === 0 && hostWin.menuPin === null ? hostRoot.pinRegions : []
    }

    Item {
        id: hostRoot
        anchors.fill: parent

        property var pinRegions: []

        function rebuildMask() {
            var regs = []
            for (var i = 0; i < pinRepeater.count; ++i) {
                var it = pinRepeater.itemAt(i)
                if (it && it.pinRegion)
                    regs.push(it.pinRegion)
            }
            hostRoot.pinRegions = regs
        }

        MouseArea {
            anchors.fill: parent
            enabled: hostWin.menuPin !== null
            z: 40
            onClicked: hostWin.menuPin = null
        }

        Repeater {
            id: pinRepeater
            model: hostWin.layerPins
            onCountChanged: {
                var root = hostRoot
                Qt.callLater(function() {
                    try {
                        if (root)
                            root.rebuildMask()
                    } catch (e) {}
                })
            }

            delegate: Item {
                id: pinCard
                required property var modelData

                readonly property int cardW: Math.max(100, Math.round(modelData.logicalW * modelData.scaleFactor)) + 4
                readonly property int cardH: Math.max(60, Math.round(modelData.logicalH * modelData.scaleFactor)) + 4
                readonly property alias pinRegion: cardRegion

                x: Math.round(modelData.x)
                y: Math.round(modelData.y)
                width: cardW
                height: cardH
                z: hostWin.draggingPinId === modelData.id ? 25 : 10

                Component.onCompleted: {
                    var root = hostRoot
                    Qt.callLater(function() {
                        try {
                            if (root)
                                root.rebuildMask()
                        } catch (e) {}
                    })
                }
                Component.onDestruction: {
                    var root = hostRoot
                    Qt.callLater(function() {
                        try {
                            if (root)
                                root.rebuildMask()
                        } catch (e) {}
                    })
                }

                Region {
                    id: cardRegion
                    item: pinCard
                }

                HoverHandler {
                    id: pinCardHover
                }

                Rectangle {
                    id: frame
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: Theme.radiusSm
                    color: Theme.bgSurface
                    opacity: pinCard.modelData.pinOpacity
                    border.width: pinCardHover.hovered || hostWin.draggingPinId === pinCard.modelData.id ? 2 : 1
                    border.color: pinCardHover.hovered || hostWin.draggingPinId === pinCard.modelData.id ? Theme.accent : Theme.glassBorder
                    clip: true

                    Image {
                        anchors.fill: parent
                        anchors.margins: 1
                        source: "file://" + pinCard.modelData.path
                        sourceSize: Qt.size(Math.max(1, Math.round(pinCard.width * Screen.devicePixelRatio)),
                                            Math.max(1, Math.round(pinCard.height * Screen.devicePixelRatio)))
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        cache: false
                    }

                    MouseArea {
                        id: dragMa
                        anchors.fill: parent
                        z: 5
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                        property real pressSceneX: 0
                        property real pressSceneY: 0
                        property int origX: 0
                        property int origY: 0

                        onPressed: function(mouse) {
                            hostWin.menuPin = null
                            if (mouse.button === Qt.MiddleButton) {
                                if (hostWin.pinMgr) hostWin.pinMgr.closePin(pinCard.modelData.id)
                                return
                            }
                            if (mouse.button === Qt.RightButton) {
                                var pt = pinCard.mapToItem(hostRoot, mouse.x, mouse.y)
                                hostWin.menuX = Math.max(8, Math.min(hostRoot.width - 210, Math.round(pt.x)))
                                hostWin.menuY = Math.max(8, Math.min(hostRoot.height - 175, Math.round(pt.y)))
                                hostWin.menuPin = pinCard.modelData
                                return
                            }
                            var p0 = dragMa.mapToItem(hostRoot, mouse.x, mouse.y)
                            pressSceneX = p0.x
                            pressSceneY = p0.y
                            origX = pinCard.x
                            origY = pinCard.y
                            hostWin.draggingPinId = pinCard.modelData.id
                        }

                        onPositionChanged: function(mouse) {
                            if (hostWin.draggingPinId !== pinCard.modelData.id)
                                return
                            var pt = dragMa.mapToItem(hostRoot, mouse.x, mouse.y)
                            var nx = Math.round(origX + (pt.x - pressSceneX))
                            var ny = Math.round(origY + (pt.y - pressSceneY))
                            var maxX = Math.max(0, Math.round(hostRoot.width - pinCard.width))
                            var maxY = Math.max(0, Math.round(hostRoot.height - pinCard.height))
                            pinCard.x = Math.max(0, Math.min(maxX, nx))
                            pinCard.y = Math.max(0, Math.min(maxY, ny))
                        }

                        onReleased: {
                            if (hostWin.draggingPinId === pinCard.modelData.id) {
                                hostWin.draggingPinId = 0
                                var targetId = pinCard.modelData.id
                                var nx = Math.round(pinCard.x)
                                var ny = Math.round(pinCard.y)
                                var root = hostRoot
                                if (hostWin.pinMgr)
                                    hostWin.pinMgr.updatePin(targetId, { x: nx, y: ny })
                                Qt.callLater(function() {
                                    try {
                                        if (root)
                                            root.rebuildMask()
                                    } catch (e) {}
                                })
                            }
                        }

                        onCanceled: {
                            if (hostWin.draggingPinId === pinCard.modelData.id) {
                                hostWin.draggingPinId = 0
                                var root = hostRoot
                                Qt.callLater(function() {
                                    try {
                                        if (root)
                                            root.rebuildMask()
                                    } catch (e) {}
                                })
                            }
                        }

                        onWheel: function(wheel) {
                            if (!hostWin.pinMgr) return
                            var dir = wheel.angleDelta.y > 0 ? 1 : -1
                            if (wheel.modifiers & Qt.ControlModifier) {
                                var nextOp = Math.max(0.35, Math.min(1.0, pinCard.modelData.pinOpacity + dir * 0.08))
                                hostWin.pinMgr.updatePin(pinCard.modelData.id, { pinOpacity: nextOp })
                            } else {
                                var nextSc = Math.max(0.5, Math.min(2.0, pinCard.modelData.scaleFactor + dir * 0.1))
                                hostWin.pinMgr.updatePin(pinCard.modelData.id, { scaleFactor: nextSc })
                            }
                            wheel.accepted = true
                        }
                    }

                    // Top action bar (z: 30 — strictly above dragMa; 26x26 hitboxes)
                    Rectangle {
                        id: hoverBar
                        visible: pinCardHover.hovered && hostWin.draggingPinId === 0
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 6
                        height: 30
                        width: barRow.implicitWidth + 8
                        radius: 8
                        color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.94)
                        border.width: 1
                        border.color: Theme.glassBorder
                        z: 30

                        Row {
                            id: barRow
                            anchors.centerIn: parent
                            spacing: 2

                            Rectangle {
                                width: 26; height: 26; radius: 6
                                color: cpMa.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24) : "transparent"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰆏"
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }
                                MouseArea {
                                    id: cpMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        ClipboardService.setImage(pinCard.modelData.path)
                                        if (hostWin.pinMgr)
                                            hostWin.pinMgr.toastRequested("󰆏", I18n.t("shot.toast_copied"), "")
                                    }
                                }
                            }

                            Rectangle {
                                width: 26; height: 26; radius: 6
                                color: svMa.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24) : "transparent"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰆓"
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }
                                MouseArea {
                                    id: svMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (hostWin.pinMgr) hostWin.pinMgr.savePin(pinCard.modelData)
                                }
                            }

                            Rectangle {
                                width: 26; height: 26; radius: 6
                                color: lyMa.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24) : "transparent"
                                Text {
                                    anchors.centerIn: parent
                                    text: pinCard.modelData.layer === "bottom" ? "󰍹" : "󰐃"
                                    color: pinCard.modelData.layer === "bottom" ? Theme.textSub : Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }
                                MouseArea {
                                    id: lyMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (hostWin.pinMgr) hostWin.pinMgr.togglePinLayer(pinCard.modelData.id)
                                }
                            }

                            Rectangle {
                                width: 26; height: 26; radius: 6
                                color: clMa.containsMouse ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.28) : "transparent"
                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: clMa.containsMouse ? Theme.accentRed : Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 15
                                    font.weight: Font.Bold
                                }
                                MouseArea {
                                    id: clMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (hostWin.pinMgr) hostWin.pinMgr.closePin(pinCard.modelData.id)
                                }
                            }
                        }
                    }
                }
            }
        }

        // Right-click context menu
        Rectangle {
            id: ctxMenu
            visible: hostWin.menuPin !== null
            x: hostWin.menuX
            y: hostWin.menuY
            width: 202
            implicitHeight: menuCol.implicitHeight + 12
            radius: Theme.radiusMd
            color: Theme.glassPopupSolid
            border.width: 1
            border.color: Theme.glassBorder
            z: 50

            ColumnLayout {
                id: menuCol
                anchors.fill: parent
                anchors.margins: 6
                spacing: 2

                Repeater {
                    model: [
                        { id: "copy", icon: "󰆏", label: I18n.t("shot.action_copy"), danger: false },
                        { id: "save", icon: "󰆓", label: I18n.t("shot.action_save"), danger: false },
                        {
                            id: "layer",
                            icon: (hostWin.menuPin && hostWin.menuPin.layer === "bottom") ? "󰐃" : "󰍹",
                            label: (hostWin.menuPin && hostWin.menuPin.layer === "bottom")
                                ? I18n.t("shot.pin_layer_top")
                                : I18n.t("shot.pin_layer_bottom"),
                            danger: false
                        },
                        { id: "close", icon: "×", label: I18n.t("shot.pin_close"), danger: true },
                        { id: "close_all", icon: "󰆴", label: I18n.t("shot.pin_close_all"), danger: true }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        height: 28
                        radius: 6
                        color: mMa.containsMouse
                            ? (modelData.danger
                                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18))
                            : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 8
                            Text {
                                text: modelData.icon
                                color: modelData.danger ? Theme.accentRed : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.label
                                color: modelData.danger ? Theme.accentRed : Theme.text
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: mMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                var targetPin = hostWin.menuPin
                                hostWin.menuPin = null
                                if (!targetPin || !hostWin.pinMgr) return
                                if (modelData.id === "copy") {
                                    ClipboardService.setImage(targetPin.path)
                                    hostWin.pinMgr.toastRequested("󰆏", I18n.t("shot.toast_copied"), "")
                                } else if (modelData.id === "save") {
                                    hostWin.pinMgr.savePin(targetPin)
                                } else if (modelData.id === "layer") {
                                    hostWin.pinMgr.togglePinLayer(targetPin.id)
                                } else if (modelData.id === "close") {
                                    hostWin.pinMgr.closePin(targetPin.id)
                                } else if (modelData.id === "close_all") {
                                    hostWin.pinMgr.clearPins()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
