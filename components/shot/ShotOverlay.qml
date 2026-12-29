import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import ".."

// ============================================================================
// ShotOverlay — нативна студія скріншотів, екранної піпетки (8× лупа) та
// QR-сканера поверх freeze-кадру від `bin/qsua shot session`.
//
// Нульовий слід у VRAM після закриття: `freezeImage.source = ""` + `quit`.
// ============================================================================
PanelWindow {
    id: shotWin

    signal exported(var info)
    signal colorPicked(string hex, string formatted)
    signal qrCopied(string payload)
    signal ocrResult(var info)
    signal rulerCopied(string formatted, string detail)

    property bool shown: false
    property bool closing: false
    property bool capturing: false
    property string mode: "region" // "region" | "window" | "screen" | "picker" | "qr" | "ocr" | "ruler"

    // Дані сесії від `qsua shot session`
    property bool sessionReady: false
    property string freezePath: ""
    property var monitorInfo: ({ name: "", logicalW: 1600, logicalH: 1000, physW: 1600, physH: 1000, scale: 1.0 })
    property var windowsList: []

    // Виділення (в логічних координатах екрана)
    property bool hasSelection: false
    property real selX: 0
    property real selY: 0
    property real selW: 0
    property real selH: 0

    // Підсвічене вікно під курсором
    property var hoveredWindow: null

    // Інструменти анотацій
    property string activeTool: "" // "" | "arrow" | "rect" | "freehand" | "highlight" | "text" | "blur" | "pixelate"
    property string activeColor: String(Theme.accent)
    property int strokeWidth: 3
    readonly property var strokeWidths: [2, 3, 6]
    property var annotations: []
    property var draftAnnotation: null
    property var textItems: []
    property bool editingText: false
    property real editTextX: 0
    property real editTextY: 0

    // Піпетка / 8× лупа
    property real cursorX: 0
    property real cursorY: 0
    property bool shiftHeld: false
    property bool altHeld: false
    property string pixelHex: "#000000"
    property string pixelRgb: "rgb(0, 0, 0)"
    property string pixelOklch: "oklch(0.00 0.00 0)"
    property int pixelGridSize: 11
    property var pixelGrid: []
    property int colorFormatIndex: 0 // 0=HEX, 1=RGB, 2=OKLCH
    property double _lastPixelReqMs: 0

    // QR-сканер, OCR та Піксельна лінійка
    property var qrMatches: []
    property bool qrSearched: false
    property bool ocrRunning: false
    property bool rulerActive: false
    property real rulerStartX: 0
    property real rulerStartY: 0
    property real rulerEndX: 0
    property real rulerEndY: 0
    property bool exporting: false

    readonly property var paletteColors: [
        String(Theme.accent),
        "#F38BA8",
        "#A6E3A1",
        "#F9E2AF",
        "#FAB387",
        "#FFFFFF",
        "#1E1E2E"
    ]

    readonly property string formattedColor: {
        if (shotWin.colorFormatIndex === 1) return shotWin.pixelRgb
        if (shotWin.colorFormatIndex === 2) return shotWin.pixelOklch
        return shotWin.pixelHex
    }

    // Вікно залишається прихованим і без keyboardFocus до приходу події `ready`
    // (коли freeze-кадр уже знятий) — щоб відкриті попапи оболонки в режимі скріншотів
    // не схлопувались від втрати фокусу до моменту захоплення.
    visible: shotWin.shown && shotWin.sessionReady
    color: "transparent"

    screen: {
        var name = shotWin.monitorInfo && shotWin.monitorInfo.name ? String(shotWin.monitorInfo.name) : ""
        if (name !== "") {
            for (var i = 0; i < Quickshell.screens.length; ++i) {
                if (Quickshell.screens[i] && Quickshell.screens[i].name === name)
                    return Quickshell.screens[i]
            }
        }
        return PanelController.panelScreen
            ? PanelController.panelScreen
            : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
    }

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qsua-shot"
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.exclusiveZone: -1
    WlrLayershell.keyboardFocus: shotWin.shown && shotWin.sessionReady && !shotWin.closing
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // ================= Публічне API =================
    function open(initialMode) {
        var m = String(initialMode || "region").trim().toLowerCase()
        if (m !== "region" && m !== "window" && m !== "screen"
                && m !== "picker" && m !== "qr" && m !== "ocr" && m !== "ruler")
            m = "region"
        shotWin.mode = m
        shotWin.resetState()
        shotWin.freezePath = ""
        shotWin.sessionReady = false
        shotWin.closing = false
        shotWin.capturing = true
        shotWin.shown = true
        shotWin.activeColor = String(Theme.accent)
        shotProc.running = false
        shotProc.running = true
    }

    function close() {
        if (!shotWin.shown && !shotWin.closing && !shotWin.capturing)
            return
        shotWin.closing = true
        shotWin.capturing = false
        shotWin.freezePath = ""
        shotWin._send({ cmd: "quit" })
        // Негайно звільняємо текстуру freeze-кадру з VRAM
        shotWin.freezePath = ""
        shotWin.sessionReady = false
        shotWin.resetState()
        shotWin.shown = false
        shotWin.closing = false
        quitTimer.restart()
    }

    function resetState() {
        shotWin.hasSelection = false
        shotWin.selX = 0
        shotWin.selY = 0
        shotWin.selW = 0
        shotWin.selH = 0
        shotWin.hoveredWindow = null
        shotWin.activeTool = ""
        shotWin.annotations = []
        shotWin.draftAnnotation = null
        shotWin.textItems = []
        shotWin.editingText = false
        shotWin.pixelGrid = []
        shotWin.qrMatches = []
        shotWin.qrSearched = false
        shotWin.ocrRunning = false
        shotWin.rulerActive = false
        shotWin.rulerStartX = 0
        shotWin.rulerStartY = 0
        shotWin.rulerEndX = 0
        shotWin.rulerEndY = 0
        shotWin.shiftHeld = false
        shotWin.altHeld = false
        shotWin.exporting = false
        if (annotCanvas)
            annotCanvas.requestPaint()
    }

    function _rulerScale() {
        var s = Number(shotWin.monitorInfo && shotWin.monitorInfo.scale ? shotWin.monitorInfo.scale : 1.0)
        return (isNaN(s) || s <= 0) ? 1.0 : s
    }

    function _rulerMetrics() {
        var sc = shotWin._rulerScale()
        var dx = Math.abs(shotWin.rulerEndX - shotWin.rulerStartX)
        var dy = Math.abs(shotWin.rulerEndY - shotWin.rulerStartY)
        var pw = Math.round(dx * sc)
        var ph = Math.round(dy * sc)
        var diag = Math.round(Math.sqrt(dx * dx + dy * dy) * sc)
        var x1 = Math.round(shotWin.rulerStartX * sc)
        var y1 = Math.round(shotWin.rulerStartY * sc)
        var x2 = Math.round(shotWin.rulerEndX * sc)
        var y2 = Math.round(shotWin.rulerEndY * sc)
        var label = (pw === 0 || ph === 0)
            ? (Math.max(pw, ph) + " px")
            : (pw + "×" + ph + " px")
        var copyStr = (pw === 0 || ph === 0)
            ? (Math.max(pw, ph) + " px")
            : (pw + "x" + ph + " px")
        return { pw: pw, ph: ph, diag: diag, x1: x1, y1: y1, x2: x2, y2: y2, label: label, copyStr: copyStr }
    }

    function copyRulerMeasurement() {
        if (!shotWin.rulerActive)
            return
        var m = shotWin._rulerMetrics()
        if (m.pw < 1 && m.ph < 1)
            return
        ClipboardService.setText(m.copyStr)
        var detail = I18n.t("shot.ruler_copied_detail", { diag: m.diag, x1: m.x1, y1: m.y1, x2: m.x2, y2: m.y2 })
        shotWin.close()
        shotWin.rulerCopied(m.label, detail)
    }

    function setMode(m) {
        shotWin.mode = m
        shotWin.activeTool = ""
        shotWin.editingText = false
        shotWin.ocrRunning = false
        shotWin.rulerActive = false
        if (m === "screen") {
            shotWin.selX = 0
            shotWin.selY = 0
            shotWin.selW = shotWin.width > 0 ? shotWin.width : Number(shotWin.monitorInfo.logicalW || 1600)
            shotWin.selH = shotWin.height > 0 ? shotWin.height : Number(shotWin.monitorInfo.logicalH || 1000)
            shotWin.hasSelection = true
        } else if (m === "qr") {
            shotWin.hasSelection = false
            shotWin.qrSearched = false
            shotWin.qrMatches = []
            if (shotWin.sessionReady)
                shotWin._send({ cmd: "qr" })
        } else if (m === "picker") {
            shotWin.hasSelection = false
            if (shotWin.sessionReady)
                shotWin._requestPixel(shotWin.cursorX, shotWin.cursorY)
        } else {
            shotWin.hasSelection = false
        }
        annotCanvas.requestPaint()
    }

    function _send(obj) {
        if (!shotProc.running)
            return
        try {
            shotProc.write(JSON.stringify(obj) + "\n")
        } catch (e) {}
    }

    function _requestPixel(x, y) {
        var now = Date.now()
        if (now - shotWin._lastPixelReqMs < 14)
            return
        shotWin._lastPixelReqMs = now
        shotWin._send({ cmd: "pixel", x: x, y: y, grid: 11 })
    }

    function _findWindowAt(x, y) {
        var list = shotWin.windowsList || []
        for (var i = 0; i < list.length; ++i) {
            var w = list[i]
            if (x >= w.x && x <= w.x + w.w && y >= w.y && y <= w.y + w.h)
                return w
        }
        return null
    }

    function _commitTextEdit() {
        if (!shotWin.editingText)
            return
        var txt = inlineTextInput.text.trim()
        shotWin.editingText = false
        inlineTextInput.text = ""
        if (txt.length > 0) {
            var list = shotWin.textItems.slice()
            list.push({
                x: shotWin.editTextX,
                y: shotWin.editTextY,
                text: txt,
                color: shotWin.activeColor,
                size: 14 + shotWin.strokeWidth * 2
            })
            shotWin.textItems = list
        }
        keyScope.forceActiveFocus()
    }

    function undoAnnotation() {
        if (shotWin.textItems.length > 0 && (shotWin.annotations.length === 0 || shotWin.activeTool === "text")) {
            var t = shotWin.textItems.slice()
            t.pop()
            shotWin.textItems = t
            return
        }
        if (shotWin.annotations.length > 0) {
            var a = shotWin.annotations.slice()
            a.pop()
            shotWin.annotations = a
            annotCanvas.requestPaint()
        }
    }

    function clearAnnotations() {
        shotWin.annotations = []
        shotWin.textItems = []
        shotWin.draftAnnotation = null
        annotCanvas.requestPaint()
    }

    function scanSelectionQr() {
        if (!shotWin.sessionReady)
            return
        shotWin.qrSearched = false
        shotWin.qrMatches = []
        if (shotWin.hasSelection && shotWin.selW > 8 && shotWin.selH > 8) {
            shotWin._send({
                cmd: "qr",
                rect: { x: shotWin.selX, y: shotWin.selY, w: shotWin.selW, h: shotWin.selH }
            })
        } else {
            shotWin._send({ cmd: "qr" })
        }
    }

    function performExport(action) {
        if (!shotWin.sessionReady || shotWin.exporting)
            return
        shotWin._commitTextEdit()
        var rx = shotWin.hasSelection ? shotWin.selX : 0
        var ry = shotWin.hasSelection ? shotWin.selY : 0
        var rw = shotWin.hasSelection ? shotWin.selW : (shotWin.width || Number(shotWin.monitorInfo.logicalW || 1600))
        var rh = shotWin.hasSelection ? shotWin.selH : (shotWin.height || Number(shotWin.monitorInfo.logicalH || 1000))
        if (rw < 4 || rh < 4)
            return

        shotWin.exporting = true

        if (shotWin.textItems.length > 0) {
            var sc = Number(shotWin.monitorInfo.scale || 1.0)
            var pw = Math.max(1, Math.round(rw * sc))
            var ph = Math.max(1, Math.round(rh * sc))
            var tmpPath = "/tmp/qsua-shot-text-" + Date.now() + ".png"
            textLayerBox.grabToImage(function(result) {
                var ok = result && result.saveToFile(tmpPath)
                shotWin._send({
                    cmd: "export",
                    rect: { x: rx, y: ry, w: rw, h: rh },
                    annotations: shotWin.annotations,
                    textLayerPath: ok ? tmpPath : "",
                    action: action
                })
            }, Qt.size(pw, ph))
        } else {
            shotWin._send({
                cmd: "export",
                rect: { x: rx, y: ry, w: rw, h: rh },
                annotations: shotWin.annotations,
                action: action
            })
        }
    }

    Timer {
        id: quitTimer
        interval: 250
        repeat: false
        onTriggered: {
            if (!shotWin.shown && shotProc.running)
                shotProc.running = false
        }
    }

    // ================= Короткоживуча сесія `qsua shot session` =================
    Process {
        id: shotProc
        running: false
        command: [Quickshell.shellDir + "/bin/qsua", "shot", "session"]
        stdinEnabled: true

        onExited: function() {
            if (shotWin.capturing) {
                shotWin.capturing = false
                shotWin.close()
            }
        }

        stdout: SplitParser {
            onRead: function(line) {
                var s = String(line || "").trim()
                if (s.length === 0)
                    return
                var msg = null
                try { msg = JSON.parse(s) } catch (e) { return }
                if (!msg || !msg.type)
                    return

                if (msg.type === "ready") {
                    shotWin.monitorInfo = msg.monitor || shotWin.monitorInfo
                    shotWin.windowsList = Array.isArray(msg.windows) ? msg.windows : []
                    shotWin.freezePath = String(msg.imagePath || "")
                    shotWin.capturing = false
                    shotWin.sessionReady = true
                    Qt.callLater(function() {
                        if (shotWin.shown && shotWin.sessionReady)
                            keyScope.forceActiveFocus()
                    })
                    if (shotWin.mode === "screen") {
                        shotWin.setMode("screen")
                    } else if (shotWin.mode === "qr") {
                        shotWin._send({ cmd: "qr" })
                    } else if (shotWin.mode === "picker") {
                        shotWin._requestPixel(shotWin.width * 0.5, shotWin.height * 0.5)
                    }
                } else if (msg.type === "pixel") {
                    shotWin.pixelHex = String(msg.hex || "#000000")
                    shotWin.pixelRgb = String(msg.rgb || "rgb(0, 0, 0)")
                    shotWin.pixelOklch = String(msg.oklch || "oklch(0.00 0.00 0)")
                    shotWin.pixelGridSize = Number(msg.gridSize || 11)
                    shotWin.pixelGrid = Array.isArray(msg.grid) ? msg.grid : []
                } else if (msg.type === "qr") {
                    shotWin.qrMatches = Array.isArray(msg.matches) ? msg.matches : []
                    shotWin.qrSearched = true
                } else if (msg.type === "ocr") {
                    shotWin.ocrRunning = false
                    var ocrText = String(msg.text || "")
                    if (msg.ok && ocrText.length > 0)
                        ClipboardService.setText(ocrText)
                    shotWin.close()
                    shotWin.ocrResult({
                        ok: msg.ok === true,
                        text: ocrText,
                        lang: String(msg.lang || ""),
                        chars: Number(msg.chars || ocrText.length),
                        missing: String(msg.missing || ""),
                        error: String(msg.error || ""),
                        installHint: String(msg.installHint || "")
                    })
                } else if (msg.type === "exported") {
                    shotWin.exporting = false
                    if (msg.ok) {
                        var payload = {
                            action: msg.action,
                            savedPath: msg.savedPath || "",
                            thumbPath: msg.thumbPath || "",
                            pinPath: msg.pinPath || "",
                            physW: msg.physW || 0,
                            physH: msg.physH || 0,
                            logicalW: msg.logicalW || 0,
                            logicalH: msg.logicalH || 0,
                            selX: shotWin.selX,
                            selY: shotWin.selY
                        }
                        shotWin.close()
                        shotWin.exported(payload)
                    } else {
                        console.warn("ShotOverlay: export failed:", msg.error || "unknown")
                        shotWin.close()
                        shotWin.exported({
                            action: "error",
                            op: String(msg.action || ""),
                            error: String(msg.error || "Export failed")
                        })
                    }
                }
            }
        }
    }

    // ================= Клавіатура та фокус =================
    FocusScope {
        id: keyScope
        anchors.fill: parent
        focus: true

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Shift)
                shotWin.shiftHeld = true
            if (event.key === Qt.Key_Alt)
                shotWin.altHeld = true

            if (shotWin.editingText)
                return

            if (event.key === Qt.Key_Escape) {
                if (shotWin.mode === "ruler" && shotWin.rulerActive) {
                    shotWin.rulerActive = false
                } else if (shotWin.activeTool !== "") {
                    shotWin.activeTool = ""
                } else if (shotWin.hasSelection && shotWin.mode !== "screen") {
                    shotWin.hasSelection = false
                    shotWin.clearAnnotations()
                } else {
                    shotWin.close()
                }
                event.accepted = true
                return
            }

            if (event.key === Qt.Key_1) { shotWin.setMode("region"); event.accepted = true; return }
            if (event.key === Qt.Key_2) { shotWin.setMode("window"); event.accepted = true; return }
            if (event.key === Qt.Key_3) { shotWin.setMode("screen"); event.accepted = true; return }
            if (event.key === Qt.Key_4 || event.key === Qt.Key_C) { shotWin.setMode("picker"); event.accepted = true; return }
            if (event.key === Qt.Key_5 || event.key === Qt.Key_Q) { shotWin.setMode("qr"); event.accepted = true; return }
            if (event.key === Qt.Key_6 || event.key === Qt.Key_O) { shotWin.setMode("ocr"); event.accepted = true; return }
            if (event.key === Qt.Key_7 || event.key === Qt.Key_R) { shotWin.setMode("ruler"); event.accepted = true; return }

            if (shotWin.mode === "ruler" && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && shotWin.rulerActive) {
                shotWin.copyRulerMeasurement()
                event.accepted = true
                return
            }

            if (shotWin.mode === "picker" && event.key === Qt.Key_Tab) {
                shotWin.colorFormatIndex = (shotWin.colorFormatIndex + 1) % 3
                event.accepted = true
                return
            }

            if (event.key === Qt.Key_B
                    && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                    && (shotWin.hasSelection || shotWin.mode === "screen")) {
                shotWin.activeTool = shotWin.activeTool === "freehand" ? "" : "freehand"
                event.accepted = true
                return
            }

            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Z) {
                shotWin.undoAnnotation()
                event.accepted = true
                return
            }
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) {
                if (shotWin.hasSelection || shotWin.mode === "screen")
                    shotWin.performExport("save")
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_P && (shotWin.hasSelection || shotWin.mode === "screen")) {
                shotWin.performExport("pin")
                event.accepted = true
                return
            }
            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                    && (shotWin.hasSelection || shotWin.mode === "screen")) {
                shotWin.performExport("copy")
                event.accepted = true
                return
            }
        }

        Keys.onReleased: function(event) {
            if (event.key === Qt.Key_Shift)
                shotWin.shiftHeld = false
            if (event.key === Qt.Key_Alt)
                shotWin.altHeld = false
        }

        // ================= 1. Freeze-кадр екрана =================
        Image {
            id: freezeImage
            anchors.fill: parent
            source: shotWin.shown && shotWin.freezePath.length > 0 ? ("file://" + shotWin.freezePath) : ""
            sourceSize: Qt.size(
                Math.max(1, Math.round(shotWin.width * Screen.devicePixelRatio)),
                Math.max(1, Math.round(shotWin.height * Screen.devicePixelRatio))
            )
            fillMode: Image.Stretch
            smooth: false
            cache: false
        }

        // ================= 2. 4-прямокутникова вуаль навколо виділення (без FBO!) =================
        readonly property color scrimColor: Qt.rgba(0.03, 0.04, 0.06, 0.48)
        readonly property bool showScrim: shotWin.mode === "region" || shotWin.mode === "window" || shotWin.mode === "screen" || shotWin.mode === "ocr"

        Rectangle {
            visible: parent.showScrim && !shotWin.hasSelection
            anchors.fill: parent
            color: parent.scrimColor
        }
        // Top scrim
        Rectangle {
            visible: parent.showScrim && shotWin.hasSelection
            x: 0; y: 0; width: parent.width; height: Math.max(0, shotWin.selY)
            color: parent.scrimColor
        }
        // Bottom scrim
        Rectangle {
            visible: parent.showScrim && shotWin.hasSelection
            x: 0; y: shotWin.selY + shotWin.selH; width: parent.width; height: Math.max(0, parent.height - (shotWin.selY + shotWin.selH))
            color: parent.scrimColor
        }
        // Left scrim
        Rectangle {
            visible: parent.showScrim && shotWin.hasSelection
            x: 0; y: shotWin.selY; width: Math.max(0, shotWin.selX); height: Math.max(0, shotWin.selH)
            color: parent.scrimColor
        }
        // Right scrim
        Rectangle {
            visible: parent.showScrim && shotWin.hasSelection
            x: shotWin.selX + shotWin.selW; y: shotWin.selY
            width: Math.max(0, parent.width - (shotWin.selX + shotWin.selW))
            height: Math.max(0, shotWin.selH)
            color: parent.scrimColor
        }

        // ================= 3. Підсвітка вікна під курсором =================
        Rectangle {
            visible: !shotWin.hasSelection && (shotWin.mode === "window" || shotWin.mode === "region") && shotWin.hoveredWindow !== null
            x: shotWin.hoveredWindow ? shotWin.hoveredWindow.x : 0
            y: shotWin.hoveredWindow ? shotWin.hoveredWindow.y : 0
            width: shotWin.hoveredWindow ? shotWin.hoveredWindow.w : 0
            height: shotWin.hoveredWindow ? shotWin.hoveredWindow.h : 0
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
            border.width: 2
            border.color: Theme.accent
            radius: 4

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.margins: 8
                height: 22
                width: winBadgeTxt.implicitWidth + 14
                radius: 6
                color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.90)
                border.width: 1
                border.color: Theme.glassBorder

                Text {
                    id: winBadgeTxt
                    anchors.centerIn: parent
                    text: shotWin.hoveredWindow
                        ? ((shotWin.hoveredWindow["class"] || shotWin.hoveredWindow.title || "Window")
                           + " · " + shotWin.hoveredWindow.w + "×" + shotWin.hoveredWindow.h)
                        : ""
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }
        }

        // ================= 4. Шар прев'ю анотацій (Canvas) =================
        Canvas {
            id: annotCanvas
            anchors.fill: parent
            z: 6

            function _drawOne(ctx, a) {
                if (!a) return
                ctx.save()
                ctx.strokeStyle = a.color || String(Theme.accent)
                ctx.fillStyle = a.color || String(Theme.accent)
                ctx.lineWidth = Number(a.strokeWidth || 3)
                ctx.lineCap = "round"
                ctx.lineJoin = "round"

                if (a.kind === "rect") {
                    ctx.strokeRect(a.x, a.y, a.w, a.h)
                } else if (a.kind === "highlight") {
                    ctx.globalAlpha = 0.36
                    ctx.fillRect(a.x, a.y, a.w, a.h)
                } else if (a.kind === "blur") {
                    ctx.fillStyle = "rgba(137,180,250,0.22)"
                    ctx.fillRect(a.x, a.y, a.w, a.h)
                    ctx.setLineDash([5, 4])
                    ctx.lineWidth = 1.5
                    ctx.strokeStyle = "#89B4FA"
                    ctx.strokeRect(a.x, a.y, a.w, a.h)
                } else if (a.kind === "pixelate") {
                    // Живий прев'ю-прямокутник мозаїки з кроком blockSize
                    var bs = Math.max(8, Number(a.blockSize || Config.shotRedactBlockSize || 14))
                    var x0 = a.x
                    var y0 = a.y
                    var x1 = a.x + a.w
                    var y1 = a.y + a.h
                    ctx.save()
                    ctx.beginPath()
                    ctx.rect(x0, y0, a.w, a.h)
                    ctx.clip()
                    for (var py = y0, rowIdx = 0; py < y1; py += bs, rowIdx++) {
                        for (var px = x0, colIdx = 0; px < x1; px += bs, colIdx++) {
                            var darkCell = ((rowIdx + colIdx) % 2) === 0
                            ctx.fillStyle = darkCell ? "rgba(24,24,37,0.62)" : "rgba(249,226,175,0.34)"
                            ctx.fillRect(px, py, Math.min(bs, x1 - px), Math.min(bs, y1 - py))
                        }
                    }
                    ctx.restore()
                    ctx.setLineDash([5, 4])
                    ctx.lineWidth = 1.5
                    ctx.strokeStyle = "#F9E2AF"
                    ctx.strokeRect(x0, y0, a.w, a.h)
                } else if (a.kind === "freehand") {
                    var pts = a.points
                    if (pts && pts.length === 1) {
                        ctx.beginPath()
                        ctx.arc(pts[0][0], pts[0][1], Math.max(0.75, ctx.lineWidth * 0.5), 0, Math.PI * 2)
                        ctx.fill()
                    } else if (pts && pts.length === 2) {
                        ctx.beginPath()
                        ctx.moveTo(pts[0][0], pts[0][1])
                        ctx.lineTo(pts[1][0], pts[1][1])
                        ctx.stroke()
                    } else if (pts && pts.length >= 3) {
                        ctx.beginPath()
                        ctx.moveTo(pts[0][0], pts[0][1])
                        for (var j = 1; j < pts.length - 1; ++j) {
                            var mx = (pts[j][0] + pts[j + 1][0]) * 0.5
                            var my = (pts[j][1] + pts[j + 1][1]) * 0.5
                            ctx.quadraticCurveTo(pts[j][0], pts[j][1], mx, my)
                        }
                        var lastPt = pts[pts.length - 1]
                        ctx.lineTo(lastPt[0], lastPt[1])
                        ctx.stroke()
                    }
                } else if (a.kind === "arrow") {
                    var dx = a.x2 - a.x1
                    var dy = a.y2 - a.y1
                    var len = Math.sqrt(dx * dx + dy * dy)
                    if (len >= 2) {
                        var ux = dx / len
                        var uy = dy / len
                        var hLen = Math.min(len * 0.45, Math.max(12, ctx.lineWidth * 4.2))
                        var hW = hLen * 0.48
                        var bx = a.x2 - ux * hLen
                        var by = a.y2 - uy * hLen
                        ctx.beginPath()
                        ctx.moveTo(a.x1, a.y1)
                        ctx.lineTo(bx, by)
                        ctx.stroke()
                        ctx.beginPath()
                        ctx.moveTo(a.x2, a.y2)
                        ctx.lineTo(bx - uy * hW, by + ux * hW)
                        ctx.lineTo(bx + uy * hW, by - ux * hW)
                        ctx.closePath()
                        ctx.fill()
                    }
                }
                ctx.restore()
            }

            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                var list = shotWin.annotations || []
                for (var i = 0; i < list.length; ++i)
                    _drawOne(ctx, list[i])
                if (shotWin.draftAnnotation)
                    _drawOne(ctx, shotWin.draftAnnotation)
            }
        }

        // ================= 5. Прозорий текстовий шар для експорту =================
        Item {
            id: textLayerBox
            x: shotWin.selX
            y: shotWin.selY
            width: Math.max(1, shotWin.selW)
            height: Math.max(1, shotWin.selH)
            clip: true
            z: 7

            Repeater {
                model: shotWin.textItems
                delegate: Text {
                    required property var modelData
                    x: modelData.x - shotWin.selX
                    y: modelData.y - shotWin.selY
                    text: modelData.text
                    color: modelData.color
                    font.family: Theme.fontUi
                    font.pixelSize: modelData.size
                    font.weight: Font.DemiBold
                    style: Text.Outline
                    styleColor: Qt.rgba(0, 0, 0, 0.7)
                }
            }
        }

        // ================= 6. Рамка виділення + 8 ручок + W×H бейдж =================
        Rectangle {
            id: selBox
            visible: shotWin.hasSelection && shotWin.selW > 2 && shotWin.selH > 2
            x: shotWin.selX
            y: shotWin.selY
            width: shotWin.selW
            height: shotWin.selH
            color: "transparent"
            border.width: 2
            border.color: Theme.accent
            z: 8

            // Бейдж W × H
            Rectangle {
                anchors.left: parent.left
                anchors.bottom: parent.top
                anchors.bottomMargin: 6
                visible: parent.y > 32
                height: 20
                width: dimTxt.implicitWidth + 12
                radius: 5
                color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.90)
                border.width: 1
                border.color: Theme.glassBorder

                Text {
                    id: dimTxt
                    anchors.centerIn: parent
                    text: Math.round(shotWin.selW) + " × " + Math.round(shotWin.selH)
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }

            // 8 ручок зміни розміру
            Repeater {
                model: [
                    { k: "tl", ax: 0.0, ay: 0.0, cur: Qt.SizeFDiagCursor },
                    { k: "tc", ax: 0.5, ay: 0.0, cur: Qt.SizeVerCursor },
                    { k: "tr", ax: 1.0, ay: 0.0, cur: Qt.SizeBDiagCursor },
                    { k: "ml", ax: 0.0, ay: 0.5, cur: Qt.SizeHorCursor },
                    { k: "mr", ax: 1.0, ay: 0.5, cur: Qt.SizeHorCursor },
                    { k: "bl", ax: 0.0, ay: 1.0, cur: Qt.SizeBDiagCursor },
                    { k: "bc", ax: 0.5, ay: 1.0, cur: Qt.SizeVerCursor },
                    { k: "br", ax: 1.0, ay: 1.0, cur: Qt.SizeFDiagCursor }
                ]

                delegate: Rectangle {
                    id: handleDot
                    required property var modelData
                    visible: shotWin.activeTool === "" && shotWin.mode !== "screen"
                    x: Math.round(selBox.width * modelData.ax - 5)
                    y: Math.round(selBox.height * modelData.ay - 5)
                    width: 10
                    height: 10
                    radius: 5
                    color: Theme.text
                    border.width: 2
                    border.color: Theme.accent
                    z: 15

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: handleDot.modelData.cur
                        preventStealing: true

                        property real startX: 0
                        property real startY: 0
                        property real origX: 0
                        property real origY: 0
                        property real origW: 0
                        property real origH: 0

                        onPressed: function(mouse) {
                            var pt = mapToItem(keyScope, mouse.x, mouse.y)
                            startX = pt.x
                            startY = pt.y
                            origX = shotWin.selX
                            origY = shotWin.selY
                            origW = shotWin.selW
                            origH = shotWin.selH
                        }
                        onPositionChanged: function(mouse) {
                            if (!pressed) return
                            var pt = mapToItem(keyScope, mouse.x, mouse.y)
                            var dx = pt.x - startX
                            var dy = pt.y - startY
                            var k = handleDot.modelData.k
                            var nx = origX, ny = origY, nw = origW, nh = origH
                            if (k.indexOf("l") !== -1) {
                                nx = Math.min(origX + origW - 16, Math.max(0, origX + dx))
                                nw = origX + origW - nx
                            }
                            if (k.indexOf("r") !== -1) {
                                nw = Math.max(16, Math.min(keyScope.width - origX, origW + dx))
                            }
                            if (k.indexOf("t") !== -1) {
                                ny = Math.min(origY + origH - 16, Math.max(0, origY + dy))
                                nh = origY + origH - ny
                            }
                            if (k.indexOf("b") !== -1) {
                                nh = Math.max(16, Math.min(keyScope.height - origY, origH + dy))
                            }
                            shotWin.selX = nx
                            shotWin.selY = ny
                            shotWin.selW = nw
                            shotWin.selH = nh
                        }
                    }
                }
            }
        }

        // ================= 7. Основна інтерактивна MouseArea =================
        MouseArea {
            id: stageMa
            anchors.fill: parent
            hoverEnabled: true
            z: 5
            cursorShape: shotWin.mode === "picker" ? Qt.CrossCursor
                : (shotWin.activeTool !== "" ? Qt.CrossCursor : Qt.CrossCursor)

            property bool draggingSel: false
            property bool drawingAnnot: false
            property real startX: 0
            property real startY: 0

            onPressed: function(mouse) {
                keyScope.forceActiveFocus()
                shotWin.cursorX = mouse.x
                shotWin.cursorY = mouse.y

                if (shotWin.editingText) {
                    shotWin._commitTextEdit()
                    return
                }

                // Піпетка: лівий клік копіює колір і закриває студію
                if (shotWin.mode === "picker") {
                    if (mouse.button === Qt.LeftButton) {
                        var val = shotWin.formattedColor
                        ClipboardService.setText(val)
                        var hx = shotWin.pixelHex
                        shotWin.close()
                        shotWin.colorPicked(hx, val)
                    }
                    return
                }

                if (shotWin.mode === "qr")
                    return

                // Режим малювання анотацій
                if (shotWin.hasSelection && shotWin.activeTool !== "") {
                    if (shotWin.activeTool === "text") {
                        shotWin.editTextX = mouse.x
                        shotWin.editTextY = mouse.y
                        shotWin.editingText = true
                        Qt.callLater(function() { inlineTextInput.forceActiveFocus() })
                        return
                    }
                    if (shotWin.activeTool === "freehand") {
                        var sx0 = shotWin.selX
                        var sy0 = shotWin.selY
                        var sx1 = shotWin.selX + shotWin.selW
                        var sy1 = shotWin.selY + shotWin.selH
                        if (mouse.x < sx0 || mouse.x > sx1 || mouse.y < sy0 || mouse.y > sy1)
                            return
                        drawingAnnot = true
                        startX = mouse.x
                        startY = mouse.y
                        shotWin.draftAnnotation = {
                            kind: "freehand",
                            points: [[mouse.x, mouse.y]],
                            color: shotWin.activeColor,
                            strokeWidth: shotWin.strokeWidth
                        }
                        annotCanvas.requestPaint()
                        return
                    }
                    drawingAnnot = true
                    startX = mouse.x
                    startY = mouse.y
                    shotWin.draftAnnotation = {
                        kind: shotWin.activeTool,
                        x: mouse.x, y: mouse.y, w: 0, h: 0,
                        x1: mouse.x, y1: mouse.y, x2: mouse.x, y2: mouse.y,
                        color: shotWin.activeColor,
                        strokeWidth: shotWin.strokeWidth,
                        blockSize: shotWin.activeTool === "pixelate" ? Config.shotRedactBlockSize : 0
                    }
                    annotCanvas.requestPaint()
                    return
                }

                // Вибір вікна або початок виділення області
                if (shotWin.mode === "window") {
                    var win = shotWin._findWindowAt(mouse.x, mouse.y)
                    if (win) {
                        shotWin.selX = win.x
                        shotWin.selY = win.y
                        shotWin.selW = win.w
                        shotWin.selH = win.h
                        shotWin.hasSelection = true
                    }
                    return
                }

                if (shotWin.mode === "region" || shotWin.mode === "ocr") {
                    draggingSel = true
                    startX = mouse.x
                    startY = mouse.y
                    shotWin.selX = mouse.x
                    shotWin.selY = mouse.y
                    shotWin.selW = 0
                    shotWin.selH = 0
                    shotWin.hasSelection = false
                    return
                }

                if (shotWin.mode === "ruler") {
                    draggingSel = true
                    startX = mouse.x
                    startY = mouse.y
                    shotWin.rulerStartX = mouse.x
                    shotWin.rulerStartY = mouse.y
                    shotWin.rulerEndX = mouse.x
                    shotWin.rulerEndY = mouse.y
                    shotWin.rulerActive = true
                    return
                }
            }

            onPositionChanged: function(mouse) {
                shotWin.cursorX = mouse.x
                shotWin.cursorY = mouse.y

                if (shotWin.mode === "picker" || shotWin.shiftHeld) {
                    if (shotWin.sessionReady)
                        shotWin._requestPixel(mouse.x, mouse.y)
                }

                if (drawingAnnot && shotWin.draftAnnotation) {
                    var d = shotWin.draftAnnotation
                    if (d.kind === "freehand") {
                        var cx = Math.max(shotWin.selX, Math.min(shotWin.selX + shotWin.selW, mouse.x))
                        var cy = Math.max(shotWin.selY, Math.min(shotWin.selY + shotWin.selH, mouse.y))
                        var pts = d.points
                        var prev = pts[pts.length - 1]
                        var pdx = cx - prev[0]
                        var pdy = cy - prev[1]
                        if (pdx * pdx + pdy * pdy >= 6.25) {
                            pts.push([cx, cy])
                            annotCanvas.requestPaint()
                        }
                        return
                    }
                    var nx = Math.min(startX, mouse.x)
                    var ny = Math.min(startY, mouse.y)
                    var nw = Math.abs(mouse.x - startX)
                    var nh = Math.abs(mouse.y - startY)
                    shotWin.draftAnnotation = {
                        kind: d.kind,
                        x: nx, y: ny, w: nw, h: nh,
                        x1: startX, y1: startY, x2: mouse.x, y2: mouse.y,
                        color: d.color,
                        strokeWidth: d.strokeWidth
                    }
                    annotCanvas.requestPaint()
                    return
                }

                if (draggingSel) {
                    if (shotWin.mode === "ruler") {
                        var ex = mouse.x
                        var ey = mouse.y
                        if (shotWin.shiftHeld || (mouse.modifiers & Qt.ShiftModifier)) {
                            if (Math.abs(ex - startX) >= Math.abs(ey - startY))
                                ey = startY
                            else
                                ex = startX
                        }
                        shotWin.rulerEndX = ex
                        shotWin.rulerEndY = ey
                        return
                    }
                    var rx = Math.min(startX, mouse.x)
                    var ry = Math.min(startY, mouse.y)
                    var rw = Math.abs(mouse.x - startX)
                    var rh = Math.abs(mouse.y - startY)
                    shotWin.selX = rx
                    shotWin.selY = ry
                    shotWin.selW = rw
                    shotWin.selH = rh
                    if (rw > 4 || rh > 4)
                        shotWin.hasSelection = true
                    return
                }

                if (!shotWin.hasSelection && (shotWin.mode === "window" || shotWin.mode === "region")) {
                    shotWin.hoveredWindow = shotWin._findWindowAt(mouse.x, mouse.y)
                }
            }

            onReleased: function(mouse) {
                if (drawingAnnot && shotWin.draftAnnotation) {
                    drawingAnnot = false
                    var d = shotWin.draftAnnotation
                    shotWin.draftAnnotation = null
                    if (d.kind === "freehand") {
                        if (d.points && d.points.length > 0) {
                            var fx = Math.max(shotWin.selX, Math.min(shotWin.selX + shotWin.selW, mouse.x))
                            var fy = Math.max(shotWin.selY, Math.min(shotWin.selY + shotWin.selH, mouse.y))
                            var lp = d.points[d.points.length - 1]
                            var fdx = fx - lp[0]
                            var fdy = fy - lp[1]
                            if (fdx * fdx + fdy * fdy >= 1.0)
                                d.points.push([fx, fy])
                            var flist = shotWin.annotations.slice()
                            flist.push(d)
                            shotWin.annotations = flist
                        }
                        annotCanvas.requestPaint()
                        return
                    }
                    if (d.w > 3 || d.h > 3 || Math.abs(d.x2 - d.x1) > 3 || Math.abs(d.y2 - d.y1) > 3) {
                        var list = shotWin.annotations.slice()
                        list.push(d)
                        shotWin.annotations = list
                    }
                    annotCanvas.requestPaint()
                    return
                }

                if (draggingSel) {
                    draggingSel = false
                    if (shotWin.mode === "ruler") {
                        var rm = shotWin._rulerMetrics()
                        if (rm.pw >= 4 || rm.ph >= 4)
                            shotWin.copyRulerMeasurement()
                        else
                            shotWin.rulerActive = false
                        return
                    }
                    if (shotWin.mode === "ocr") {
                        if (shotWin.selW >= 6 && shotWin.selH >= 6 && shotWin.sessionReady && !shotWin.ocrRunning) {
                            shotWin.ocrRunning = true
                            shotWin._send({
                                cmd: "ocr",
                                rect: { x: shotWin.selX, y: shotWin.selY, w: shotWin.selW, h: shotWin.selH }
                            })
                        }
                        return
                    }
                    if (shotWin.selW < 6 && shotWin.selH < 6) {
                        // Клік без перетягування — фіксуємо вікно під курсором
                        var w = shotWin._findWindowAt(mouse.x, mouse.y)
                        if (w) {
                            shotWin.selX = w.x
                            shotWin.selY = w.y
                            shotWin.selW = w.w
                            shotWin.selH = w.h
                            shotWin.hasSelection = true
                        }
                    }
                }
            }

            onWheel: function(wheel) {
                if (shotWin.mode === "picker") {
                    var dir = wheel.angleDelta.y > 0 ? 1 : -1
                    shotWin.colorFormatIndex = (shotWin.colorFormatIndex + dir + 3) % 3
                    wheel.accepted = true
                }
            }
        }

        // Інлайн-ввід тексту для інструмента «Текст»
        Rectangle {
            visible: shotWin.editingText
            x: Math.min(keyScope.width - 220, Math.max(8, shotWin.editTextX))
            y: Math.min(keyScope.height - 40, Math.max(8, shotWin.editTextY))
            width: Math.max(120, inlineTextInput.implicitWidth + 18)
            height: 30
            radius: 6
            color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.92)
            border.width: 1
            border.color: Theme.accent
            z: 30

            TextInput {
                id: inlineTextInput
                anchors.fill: parent
                anchors.margins: 6
                color: shotWin.activeColor
                font.family: Theme.fontUi
                font.pixelSize: 13
                font.weight: Font.DemiBold
                onAccepted: shotWin._commitTextEdit()
                Keys.onEscapePressed: {
                    shotWin.editingText = false
                    text = ""
                    keyScope.forceActiveFocus()
                }
            }
        }

        // ================= 7b. Оверлей піксельної лінійки (0 таймерів, 240 Гц) =================
        Item {
            id: rulerOverlay
            visible: shotWin.mode === "ruler"
            anchors.fill: parent
            z: 22

            // Тонкі напрямні (crosshair) за курсором
            Rectangle {
                x: Math.round(shotWin.cursorX)
                y: 0
                width: 1
                height: parent.height
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
            }
            Rectangle {
                x: 0
                y: Math.round(shotWin.cursorY)
                width: parent.width
                height: 1
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
            }

            // Вимірювальна рамка / лінія
            Rectangle {
                visible: shotWin.rulerActive
                x: Math.min(shotWin.rulerStartX, shotWin.rulerEndX)
                y: Math.min(shotWin.rulerStartY, shotWin.rulerEndY)
                width: Math.max(1, Math.abs(shotWin.rulerEndX - shotWin.rulerStartX))
                height: Math.max(1, Math.abs(shotWin.rulerEndY - shotWin.rulerStartY))
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                border.width: 1
                border.color: Theme.accent
            }

            // Початкова і кінцева мітки
            Rectangle {
                visible: shotWin.rulerActive
                x: shotWin.rulerStartX - 3
                y: shotWin.rulerStartY - 3
                width: 6; height: 6; radius: 3
                color: Theme.accent
            }
            Rectangle {
                visible: shotWin.rulerActive
                x: shotWin.rulerEndX - 3
                y: shotWin.rulerEndY - 3
                width: 6; height: 6; radius: 3
                color: Theme.accent
            }

            // Живий бейдж виміру (W × H px + діагональ і координати при Alt)
            Rectangle {
                id: rulerBadge
                visible: shotWin.rulerActive
                readonly property var metrics: shotWin._rulerMetrics()
                x: Math.max(12, Math.min(parent.width - width - 12,
                    Math.min(shotWin.rulerStartX, shotWin.rulerEndX) + Math.abs(shotWin.rulerEndX - shotWin.rulerStartX) * 0.5 - width * 0.5))
                y: {
                    var topY = Math.min(shotWin.rulerStartY, shotWin.rulerEndY)
                    var botY = Math.max(shotWin.rulerStartY, shotWin.rulerEndY)
                    return (botY + height + 16 < parent.height) ? (botY + 10) : Math.max(66, topY - height - 10)
                }
                width: rulerBadgeCol.implicitWidth + 18
                height: rulerBadgeCol.implicitHeight + 12
                radius: 8
                color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.94)
                border.width: 1
                border.color: Theme.accent

                Column {
                    id: rulerBadgeCol
                    anchors.centerIn: parent
                    spacing: 2

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: rulerBadge.metrics.label
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    Text {
                        visible: shotWin.altHeld
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "↗ " + rulerBadge.metrics.diag + " px  ·  (" + rulerBadge.metrics.x1 + ", " + rulerBadge.metrics.y1 + ") → (" + rulerBadge.metrics.x2 + ", " + rulerBadge.metrics.y2 + ")"
                        color: Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: shotWin.copyRulerMeasurement()
                }
            }

            // Компактна підказка внизу екрана для лінійки
            Rectangle {
                visible: !shotWin.rulerActive
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 22
                anchors.horizontalCenter: parent.horizontalCenter
                width: rulerHintTxt.implicitWidth + 24
                height: 30
                radius: 15
                color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.9)
                border.width: 1
                border.color: Theme.glassBorder

                Text {
                    id: rulerHintTxt
                    anchors.centerIn: parent
                    text: I18n.t("shot.ruler_hint")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                }
            }
        }

        // Індикатор виконання OCR
        Rectangle {
            visible: shotWin.mode === "ocr" && shotWin.ocrRunning
            anchors.centerIn: parent
            width: ocrBusyTxt.implicitWidth + 28
            height: 36
            radius: 10
            z: 30
            color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.95)
            border.width: 1
            border.color: Theme.accent

            Text {
                id: ocrBusyTxt
                anchors.centerIn: parent
                text: "󰊄  " + I18n.t("shot.ocr_running")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }

        // ================= 8. Верхня плаваюча капсула режимів =================
        Rectangle {
            id: topModeBar
            anchors.top: parent.top
            anchors.topMargin: 18
            anchors.horizontalCenter: parent.horizontalCenter
            height: 40
            width: modeRow.implicitWidth + 16
            radius: 20
            color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.92)
            border.width: 1
            border.color: Theme.glassBorder
            z: 25

            Row {
                id: modeRow
                anchors.centerIn: parent
                spacing: 4

                Repeater {
                    model: [
                        { key: "region", icon: "󰩭", label: I18n.t("shot.mode_region") },
                        { key: "window", icon: "󰖯", label: I18n.t("shot.mode_window") },
                        { key: "screen", icon: "󰍹", label: I18n.t("shot.mode_screen") },
                        { key: "sep",    icon: "",   label: "" },
                        { key: "picker", icon: "󰈊", label: I18n.t("shot.mode_picker") },
                        { key: "qr",     icon: "󰐲", label: I18n.t("shot.mode_qr") },
                        { key: "ocr",    icon: "󰊄", label: I18n.t("shot.mode_ocr") },
                        { key: "ruler",  icon: "󰑭", label: I18n.t("shot.mode_ruler") }
                    ]

                    delegate: Item {
                        id: mWrap
                        required property var modelData
                        readonly property bool isSep: modelData.key === "sep"
                        readonly property bool active: shotWin.mode === modelData.key
                        height: 30
                        width: isSep ? 9 : (mPillRow.implicitWidth + 18)

                        Rectangle {
                            visible: mWrap.isSep
                            anchors.centerIn: parent
                            width: 1
                            height: 18
                            color: Theme.softBorder
                        }

                        Rectangle {
                            visible: !mWrap.isSep
                            anchors.fill: parent
                            radius: 15
                            color: mWrap.active
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : (mMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")
                            border.width: mWrap.active ? 1 : 0
                            border.color: Theme.accent

                            Row {
                                id: mPillRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: mWrap.modelData.icon
                                    color: mWrap.active ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    text: mWrap.modelData.label
                                    color: mWrap.active ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.weight: mWrap.active ? Font.DemiBold : Font.Normal
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: mMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: shotWin.setMode(mWrap.modelData.key)
                            }
                        }
                    }
                }

                // Кнопка закриття Esc
                Rectangle {
                    width: 28; height: 28; radius: 14
                    anchors.verticalCenter: parent.verticalCenter
                    color: closeBarMa.containsMouse ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.2) : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeBarMa.containsMouse ? Theme.accentRed : Theme.textMuted
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: closeBarMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shotWin.close()
                    }
                }
            }
        }

        // ================= 9. Плаваюча панель інструментів під/над виділенням =================
        Rectangle {
            id: actionBar
            visible: shotWin.hasSelection && shotWin.selW > 12 && shotWin.selH > 12
                && (shotWin.mode === "region" || shotWin.mode === "window" || shotWin.mode === "screen")
            z: 25
            height: 40
            width: Math.min(keyScope.width - 24, toolRow.implicitWidth + 18)
            radius: 14
            color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.94)
            border.width: 1
            border.color: Theme.glassBorder

            x: Math.max(12, Math.min(keyScope.width - width - 12, shotWin.selX + (shotWin.selW - width) * 0.5))
            y: (shotWin.selY + shotWin.selH + 56 < keyScope.height)
                ? (shotWin.selY + shotWin.selH + 10)
                : Math.max(66, shotWin.selY - 50)

            Row {
                id: toolRow
                anchors.centerIn: parent
                spacing: 4

                // Інструменти малювання
                Repeater {
                    model: {
                        var list = [
                            { key: "arrow",     icon: "󰁜", tipKey: "shot.tool_arrow",     hotkey: "" },
                            { key: "rect",      icon: "󰆤", tipKey: "shot.tool_rect",      hotkey: "" },
                            { key: "freehand",  icon: "󰃣", tipKey: "shot.tool_brush",     hotkey: "B" },
                            { key: "highlight", icon: "󰸱", tipKey: "shot.tool_highlight", hotkey: "" },
                            { key: "text",      icon: "󰊄", tipKey: "shot.tool_text",      hotkey: "" },
                            { key: "blur",      icon: "󰂵", tipKey: "shot.tool_blur",      hotkey: "" }
                        ]
                        if (Config.shotEnableRedactTool) {
                            list.push({ key: "pixelate", icon: "󰕰", tipKey: "shot.tool_pixelate", hotkey: "" })
                        }
                        return list
                    }

                    delegate: Rectangle {
                        id: tBtn
                        required property var modelData
                        readonly property bool active: shotWin.activeTool === modelData.key
                        readonly property string tipText: I18n.t(modelData.tipKey) + (modelData.hotkey ? " (" + modelData.hotkey + ")" : "")
                        width: 28; height: 28; radius: 8
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : (tMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")
                        border.width: active ? 1 : 0
                        border.color: Theme.accent

                        Text {
                            anchors.centerIn: parent
                            text: tBtn.modelData.icon
                            color: tBtn.active ? Theme.accent : Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                        }
                        Rectangle {
                            visible: tMa.containsMouse
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.top
                            anchors.bottomMargin: 8
                            width: tTipTxt.implicitWidth + 12
                            height: 22
                            radius: 6
                            color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.96)
                            border.width: 1
                            border.color: Theme.softBorder
                            z: 30
                            Text {
                                id: tTipTxt
                                anchors.centerIn: parent
                                text: tBtn.tipText
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                            }
                        }
                        MouseArea {
                            id: tMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: shotWin.activeTool = tBtn.active ? "" : tBtn.modelData.key
                        }
                    }
                }

                // Товщина лінії (3 пресети)
                Rectangle { width: 1; height: 18; color: Theme.softBorder; anchors.verticalCenter: parent.verticalCenter }

                Repeater {
                    model: shotWin.strokeWidths
                    delegate: Rectangle {
                        id: swBtn
                        required property int modelData
                        readonly property bool active: shotWin.strokeWidth === modelData
                        width: 22; height: 26; radius: 7
                        anchors.verticalCenter: parent.verticalCenter
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                            : (swMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")
                        border.width: active ? 1 : 0
                        border.color: Theme.accent

                        Rectangle {
                            anchors.centerIn: parent
                            width: Math.min(12, swBtn.modelData * 2 + 2)
                            height: width
                            radius: width / 2
                            color: swBtn.active ? Theme.accent : Theme.textSub
                        }
                        MouseArea {
                            id: swMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: shotWin.strokeWidth = swBtn.modelData
                        }
                    }
                }

                // Кольори
                Rectangle { width: 1; height: 18; color: Theme.softBorder; anchors.verticalCenter: parent.verticalCenter }

                Repeater {
                    model: shotWin.paletteColors
                    delegate: Rectangle {
                        id: cDot
                        required property string modelData
                        readonly property bool active: shotWin.activeColor.toLowerCase() === modelData.toLowerCase()
                        width: 16; height: 16; radius: 8
                        anchors.verticalCenter: parent.verticalCenter
                        color: modelData
                        border.width: active ? 2 : 1
                        border.color: active ? Theme.text : Theme.softBorder

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: shotWin.activeColor = cDot.modelData
                        }
                    }
                }

                // Undo / Clear
                Rectangle {
                    width: 26; height: 28; radius: 8
                    opacity: (shotWin.annotations.length > 0 || shotWin.textItems.length > 0) ? 1.0 : 0.35
                    color: undoMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent"
                    Text { anchors.centerIn: parent; text: "󰕌"; color: Theme.textSub; font.family: Theme.fontMono; font.pixelSize: 13 }
                    MouseArea {
                        id: undoMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shotWin.undoAnnotation()
                    }
                }

                Rectangle {
                    width: 26; height: 28; radius: 8
                    opacity: (shotWin.annotations.length > 0 || shotWin.textItems.length > 0) ? 1.0 : 0.35
                    color: clearMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent"
                    Text { anchors.centerIn: parent; text: "󰃢"; color: Theme.textSub; font.family: Theme.fontMono; font.pixelSize: 13 }
                    MouseArea {
                        id: clearMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shotWin.clearAnnotations()
                    }
                }

                Rectangle { width: 1; height: 18; color: Theme.softBorder; anchors.verticalCenter: parent.verticalCenter }

                // Кнопки дій: Копіювати / Зберегти / Закріпити / QR
                Rectangle {
                    height: 28; width: cpActTxt.implicitWidth + 16; radius: 8
                    color: cpActMa.containsMouse ? Theme.accentHover : Theme.accent
                    Text {
                        id: cpActTxt
                        anchors.centerIn: parent
                        text: I18n.t("shot.action_copy")
                        color: Theme.textDark
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: cpActMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shotWin.performExport("copy")
                    }
                }

                Rectangle {
                    height: 28; width: svActTxt.implicitWidth + 14; radius: 8
                    color: svActMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.12) : "transparent"
                    border.width: 1; border.color: Theme.softBorder
                    Text {
                        id: svActTxt
                        anchors.centerIn: parent
                        text: I18n.t("shot.action_save")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: svActMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shotWin.performExport("save")
                    }
                }

                Rectangle {
                    height: 28; width: pinActTxt.implicitWidth + 14; radius: 8
                    color: pinActMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.12) : "transparent"
                    border.width: 1; border.color: Theme.softBorder
                    Text {
                        id: pinActTxt
                        anchors.centerIn: parent
                        text: I18n.t("shot.action_pin")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: pinActMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shotWin.performExport("pin")
                    }
                }

                Rectangle {
                    height: 28; width: 28; radius: 8
                    color: qrActMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.12) : "transparent"
                    border.width: 1; border.color: Theme.softBorder
                    Text { anchors.centerIn: parent; text: "󰐲"; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: 13 }
                    MouseArea {
                        id: qrActMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shotWin.scanSelectionQr()
                    }
                }
            }
        }

        // ================= 10. 8× Піксельна лупа (Піпетка або Shift) =================
        Item {
            id: magnifier
            visible: (shotWin.mode === "picker" || shotWin.shiftHeld) && shotWin.pixelGrid.length > 0
            z: 35
            width: 120
            height: 152
            x: (shotWin.cursorX + 145 < keyScope.width) ? (shotWin.cursorX + 20) : (shotWin.cursorX - 140)
            y: (shotWin.cursorY + 170 < keyScope.height) ? (shotWin.cursorY + 20) : (shotWin.cursorY - 165)

            Rectangle {
                id: loupeCircle
                anchors.horizontalCenter: parent.horizontalCenter
                width: 110
                height: 110
                radius: 55
                color: Theme.bgSurface
                border.width: 2
                border.color: Theme.accent
                clip: true

                Grid {
                    anchors.centerIn: parent
                    columns: shotWin.pixelGridSize
                    rows: shotWin.pixelGridSize

                    Repeater {
                        model: shotWin.pixelGrid
                        delegate: Rectangle {
                            required property string modelData
                            width: 10
                            height: 10
                            color: modelData
                        }
                    }
                }

                // Центральне перехрестя
                Rectangle {
                    anchors.centerIn: parent
                    width: 12
                    height: 12
                    color: "transparent"
                    border.width: 1.5
                    border.color: Theme.text
                }
            }

            // Капсула значення кольору під лупою
            Rectangle {
                anchors.top: loupeCircle.bottom
                anchors.topMargin: 6
                anchors.horizontalCenter: parent.horizontalCenter
                height: 26
                width: colorPillRow.implicitWidth + 14
                radius: 13
                color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.94)
                border.width: 1
                border.color: Theme.glassBorder

                Row {
                    id: colorPillRow
                    anchors.centerIn: parent
                    spacing: 6

                    Rectangle {
                        width: 12; height: 12; radius: 6
                        color: shotWin.pixelHex
                        border.width: 1
                        border.color: Theme.glassBorder
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: shotWin.formattedColor
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }
        }

        // ================= 11. Результати QR-сканера =================
        Repeater {
            model: shotWin.qrMatches
            delegate: Rectangle {
                required property var modelData
                readonly property real minX: modelData.bounds && modelData.bounds.length > 0
                    ? Math.min(modelData.bounds[0].x, modelData.bounds[1].x, modelData.bounds[2].x, modelData.bounds[3].x) : 0
                readonly property real minY: modelData.bounds && modelData.bounds.length > 0
                    ? Math.min(modelData.bounds[0].y, modelData.bounds[1].y, modelData.bounds[2].y, modelData.bounds[3].y) : 0
                readonly property real maxX: modelData.bounds && modelData.bounds.length > 0
                    ? Math.max(modelData.bounds[0].x, modelData.bounds[1].x, modelData.bounds[2].x, modelData.bounds[3].x) : 0
                readonly property real maxY: modelData.bounds && modelData.bounds.length > 0
                    ? Math.max(modelData.bounds[0].y, modelData.bounds[1].y, modelData.bounds[2].y, modelData.bounds[3].y) : 0

                visible: maxX > minX && maxY > minY
                x: minX - 4
                y: minY - 4
                width: (maxX - minX) + 8
                height: (maxY - minY) + 8
                radius: 6
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                border.width: 2
                border.color: Theme.accent
                z: 18
            }
        }

        // Картка результатів QR або «QR-код не знайдено»
        Rectangle {
            visible: shotWin.qrSearched && (shotWin.mode === "qr" || shotWin.qrMatches.length > 0)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 28
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(540, Math.max(260, qrCardCol.implicitWidth + 28))
            height: qrCardCol.implicitHeight + 22
            radius: Theme.radiusMd
            color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.95)
            border.width: 1
            border.color: Theme.glassBorder
            z: 28

            ColumnLayout {
                id: qrCardCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8

                Text {
                    visible: shotWin.qrMatches.length === 0
                    text: I18n.t("shot.qr_not_found")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 12
                    Layout.alignment: Qt.AlignHCenter
                }

                Repeater {
                    model: shotWin.qrMatches
                    delegate: RowLayout {
                        id: qrRow
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: qrRow.modelData.kind === "url" ? "󰖟" : (qrRow.modelData.kind === "wifi" ? "󰤨" : "󰐲")
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 15
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String(qrRow.modelData.payload || "")
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            height: 26; width: qrCpTxt.implicitWidth + 14; radius: 6
                            color: qrCpMa.containsMouse ? Theme.accentHover : Theme.accent
                            Text {
                                id: qrCpTxt
                                anchors.centerIn: parent
                                text: I18n.t("shot.action_copy")
                                color: Theme.textDark
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            MouseArea {
                                id: qrCpMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    var p = String(qrRow.modelData.payload || "")
                                    ClipboardService.setText(p)
                                    shotWin.close()
                                    shotWin.qrCopied(p)
                                }
                            }
                        }

                        Rectangle {
                            visible: qrRow.modelData.kind === "url"
                            height: 26; width: qrOpenTxt.implicitWidth + 14; radius: 6
                            color: qrOpenMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.12) : "transparent"
                            border.width: 1; border.color: Theme.softBorder
                            Text {
                                id: qrOpenTxt
                                anchors.centerIn: parent
                                text: I18n.t("shot.qr_open")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                            }
                            MouseArea {
                                id: qrOpenMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    var url = String(qrRow.modelData.payload || "")
                                    shotWin.close()
                                    Quickshell.execDetached(["xdg-open", url])
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
