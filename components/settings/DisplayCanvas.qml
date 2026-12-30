import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "../system/MonitorLayout.js" as MonitorLayout

Rectangle {
    id: root

    property var manager: null
    property var monitors: manager ? manager.draft : []
    property string primaryName: manager ? manager.draftPrimary : ""
    property string selectedName: manager && manager.selectedMonitor ? manager.selectedMonitor.name : ""

    signal selectRequested(string name)

    radius: Theme.radiusLg
    color: Theme.glassBg
    border.color: Theme.glassBorder
    border.width: 1
    clip: true

    readonly property int padPx: 26
    property real zoom: 1.0
    property real _fitScale: 1.0
    property var _dragName: ""
    property real _dragSceneX: 0
    property real _dragSceneY: 0
    property real _dragStartX: 0
    property real _dragStartY: 0
    property real _pressX: 0
    property real _pressY: 0

    readonly property var activeList: {
        var out = []
        var src = monitors || []
        for (var i = 0; i < src.length; ++i)
            if (src[i] && !src[i].disabled) out.push(src[i])
        return out
    }
    readonly property var b: MonitorLayout.bounds(monitors)
    readonly property real canvasScale: _fitScale * zoom

    readonly property real logicalPad: canvasScale > 0 ? padPx / canvasScale : 0
    readonly property real sceneW: (b.width + logicalPad * 2) * canvasScale
    readonly property real sceneH: (b.height + logicalPad * 2) * canvasScale
    readonly property real originX: Math.max(0, (flick.width - sceneW) / 2) + padPx
    readonly property real originY: Math.max(0, (flick.height - sceneH) / 2) + padPx

    function recalcFit() {
        if (!flick || flick.width <= 2 || flick.height <= 2) return
        var bw = Math.max(1, b.width)
        var bh = Math.max(1, b.height)
        var sx = (flick.width - padPx * 2) / bw
        var sy = (flick.height - padPx * 2) / bh
        var s = Math.min(1.0, sx, sy)
        if (!(s > 0)) s = 1
        _fitScale = Math.max(0.06, s)
    }

    Component.onCompleted: Qt.callLater(recalcFit)
    onWidthChanged: Qt.callLater(recalcFit)
    onMonitorsChanged: Qt.callLater(recalcFit)
    Connections {
        target: flick
        function onWidthChanged() { Qt.callLater(root.recalcFit) }
        function onHeightChanged() { Qt.callLater(root.recalcFit) }
    }

    function monitorSceneX(m) {
        if (m.name === _dragName && _dragName !== "") return _dragSceneX
        return originX + (Number(m.x) - b.minX) * canvasScale
    }
    function monitorSceneY(m) {
        if (m.name === _dragName && _dragName !== "") return _dragSceneY
        return originY + (Number(m.y) - b.minY) * canvasScale
    }
    function monitorSceneW(m) {
        var sz = MonitorLayout.logicalSize(m)
        return Math.max(18, sz.width * canvasScale)
    }
    function monitorSceneH(m) {
        var sz = MonitorLayout.logicalSize(m)
        return Math.max(18, sz.height * canvasScale)
    }

    function beginDrag(m, mx, my, sx, sy) {
        _dragName = m.name
        _dragSceneX = sx
        _dragSceneY = sy
        _dragStartX = sx
        _dragStartY = sy
        _pressX = mx
        _pressY = my
    }
    function moveDrag(mx, my) {
        if (_dragName === "") return
        _dragSceneX = _dragStartX + (mx - _pressX)
        _dragSceneY = _dragStartY + (my - _pressY)
    }
    function endDrag() {
        if (_dragName === "" || !manager) { _dragName = ""; return }
        var name = _dragName
        var lx = Math.round(b.minX + (_dragSceneX - originX) / Math.max(0.0001, canvasScale))
        var ly = Math.round(b.minY + (_dragSceneY - originY) / Math.max(0.0001, canvasScale))
        _dragName = ""
        manager.updateDraft(name, { x: lx, y: ly })
    }

    Flickable {
        id: flick
        anchors.fill: parent
        anchors.bottomMargin: 34
        clip: true
        contentWidth: Math.max(width, root.sceneW)
        contentHeight: Math.max(height, root.sceneH)
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentWidth > width || contentHeight > height
        ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Item {
            id: scene
            width: flick.contentWidth
            height: flick.contentHeight

            // Subtle grid background.
            Canvas {
                anchors.fill: parent
                opacity: 0.35
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    var step = 32
                    ctx.strokeStyle = "rgba(255,255,255,0.035)"
                    ctx.lineWidth = 1
                    for (var x = 0; x < width; x += step) {
                        ctx.beginPath(); ctx.moveTo(x + 0.5, 0); ctx.lineTo(x + 0.5, height); ctx.stroke()
                    }
                    for (var y = 0; y < height; y += step) {
                        ctx.beginPath(); ctx.moveTo(0, y + 0.5); ctx.lineTo(width, y + 0.5); ctx.stroke()
                    }
                }
            }

            Repeater {
                model: root.activeList
                delegate: Rectangle {
                    id: monRect
                    required property var modelData
                    required property int index
                    readonly property bool selected: root.selectedName === modelData.name
                    readonly property bool primary: root.primaryName === modelData.name
                    readonly property bool dragging: root._dragName === modelData.name
                    readonly property real sx: root.monitorSceneX(modelData)
                    readonly property real sy: root.monitorSceneY(modelData)
                    readonly property real sw: root.monitorSceneW(modelData)
                    readonly property real sh: root.monitorSceneH(modelData)

                    x: sx
                    y: sy
                    width: sw
                    height: sh
                    z: selected || dragging ? 3 : 1
                    radius: Math.min(10, Math.min(width, height) * 0.08)
                    color: selected
                           ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                           : Theme.glassCard
                    border.color: selected ? Theme.accent : (primary ? Theme.accentSecondary : Theme.glassBorderHover)
                    border.width: selected || dragging ? 2 : 1
                    clip: true

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 4
                        radius: Math.max(2, parent.radius - 3)
                        color: "transparent"
                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.1)
                        border.width: 1
                        visible: parent.width > 30 && parent.height > 30
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 2
                        visible: parent.width > 58 && parent.height > 34

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Rectangle {
                                implicitWidth: 18
                                implicitHeight: 18
                                radius: 9
                                color: monRect.primary ? Theme.accent : Theme.glassBg
                                Text {
                                    anchors.centerIn: parent
                                    text: String(monRect.index + 1)
                                    color: monRect.primary ? Theme.textDark : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: monRect.modelData.name
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: Math.min(13, Math.max(9, monRect.height * 0.12))
                                font.bold: true
                                elide: Text.ElideRight
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("settings.displaycanvas.mode_line", {
                                width: monRect.modelData.width,
                                height: monRect.modelData.height,
                                refresh: Math.round(monRect.modelData.refreshRate)
                            })
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: Math.min(10, Math.max(8, monRect.height * 0.1))
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: monRect.primary && monRect.height > 68
                            text: I18n.t("settings.displaycanvas.primary")
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                            font.bold: true
                        }
                        Item { Layout.fillHeight: true }
                        Text {
                            visible: monRect.height > 72
                            text: root.orientationText(monRect.modelData.transform)
                                + " · " + Math.round((monRect.modelData.scale || 1) * 100) + "%"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 8
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        preventStealing: true
                        cursorShape: monRect.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                        onPressed: function(mouse) {
                            root.selectRequested(monRect.modelData.name)
                            root.beginDrag(monRect.modelData, mouse.x, mouse.y, monRect.sx, monRect.sy)
                        }
                        onPositionChanged: function(mouse) {
                            if (pressed) root.moveDrag(mouse.x, mouse.y)
                        }
                        onReleased: root.endDrag()
                        onCanceled: root.endDrag()
                    }
                }
            }

            // Tooltip-like coordinate badge while dragging.
            Rectangle {
                visible: root._dragName !== ""
                x: Math.max(4, Math.min(scene.width - width - 4, root._dragSceneX))
                y: Math.max(4, root._dragSceneY - height - 6)
                width: dragTxt.implicitWidth + 14
                height: 22
                radius: 6
                color: Theme.glassPopupSolid
                border.color: Theme.accent
                border.width: 1
                z: 10
                Text {
                    id: dragTxt
                    anchors.centerIn: parent
                    text: root._dragName + "  ·  "
                        + Math.round(root.b.minX + (root._dragSceneX - root.originX) / Math.max(0.0001, root.canvasScale))
                        + ", "
                        + Math.round(root.b.minY + (root._dragSceneY - root.originY) / Math.max(0.0001, root.canvasScale))
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
            }
        }
    }

    function orientationText(t) {
        var n = Number(t) || 0
        if (n === 1) return "90°"
        if (n === 2) return "180°"
        if (n === 3) return "270°"
        return "0°"
    }

    // Bottom toolbar: zoom + fit.
    RowLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 8
        height: 26
        spacing: 6

        Text {
            text: I18n.t("settings.displaycanvas.workspace_layout_drag_displays_with_the_mous")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            elide: Text.ElideRight
            Layout.fillWidth: true
        }
        Text {
            text: Math.round(root.canvasScale * 100) + "%"
            color: Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 10
            Layout.preferredWidth: 42
            horizontalAlignment: Text.AlignRight
        }
        Rectangle {
            implicitWidth: 24; implicitHeight: 24
            radius: 6
            color: zoomOutMa.containsMouse ? Theme.glassCardHover : Theme.glassBg
            border.color: Theme.glassBorder
            Text { anchors.centerIn: parent; text: "−"; color: Theme.text; font.pixelSize: 14 }
            MouseArea {
                id: zoomOutMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.zoom = Math.max(0.35, root.zoom / 1.2)
            }
        }
        Rectangle {
            implicitWidth: fitTxt.implicitWidth + 16
            implicitHeight: 24
            radius: 6
            color: fitMa.containsMouse ? Theme.glassCardHover : Theme.glassBg
            border.color: Theme.glassBorder
            Text {
                id: fitTxt
                anchors.centerIn: parent
                text: I18n.t("settings.displaycanvas.fit")
                color: Theme.accent
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
            }
            MouseArea {
                id: fitMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.zoom = 1.0; root.recalcFit(); flick.contentX = 0; flick.contentY = 0 }
            }
        }
        Rectangle {
            implicitWidth: 24; implicitHeight: 24
            radius: 6
            color: zoomInMa.containsMouse ? Theme.glassCardHover : Theme.glassBg
            border.color: Theme.glassBorder
            Text { anchors.centerIn: parent; text: "+"; color: Theme.text; font.pixelSize: 14 }
            MouseArea {
                id: zoomInMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.zoom = Math.min(4.0, root.zoom * 1.2)
            }
        }
    }
}
