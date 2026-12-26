import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."

// ============================================================================
// ShotPinOverlay — менеджер закріплених скріншотів поверх вікон (до 4 пінів).
// Підтримує: перетягування мишею, масштаб коліщатком (50–200%),
// Ctrl+коліщатко — прозорість (35–100%), hover-панель (Копіювати / Зберегти / ×)
// та автоматичне видалення тимчасового $XDG_RUNTIME_DIR/qsua-pin-*.png.
// ============================================================================
Item {
    id: pinMgr

    signal toastRequested(string icon, string title, string subtitle)

    visible: false
    width: 0
    height: 0

    property var pins: []
    property int _nextId: 1
    readonly property int maxPins: 4

    function addPin(imagePath, logicalW, logicalH, startX, startY) {
        var path = String(imagePath || "").trim()
        if (path.length === 0)
            return
        var list = pinMgr.pins.slice()
        while (list.length >= pinMgr.maxPins) {
            var old = list.shift()
            if (old && old.isTemp)
                DaemonService.request("fs", "removeTemp", { path: old.path })
        }
        var id = pinMgr._nextId++
        var w = Math.max(100, Math.min(900, Number(logicalW || 360)))
        var h = Math.max(60, Math.min(680, Number(logicalH || 240)))
        var x = (startX !== undefined && startX >= 0) ? Math.round(startX) : (120 + (id % 4) * 32)
        var y = (startY !== undefined && startY >= 0) ? Math.round(startY) : (100 + (id % 4) * 32)
        list.push({
            id: id,
            path: path,
            logicalW: w,
            logicalH: h,
            x: x,
            y: y,
            isTemp: path.indexOf("qsua-pin-") !== -1
        })
        pinMgr.pins = list
    }

    function removePin(id) {
        var list = []
        for (var i = 0; i < pinMgr.pins.length; ++i) {
            var p = pinMgr.pins[i]
            if (p.id === id) {
                if (p.isTemp)
                    DaemonService.request("fs", "removeTemp", { path: p.path })
            } else {
                list.push(p)
            }
        }
        pinMgr.pins = list
    }

    function clearPins() {
        for (var i = 0; i < pinMgr.pins.length; ++i) {
            var p = pinMgr.pins[i]
            if (p && p.isTemp)
                DaemonService.request("fs", "removeTemp", { path: p.path })
        }
        pinMgr.pins = []
    }

    Component.onDestruction: pinMgr.clearPins()

    Repeater {
        model: pinMgr.pins

        delegate: PanelWindow {
            id: pinWin
            required property var modelData

            property real scaleFactor: 1.0
            property real pinOpacity: 1.0
            property int posX: modelData.x
            property int posY: modelData.y

            visible: true
            color: "transparent"

            screen: PanelController.panelScreen
                ? PanelController.panelScreen
                : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

            anchors {
                top: true
                left: true
            }

            margins {
                left: pinWin.posX
                top: pinWin.posY
            }

            implicitWidth: Math.max(100, Math.round(pinWin.modelData.logicalW * pinWin.scaleFactor)) + 4
            implicitHeight: Math.max(60, Math.round(pinWin.modelData.logicalH * pinWin.scaleFactor)) + 4

            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "qsua-shot-pin"
            WlrLayershell.exclusionMode: ExclusionMode.Ignore
            WlrLayershell.exclusiveZone: -1
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            Rectangle {
                id: frame
                anchors.fill: parent
                anchors.margins: 2
                radius: Theme.radiusSm
                color: Theme.bgSurface
                opacity: pinWin.pinOpacity
                border.width: pinMa.containsMouse || barHover.hovered ? 2 : 1
                border.color: pinMa.containsMouse || barHover.hovered ? Theme.accent : Theme.glassBorder
                clip: true

                Image {
                    anchors.fill: parent
                    anchors.margins: 1
                    source: "file://" + pinWin.modelData.path
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    cache: false
                }

                MouseArea {
                    id: pinMa
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                    property real dragStartX: 0
                    property real dragStartY: 0

                    onPressed: function(mouse) {
                        if (mouse.button === Qt.RightButton) {
                            pinMgr.removePin(pinWin.modelData.id)
                            return
                        }
                        dragStartX = mouse.x
                        dragStartY = mouse.y
                    }

                    onPositionChanged: function(mouse) {
                        if (!(pressedButtons & Qt.LeftButton))
                            return
                        var dx = Math.round(mouse.x - dragStartX)
                        var dy = Math.round(mouse.y - dragStartY)
                        var scrW = pinWin.screen ? pinWin.screen.width : 1920
                        var scrH = pinWin.screen ? pinWin.screen.height : 1080
                        pinWin.posX = Math.max(0, Math.min(scrW - pinWin.implicitWidth, pinWin.posX + dx))
                        pinWin.posY = Math.max(0, Math.min(scrH - pinWin.implicitHeight, pinWin.posY + dy))
                    }

                    onWheel: function(wheel) {
                        var dir = wheel.angleDelta.y > 0 ? 1 : -1
                        if (wheel.modifiers & Qt.ControlModifier) {
                            pinWin.pinOpacity = Math.max(0.35, Math.min(1.0, pinWin.pinOpacity + dir * 0.08))
                        } else {
                            pinWin.scaleFactor = Math.max(0.5, Math.min(2.0, pinWin.scaleFactor + dir * 0.1))
                        }
                        wheel.accepted = true
                    }
                }

                // Міні-панель дій при наведенні
                Rectangle {
                    id: hoverBar
                    visible: pinMa.containsMouse || barHover.hovered
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 6
                    height: 26
                    width: barRow.implicitWidth + 10
                    radius: 8
                    color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.92)
                    border.width: 1
                    border.color: Theme.glassBorder
                    z: 20

                    HoverHandler { id: barHover }

                    Row {
                        id: barRow
                        anchors.centerIn: parent
                        spacing: 4

                        // Копіювати
                        Rectangle {
                            width: 22; height: 22; radius: 6
                            color: cpMa.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22) : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "󰆏"
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: cpMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    ClipboardService.setImage(pinWin.modelData.path)
                                    pinMgr.toastRequested("󰆏", I18n.t("shot.toast_copied"), "")
                                }
                            }
                        }

                        // Зберегти у ~/Pictures/Screenshots
                        Rectangle {
                            width: 22; height: 22; radius: 6
                            color: svMa.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22) : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "󰆓"
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: svMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    var d = new Date()
                                    function pad(n) { return n < 10 ? "0" + n : String(n) }
                                    var ts = d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate())
                                        + "_" + pad(d.getHours()) + "-" + pad(d.getMinutes()) + "-" + pad(d.getSeconds())
                                    Quickshell.execDetached([
                                        "sh", "-c",
                                        "mkdir -p \"$HOME/Pictures/Screenshots\" && cp \"$1\" \"$HOME/Pictures/Screenshots/screenshot_" + ts + ".png\"",
                                        "_", pinWin.modelData.path
                                    ])
                                    pinMgr.toastRequested("󰆓", I18n.t("shot.toast_saved"), "Pictures/Screenshots")
                                }
                            }
                        }

                        // Закрити ×
                        Rectangle {
                            width: 22; height: 22; radius: 6
                            color: clMa.containsMouse ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.25) : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: clMa.containsMouse ? Theme.accentRed : Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }
                            MouseArea {
                                id: clMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: pinMgr.removePin(pinWin.modelData.id)
                            }
                        }
                    }
                }
            }
        }
    }
}
