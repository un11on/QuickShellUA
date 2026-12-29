import QtQuick
import "QrCodeFallback.js" as QrFallback

// QrCodeView — declarative QR renderer.
// Uses native QsuaFast.FastQrCode (single QSGGeometryNode, 1 draw call, 0 timers)
// when the plugin is present, and falls back to a pure-JS Canvas renderer.
Item {
    id: root

    property string text: ""
    property color foregroundColor: "#000000"
    property color backgroundColor: "#ffffff"
    property real moduleRadius: 0.18
    property int quietZone: 2
    property int errorCorrection: 1 // 0=L, 1=M, 2=Q, 3=H

    readonly property bool valid: _fastItem ? (_fastItem["valid"] === true) : _fallbackValid
    readonly property bool usingFastBackend: _fastItem !== null
    property Item _fastItem: null
    property bool _fallbackValid: false
    property var _fallbackMatrix: null

    implicitWidth: 200
    implicitHeight: 200

    function _tryLoadFast() {
        if (root._fastItem !== null)
            return
        try {
            const obj = Qt.createQmlObject(
                'import QtQuick\nimport QsuaFast 1.0\nFastQrCode { anchors.fill: parent }',
                fastHost,
                "FastQrCodeDynamic"
            )
            if (obj)
                root._fastItem = obj
        } catch (e) {
            root._fastItem = null
        }
        if (root._fastItem === null)
            root._encodeFallback()
    }

    function _encodeFallback() {
        if (root._fastItem !== null) {
            root._fallbackValid = false
            root._fallbackMatrix = null
            return
        }
        let matrix = null
        try {
            matrix = QrFallback.encode(root.text, root.errorCorrection)
        } catch (e) {
            matrix = null
        }
        root._fallbackMatrix = matrix
        root._fallbackValid = matrix !== null
        if (canvas.visible)
            canvas.requestPaint()
    }

    function _requestFallbackPaint() {
        if (root._fastItem === null && canvas.visible)
            canvas.requestPaint()
    }

    Component.onCompleted: _tryLoadFast()

    Component.onDestruction: {
        if (root._fastItem !== null) {
            root._fastItem.destroy()
            root._fastItem = null
        }
    }

    onTextChanged: _encodeFallback()
    onErrorCorrectionChanged: _encodeFallback()
    onForegroundColorChanged: _requestFallbackPaint()
    onBackgroundColorChanged: _requestFallbackPaint()
    onModuleRadiusChanged: _requestFallbackPaint()
    onQuietZoneChanged: _requestFallbackPaint()
    onVisibleChanged: _requestFallbackPaint()

    Item {
        id: fastHost
        anchors.fill: parent
        visible: root.usingFastBackend
    }

    Binding { target: root._fastItem; property: "text"; value: root.text; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "foregroundColor"; value: root.foregroundColor; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "backgroundColor"; value: root.backgroundColor; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "moduleRadius"; value: root.moduleRadius; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "quietZone"; value: root.quietZone; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "errorCorrection"; value: root.errorCorrection; when: root.usingFastBackend }

    Canvas {
        id: canvas
        anchors.fill: parent
        visible: root._fastItem === null
        antialiasing: true
        onWidthChanged: root._requestFallbackPaint()
        onHeightChanged: root._requestFallbackPaint()

        function _css(c) {
            return "rgba(" + Math.round(c.r * 255) + ","
                + Math.round(c.g * 255) + ","
                + Math.round(c.b * 255) + "," + c.a.toFixed(3) + ")"
        }

        onPaint: {
            var ctx = getContext("2d")
            var w = width
            var h = height
            ctx.clearRect(0, 0, w, h)
            if (w <= 0 || h <= 0)
                return

            ctx.fillStyle = _css(root.backgroundColor)
            ctx.fillRect(0, 0, w, h)

            var matrix = root._fallbackMatrix
            if (!matrix)
                return

            var q = root.quietZone
            var total = matrix.size + q * 2
            var side = Math.min(w, h)
            var cell = side / total
            var baseX = (w - side) / 2 + q * cell
            var baseY = (h - side) / 2 + q * cell
            var rad = Math.max(0, Math.min(0.45, root.moduleRadius)) * cell
            var modules = matrix.modules
            var n = matrix.size

            ctx.fillStyle = _css(root.foregroundColor)
            for (let y = 0; y < n; ++y) {
                for (let x = 0; x < n; ++x) {
                    if (!modules[y * n + x])
                        continue
                    const x0 = baseX + x * cell
                    const y0 = baseY + y * cell
                    if (rad > 0.05) {
                        ctx.beginPath()
                        ctx.moveTo(x0 + rad, y0)
                        ctx.lineTo(x0 + cell - rad, y0)
                        ctx.quadraticCurveTo(x0 + cell, y0, x0 + cell, y0 + rad)
                        ctx.lineTo(x0 + cell, y0 + cell - rad)
                        ctx.quadraticCurveTo(x0 + cell, y0 + cell, x0 + cell - rad, y0 + cell)
                        ctx.lineTo(x0 + rad, y0 + cell)
                        ctx.quadraticCurveTo(x0, y0 + cell, x0, y0 + cell - rad)
                        ctx.lineTo(x0, y0 + rad)
                        ctx.quadraticCurveTo(x0, y0, x0 + rad, y0)
                        ctx.closePath()
                        ctx.fill()
                    } else {
                        ctx.fillRect(x0, y0, cell, cell)
                    }
                }
            }
        }
    }
}
