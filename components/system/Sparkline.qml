import QtQuick
import ".."

// Compact 60-point history chart. Uses native QsuaFast.FastSparkline (1 draw call,
// Catmull-Rom smoothing, interactive hover readout) when available, with automatic
// fallback to Canvas. Zero timers and 0% idle CPU/GPU between data updates.
Item {
    id: root

    property var values: []
    property real maxValue: 1.0
    property bool autoScale: false
    property real minMax: 1.0
    property color lineColor: Theme.accent
    property color fillColor: Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0.14)
    property bool available: true
    property bool interactive: true
    property string unit: ""
    property string emptyText: I18n.t("audiocontrolpopup.unavailable")

    property Item _fastItem: null
    readonly property bool usingFastBackend: _fastItem !== null
    readonly property bool hovered: _fastItem ? (_fastItem.hovered === true) : false
    readonly property real hoverValue: _fastItem ? Number(_fastItem.hoverValue || 0) : 0
    readonly property real hoverX: _fastItem ? Number(_fastItem.hoverX || 0) : 0

    implicitHeight: 64

    function _tryLoadFastSparkline() {
        if (root._fastItem !== null)
            return
        try {
            var obj = Qt.createQmlObject(
                'import QtQuick\nimport QsuaFast 1.0\nFastSparkline { anchors.fill: parent }',
                fastHost,
                "FastSparklineDynamic"
            )
            if (obj)
                root._fastItem = obj
        } catch (e) {
            root._fastItem = null
        }
    }

    function _formatHoverValue(v) {
        if (!isFinite(v))
            return "—"
        if (root.unit !== "") {
            if (root.unit === "%" && !root.autoScale && root.maxValue <= 1.01)
                return Math.round(v * 100) + "%"
            return (v >= 100 ? Math.round(v) : v.toFixed(1)) + " " + root.unit
        }
        if (!root.autoScale && root.maxValue <= 1.01)
            return Math.round(v * 100) + "%"
        if (v >= 1000)
            return Math.round(v).toString()
        if (v >= 10)
            return v.toFixed(1)
        return v.toFixed(2)
    }

    function _schedulePaint() {
        if (!root.usingFastBackend && root.visible && canvas.visible)
            canvas.requestPaint()
    }

    Component.onCompleted: _tryLoadFastSparkline()
    Component.onDestruction: {
        if (root._fastItem !== null) {
            root._fastItem.destroy()
            root._fastItem = null
        }
    }

    onVisibleChanged: if (!root.usingFastBackend && visible) canvas.requestPaint()
    onValuesChanged: _schedulePaint()
    onMaxValueChanged: _schedulePaint()
    onLineColorChanged: _schedulePaint()
    onFillColorChanged: _schedulePaint()
    onAvailableChanged: _schedulePaint()

    // Native C++ Scene Graph sparkline
    Item {
        id: fastHost
        anchors.fill: parent
        visible: root.usingFastBackend && root.available
    }

    Binding { target: root._fastItem; property: "values"; value: Array.isArray(root.values) ? root.values : []; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "capacity"; value: Math.max(2, Array.isArray(root.values) ? root.values.length : 60); when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "minValue"; value: 0.0; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "maxValue"; value: root.autoScale ? root.minMax : root.maxValue; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "autoScale"; value: root.autoScale; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "lineColor"; value: root.lineColor; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "fillTopColor"; value: Qt.rgba(root.lineColor.r, root.lineColor.g, root.lineColor.b, 0.30); when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "fillBottomColor"; value: Qt.rgba(root.lineColor.r, root.lineColor.g, root.lineColor.b, 0.02); when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "lineWidth"; value: 1.8; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "smooth"; value: true; when: root.usingFastBackend }
    Binding { target: root._fastItem; property: "interactive"; value: root.interactive; when: root.usingFastBackend }

    // Floating hover readout pill (shown only while hovering)
    Rectangle {
        id: hoverPill
        visible: root.usingFastBackend && root.available && root.interactive && root.hovered
        z: 10
        y: 2
        x: Math.max(2, Math.min(root.width - width - 2, root.hoverX - width * 0.5))
        width: hoverLabel.implicitWidth + 10
        height: 18
        radius: 6
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Qt.rgba(root.lineColor.r, root.lineColor.g, root.lineColor.b, 0.6)

        Text {
            id: hoverLabel
            anchors.centerIn: parent
            text: root._formatHoverValue(root.hoverValue)
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: 10
            font.weight: Font.DemiBold
        }
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        visible: !root.usingFastBackend && root.available
        antialiasing: true
        onWidthChanged: if (!root.usingFastBackend && root.visible) requestPaint()
        onHeightChanged: if (!root.usingFastBackend && root.visible) requestPaint()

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
