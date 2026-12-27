import QtQuick
import ".."

// Compact 60-point history chart. Paints only when data/geometry changes; no
// timers and no continuous animations inside.
Item {
    id: root

    property var values: []
    property real maxValue: 1.0
    property bool autoScale: false
    property real minMax: 1.0
    property color lineColor: Theme.accent
    property color fillColor: Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0.14)
    property bool available: true
    property string emptyText: I18n.t("audiocontrolpopup.unavailable")

    implicitHeight: 64

    function _schedulePaint() {
        if (root.visible && canvas.visible)
            canvas.requestPaint()
    }

    onVisibleChanged: if (visible) canvas.requestPaint()
    onValuesChanged: _schedulePaint()
    onMaxValueChanged: _schedulePaint()
    onLineColorChanged: _schedulePaint()
    onFillColorChanged: _schedulePaint()
    onAvailableChanged: _schedulePaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        antialiasing: true
        onWidthChanged: if (root.visible) requestPaint()
        onHeightChanged: if (root.visible) requestPaint()

        onPaint: {
            var ctx = getContext("2d")
            var w = width
            var h = height
            ctx.clearRect(0, 0, w, h)
            if (!root.available || w <= 4 || h <= 4)
                return

            var vals = root.values || []
            var n = vals.length
            if (n === 0)
                return

            var top = root.maxValue
            if (root.autoScale) {
                let m = 0
                for (let i = 0; i < n; ++i) {
                    let v0 = Number(vals[i])
                    if (v0 > m) m = v0
                }
                top = Math.max(root.minMax, m * 1.12)
            }
            if (!(top > 0))
                top = 1

            var padY = 4
            var drawH = h - padY * 2

            // Subtle horizontal guides.
            ctx.lineWidth = 1
            ctx.strokeStyle = "rgba(255,255,255,0.06)"
            for (let g = 1; g <= 2; ++g) {
                let gy = padY + drawH * g / 3
                ctx.beginPath()
                ctx.moveTo(0, gy)
                ctx.lineTo(w, gy)
                ctx.stroke()
            }

            var stepX = n > 1 ? w / (n - 1) : 0
            var hasPoint = false
            var seg = []

            function flushSeg() {
                if (seg.length === 0)
                    return
                if (seg.length > 1) {
                    ctx.beginPath()
                    ctx.moveTo(seg[0].x, seg[0].y)
                    for (let k = 1; k < seg.length; ++k)
                        ctx.lineTo(seg[k].x, seg[k].y)
                    ctx.lineTo(seg[seg.length - 1].x, h)
                    ctx.lineTo(seg[0].x, h)
                    ctx.closePath()
                    ctx.fillStyle = root.fillColor
                    ctx.fill()

                    ctx.beginPath()
                    ctx.moveTo(seg[0].x, seg[0].y)
                    for (let j = 1; j < seg.length; ++j)
                        ctx.lineTo(seg[j].x, seg[j].y)
                    ctx.lineWidth = 1.6
                    ctx.strokeStyle = root.lineColor
                    ctx.lineJoin = "round"
                    ctx.lineCap = "round"
                    ctx.stroke()
                } else {
                    ctx.beginPath()
                    ctx.arc(seg[0].x, seg[0].y, 1.8, 0, Math.PI * 2)
                    ctx.fillStyle = root.lineColor
                    ctx.fill()
                }
                seg = []
            }

            for (let p = 0; p < n; ++p) {
                let v = Number(vals[p])
                if (!isFinite(v) || v < 0) {
                    flushSeg()
                    continue
                }
                let frac = Math.max(0, Math.min(1, v / top))
                let px = n > 1 ? p * stepX : w / 2
                let py = padY + drawH * (1 - frac)
                seg.push({ x: px, y: py })
                hasPoint = true
            }
            flushSeg()

            if (hasPoint) {
                // Last point marker.
                let last = -1
                for (let q = n - 1; q >= 0; --q) {
                    let lv = Number(vals[q])
                    if (isFinite(lv) && lv >= 0) { last = q; break }
                }
                if (last >= 0) {
                    let lf = Math.max(0, Math.min(1, Number(vals[last]) / top))
                    let lx = n > 1 ? last * stepX : w / 2
                    let ly = padY + drawH * (1 - lf)
                    ctx.beginPath()
                    ctx.arc(lx, ly, 2.4, 0, Math.PI * 2)
                    ctx.fillStyle = root.lineColor
                    ctx.fill()
                }
            }
        }
    }

    Text {
        anchors.centerIn: parent
        visible: !root.available
        text: root.emptyText
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.weight: Theme.fontWeightRegular
        font.pixelSize: 11
    }
}
