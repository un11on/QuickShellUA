import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

// ============================================================================
// FastMagnifierOverlay — 2-режимний GPU-оверлей (ліниво через IdleLazyLoader):
//   1) Компактний click-through HUD-бейдж `2.0×` на 1.2с при зміні zoom_factor.
//   2) Піксельна лупа для верстки: заморожений кадр активного монітора +
//      180×180 лінза біля курсора з піксельною сіткою, масштабом 4× / 8×
//      (колесо миші) та HEX-кольором центру.
// 0 RAM / 0.0% CPU коли вимкнений.
// ============================================================================
PanelWindow {
    id: root

    readonly property bool loupeActive: MagnifierService.loupeOpen
    readonly property bool hudOnly: !loupeActive && MagnifierService.hudVisible

    property bool sessionReady: false
    property string freezePath: ""
    property bool cursorMoved: false
    property real cursorX: 300
    property real cursorY: 300
    property int magScale: 8 // 4 or 8
    readonly property int gridSize: magScale === 8 ? 11 : 15
    property int actualGridSize: 11
    property var pixelGrid: []
    property string pixelHex: "#000000"
    property double _lastReqMs: 0
    property string copiedBadge: ""

    function _pickTargetScreen() {
        var mons = HyprService.monitors || []
        var focusedName = ""
        for (var i = 0; i < mons.length; ++i) {
            if (mons[i] && mons[i].focused) {
                focusedName = String(mons[i].name || "")
                break
            }
        }
        if (focusedName) {
            for (var j = 0; j < Quickshell.screens.length; ++j) {
                if (Quickshell.screens[j] && Quickshell.screens[j].name === focusedName)
                    return Quickshell.screens[j]
            }
        }
        if (PanelController.panelScreen) return PanelController.panelScreen
        return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
    }

    property var targetScreen: _pickTargetScreen()
    readonly property string targetOutputName: (targetScreen && targetScreen.name) ? String(targetScreen.name) : ""

    visible: MagnifierService.overlayNeeded
    color: "transparent"
    exclusiveZone: 0
    screen: root.targetScreen

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    WlrLayershell.namespace: "qsua-magnifier"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: root.loupeActive ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    // У HUD-режимі повністю click-through; у режимі лупи перехоплює курсор/клавіші
    mask: root.loupeActive ? null : emptyRegion

    Region { id: emptyRegion }

    readonly property color solidSurface: Qt.rgba(
        Theme.cfgBg.r,
        Theme.cfgBg.g,
        Theme.cfgBg.b,
        Config.themeOpacity >= 0.999 ? 1.0 : Math.max(0.90, Config.themeOpacity)
    )

    function _sendSession(obj) {
        if (!sessionProc.running) return
        try {
            sessionProc.write(JSON.stringify(obj) + "\n")
        } catch (e) {}
    }

    function _requestPixel(x, y, force) {
        var now = Date.now()
        if (!force && now - root._lastReqMs < 14) return
        root._lastReqMs = now
        root._sendSession({ cmd: "pixel", x: x, y: y, grid: root.gridSize })
    }

    function _syncImageStatus() {
        var ready = root.loupeActive && freezeImg.status === Image.Ready && freezeImg.implicitWidth > 0 && freezeImg.implicitHeight > 0
        MagnifierService.loupeImageReady = ready
        MagnifierService.loupeImageW = ready ? freezeImg.implicitWidth : 0
        MagnifierService.loupeImageH = ready ? freezeImg.implicitHeight : 0
    }

    function _stopSession() {
        if (sessionProc.running) {
            root._sendSession({ cmd: "quit" })
            sessionProc.running = false
        }
        root.sessionReady = false
        root.freezePath = ""
        root.pixelGrid = []
        MagnifierService.loupeImageReady = false
        MagnifierService.loupeImageW = 0
        MagnifierService.loupeImageH = 0
        MagnifierService.loupeMonitor = ""
    }

    Process {
        id: sessionProc
        running: root.loupeActive
        command: root.targetOutputName !== ""
            ? [Quickshell.shellDir + "/bin/qsua", "shot", "session", "--output", root.targetOutputName]
            : [Quickshell.shellDir + "/bin/qsua", "shot", "session"]
        stdinEnabled: true

        stdout: SplitParser {
            onRead: function(line) {
                var s = String(line || "").trim()
                if (!s) return
                var msg = null
                try { msg = JSON.parse(s) } catch (e) { return }
                if (!msg) return
                if (msg.type === "ready") {
                    root.freezePath = String(msg.imagePath || "")
                    if (msg.monitor && msg.monitor.name)
                        MagnifierService.loupeMonitor = String(msg.monitor.name)
                    else
                        MagnifierService.loupeMonitor = root.targetOutputName
                    root.sessionReady = true
                    if (!root.cursorMoved && root.width > 0 && root.height > 0) {
                        root.cursorX = Math.round(root.width / 2)
                        root.cursorY = Math.round(root.height / 2)
                    }
                    root._requestPixel(root.cursorX, root.cursorY, true)
                } else if (msg.type === "pixel") {
                    root.pixelHex = String(msg.hex || "#000000")
                    if (Array.isArray(msg.grid)) {
                        root.pixelGrid = msg.grid
                        var gs = Number(msg.gridSize || 0)
                        root.actualGridSize = gs > 0 ? gs : Math.max(1, Math.round(Math.sqrt(msg.grid.length)))
                    }
                    loupeCanvas.requestPaint()
                }
            }
        }
        onExited: {
            root.sessionReady = false
        }
    }

    onLoupeActiveChanged: {
        if (loupeActive) {
            root.targetScreen = root._pickTargetScreen()
            root.copiedBadge = ""
            root.pixelGrid = []
            root.freezePath = ""
            root.cursorMoved = false
            Qt.callLater(function() { keyCatcher.forceActiveFocus() })
        } else {
            root._stopSession()
        }
    }

    Component.onDestruction: {
        root._stopSession()
    }

    // Заморожений скріншот активного монітора під лупою (чесний 1:1 HiDPI)
    Image {
        id: freezeImg
        visible: root.loupeActive && root.freezePath !== ""
        anchors.fill: parent
        source: root.freezePath !== "" ? ("file://" + root.freezePath) : ""
        fillMode: Image.Stretch
        cache: false
        asynchronous: false
        smooth: false
        onStatusChanged: root._syncImageStatus()
        onImplicitWidthChanged: root._syncImageStatus()
        onImplicitHeightChanged: root._syncImageStatus()
    }

    Item {
        id: keyCatcher
        anchors.fill: parent
        focus: root.loupeActive
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                MagnifierService.closeLoupe()
                event.accepted = true
            }
        }
    }

    // ==================== РЕЖИМ 1: HUD-БЕЙДЖ GPU-ЗУМУ ====================
    Rectangle {
        visible: root.hudOnly
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 44
        width: hudRow.implicitWidth + 24
        height: 36
        radius: 12
        color: root.solidSurface
        border.width: 1
        border.color: Theme.softBorder

        Row {
            id: hudRow
            anchors.centerIn: parent
            spacing: 8

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰍉"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 14
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: MagnifierService.zoomFactor.toFixed(MagnifierService.zoomFactor % 1 === 0 ? 1 : 2) + "×"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 13
                font.bold: true
            }
        }
    }

    // ==================== РЕЖИМ 2: ПІКСЕЛЬНА ЛУПА 180×180 ====================
    MouseArea {
        visible: root.loupeActive
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.CrossCursor

        onPositionChanged: function(mouse) {
            root.cursorMoved = true
            root.cursorX = mouse.x
            root.cursorY = mouse.y
            if (root.sessionReady)
                root._requestPixel(mouse.x, mouse.y, false)
        }
        onWheel: function(wheel) {
            if (wheel.angleDelta.y > 0)
                root.magScale = 8
            else if (wheel.angleDelta.y < 0)
                root.magScale = 4
            if (root.sessionReady)
                root._requestPixel(root.cursorX, root.cursorY, true)
        }
        onClicked: function(mouse) {
            if (mouse.button === Qt.RightButton) {
                MagnifierService.closeLoupe()
                return
            }
            if (mouse.button === Qt.LeftButton) {
                ClipboardService.setText(root.pixelHex)
                root.copiedBadge = root.pixelHex
                MagnifierService.closeLoupe()
            }
        }
    }

    // Лінза 180×180 біля курсора з HEX-плашкою (з'являється тільки коли кадр готовий)
    Item {
        id: loupeBox
        visible: root.loupeActive && root.sessionReady && freezeImg.status === Image.Ready
        width: 180
        height: 214
        x: (root.cursorX + 24 + width <= root.width) ? (root.cursorX + 24) : Math.max(8, root.cursorX - width - 24)
        y: (root.cursorY + 24 + height <= root.height) ? (root.cursorY + 24) : Math.max(8, root.cursorY - height - 24)

        Rectangle {
            id: lensFrame
            width: 180
            height: 180
            radius: 18
            color: root.solidSurface
            border.width: 1.5
            border.color: Theme.accent
            clip: true

            Canvas {
                id: loupeCanvas
                anchors.fill: parent
                anchors.margins: 2

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    var grid = root.pixelGrid || []
                    var n = root.actualGridSize > 0 ? root.actualGridSize : Math.round(Math.sqrt(grid.length))
                    if (n <= 0 || grid.length < n * n) return
                    var cellW = width / n
                    var cellH = height / n
                    for (var r = 0; r < n; ++r) {
                        for (var c = 0; c < n; ++c) {
                            ctx.fillStyle = grid[r * n + c] || "#000000"
                            ctx.fillRect(Math.floor(c * cellW), Math.floor(r * cellH), Math.ceil(cellW) + 1, Math.ceil(cellH) + 1)
                        }
                    }
                    // Тонка піксельна сітка
                    ctx.strokeStyle = "rgba(255,255,255,0.14)"
                    ctx.lineWidth = 0.5
                    for (var i = 1; i < n; ++i) {
                        ctx.beginPath()
                        ctx.moveTo(i * cellW, 0)
                        ctx.lineTo(i * cellW, height)
                        ctx.stroke()
                        ctx.beginPath()
                        ctx.moveTo(0, i * cellH)
                        ctx.lineTo(width, i * cellH)
                        ctx.stroke()
                    }
                    // Перехрестя центрального пікселя
                    var mid = Math.floor(n / 2)
                    ctx.strokeStyle = "#FFFFFF"
                    ctx.lineWidth = 1.5
                    ctx.strokeRect(mid * cellW + 0.5, mid * cellH + 0.5, cellW - 1, cellH - 1)
                }
            }
        }

        // Плашка з HEX + масштабом 4×/8×
        Rectangle {
            anchors.top: lensFrame.bottom
            anchors.topMargin: 6
            anchors.horizontalCenter: lensFrame.horizontalCenter
            width: 180
            height: 28
            radius: 9
            color: root.solidSurface
            border.width: 1
            border.color: Theme.softBorder

            Row {
                anchors.centerIn: parent
                spacing: 8

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 12
                    height: 12
                    radius: 3
                    color: root.pixelHex
                    border.width: 1
                    border.color: Theme.softBorder
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.pixelHex
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.bold: true
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.magScale + "×"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                }
            }
        }
    }
}
