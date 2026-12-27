import QtQuick
import QtQuick.Layouts
import ".."

// Reusable interactive history chart for Hardware Managers (CPU / GPU).
// Supports multiple series, hover inspection, gap values (< 0) and a period
// window (last N samples of the bounded 300-sample buffers in SystemMonitor).
Rectangle {
    id: root

    property string title: ""
    property string subtitle: ""
    property string valueText: ""
    property var series: []
    property bool autoScale: false
    property real maxValue: 100
    property real minMax: 1
    property int period: 60
    property bool available: true
    property string unavailableText: I18n.t("audiocontrolpopup.unavailable")
    property real thresholdValue: -1
    property string thresholdLabel: ""
    property var formatter: null
    property color accent: Theme.accent

    property real hoverX: -1
    property int hoverIndex: -1

    readonly property int padLeft: 38
    readonly property int padRight: 8
    readonly property int padY: 7

    function rgba(c, a) {
        return "rgba(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + ","
                + Math.round(c.b * 255) + "," + a + ")"
    }

    function formatValue(v) {
        if (v === null || v === undefined || !isFinite(Number(v)))
            return "—"
        if (typeof root.formatter === "function")
            return root.formatter(Number(v))
        return Math.round(Number(v)) + (root.subtitle ? "" : "")
    }

    function sampleCount() {
        var list = root.series || []
        var n = 0
        for (var i = 0; i < list.length; ++i) {
            var vals = list[i] && list[i].values ? list[i].values : []
            if (vals.length > n)
                n = vals.length
        }
        return Math.min(root.period, n)
    }

    function seriesValueAt(si, idx) {
        var list = root.series || []
        var s = list[si]
        if (!s || !s.values)
            return -1
        var n = Math.min(root.period, s.values.length)
        var start = s.values.length - n
        if (idx < 0 || idx >= n)
            return -1
        var v = Number(s.values[start + idx])
        if (!isFinite(v) || v < 0)
            return -1
        return v
    }

    function hasAnyValue(si) {
        var n = root.sampleCount()
        var list = root.series || []
        if (si === undefined) {
            for (var s = 0; s < list.length; ++s) {
                for (var i = 0; i < n; ++i) {
                    if (root.seriesValueAt(s, i) >= 0)
                        return true
                }
            }
            return false
        }
        for (var j = 0; j < n; ++j) {
            if (root.seriesValueAt(si, j) >= 0)
                return true
        }
        return false
    }

    implicitHeight: 158
    radius: Theme.radiusLg
    color: Theme.glassCard
    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
    border.width: 1

    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: root.radius
        anchors.rightMargin: root.radius
        height: 1
        color: Qt.rgba(1, 1, 1, Theme.isLightTheme ? 0.35 : 0.07)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 12
        anchors.topMargin: 10
        anchors.bottomMargin: 10
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                implicitWidth: 8
                implicitHeight: 8
                radius: 4
                color: root.accent
                opacity: root.available ? 1 : 0.35
            }
            Text {
                text: root.title
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
            Text {
                visible: root.subtitle.length > 0
                Layout.fillWidth: true
                text: root.subtitle
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
                elide: Text.ElideRight
            }
            Item { Layout.fillWidth: true; visible: root.subtitle.length === 0 }
            Text {
                text: root.valueText
                color: root.available ? Theme.text : Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 12
                font.bold: true
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            visible: (root.series || []).length > 0 && root.available

            Repeater {
                model: root.series || []
                delegate: RowLayout {
                    required property var modelData
                    spacing: 4
                    Rectangle {
                        implicitWidth: 7
                        implicitHeight: 7
                        radius: 3.5
                        color: modelData.color || Theme.accent
                    }
                    Text {
                        text: modelData.name || ""
                        color: Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                }
            }
            Item { Layout.fillWidth: true }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 64
            clip: true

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
                    if (!root.available || w <= 10 || h <= 10)
                        return
                    var list = root.series || []
                    var n = root.sampleCount()
                    if (n <= 0 || list.length === 0)
                        return

                    var top = root.maxValue
                    if (root.autoScale) {
                        var m = 0
                        for (var si = 0; si < list.length; ++si) {
                            for (var j = 0; j < n; ++j) {
                                var v = root.seriesValueAt(si, j)
                                if (v > m) m = v
                            }
                        }
                        top = Math.max(root.minMax, m * 1.12)
                    }
                    if (root.thresholdValue > 0 && root.thresholdValue > top)
                        top = root.thresholdValue * 1.08
                    if (!(top > 0))
                        top = 1

                    var x0 = root.padLeft
                    var plotW = Math.max(1, w - root.padLeft - root.padRight)
                    var y0 = root.padY
                    var plotH = Math.max(1, h - root.padY * 2)

                    ctx.font = "9px sans-serif"
                    ctx.textBaseline = "middle"
                    ctx.lineWidth = 1
                    for (var g = 0; g <= 2; ++g) {
                        var gy = y0 + plotH * g / 2
                        ctx.strokeStyle = root.rgba(Theme.textMuted, 0.18)
                        ctx.beginPath()
                        ctx.moveTo(x0, gy)
                        ctx.lineTo(x0 + plotW, gy)
                        ctx.stroke()
                        var labelVal = top * (1 - g / 2)
                        ctx.fillStyle = root.rgba(Theme.textMuted, 0.9)
                        ctx.textAlign = "right"
                        ctx.fillText(root.formatValue(labelVal), x0 - 5, gy)
                    }

                    if (root.thresholdValue > 0) {
                        var ty = y0 + plotH * (1 - Math.max(0, Math.min(1, root.thresholdValue / top)))
                        ctx.save()
                        ctx.setLineDash([4, 4])
                        ctx.strokeStyle = root.rgba(Theme.accentRed, 0.6)
                        ctx.beginPath()
                        ctx.moveTo(x0, ty)
                        ctx.lineTo(x0 + plotW, ty)
                        ctx.stroke()
                        ctx.restore()
                    }

                    var stepX = n > 1 ? plotW / (n - 1) : 0
                    for (var s = 0; s < list.length; ++s) {
                        var sr = list[s]
                        var color = sr.color || Theme.accent
                        var seg = []
                        var flush = function() {
                            if (seg.length === 0)
                                return
                            if (seg.length > 1 && (s === 0 || !(sr.fill === false))) {
                                ctx.beginPath()
                                ctx.moveTo(seg[0].x, seg[0].y)
                                for (var k = 1; k < seg.length; ++k)
                                    ctx.lineTo(seg[k].x, seg[k].y)
                                ctx.lineTo(seg[seg.length - 1].x, y0 + plotH)
                                ctx.lineTo(seg[0].x, y0 + plotH)
                                ctx.closePath()
                                ctx.fillStyle = root.rgba(color, s === 0 ? 0.12 : 0.06)
                                ctx.fill()
                            }
                            if (seg.length > 1) {
                                ctx.beginPath()
                                ctx.moveTo(seg[0].x, seg[0].y)
                                for (var q = 1; q < seg.length; ++q)
                                    ctx.lineTo(seg[q].x, seg[q].y)
                                ctx.lineWidth = s === 0 ? 1.9 : 1.5
                                ctx.strokeStyle = root.rgba(color, 1)
                                ctx.lineJoin = "round"
                                ctx.lineCap = "round"
                                ctx.stroke()
                            } else if (seg.length === 1) {
                                ctx.beginPath()
                                ctx.arc(seg[0].x, seg[0].y, 1.7, 0, Math.PI * 2)
                                ctx.fillStyle = root.rgba(color, 1)
                                ctx.fill()
                            }
                            seg = []
                        }
                        for (var p = 0; p < n; ++p) {
                            var val = root.seriesValueAt(s, p)
                            if (val < 0) {
                                flush()
                                continue
                            }
                            var frac = Math.max(0, Math.min(1, val / top))
                            var px = n > 1 ? x0 + p * stepX : x0 + plotW / 2
                            var py = y0 + plotH * (1 - frac)
                            seg.push({ x: px, y: py })
                        }
                        flush()

                        if (root.hoverIndex >= 0 && root.hoverIndex < n) {
                            var hv = root.seriesValueAt(s, root.hoverIndex)
                            if (hv >= 0) {
                                var hx = n > 1 ? x0 + root.hoverIndex * stepX : x0 + plotW / 2
                                var hy = y0 + plotH * (1 - Math.max(0, Math.min(1, hv / top)))
                                ctx.beginPath()
                                ctx.arc(hx, hy, 3, 0, Math.PI * 2)
                                ctx.fillStyle = root.rgba(color, 1)
                                ctx.fill()
                            }
                        }
                    }

                    if (root.hoverIndex >= 0 && root.hoverIndex < n) {
                        var cx = n > 1 ? x0 + root.hoverIndex * stepX : x0 + plotW / 2
                        ctx.strokeStyle = root.rgba(Theme.text, 0.42)
                        ctx.lineWidth = 1
                        ctx.beginPath()
                        ctx.moveTo(cx, y0)
                        ctx.lineTo(cx, y0 + plotH)
                        ctx.stroke()
                    }
                }
            }

            RowLayout {
                anchors.centerIn: parent
                spacing: 8
                visible: root.available && (root.series || []).length > 0
                        && !root.hasAnyValue()
                Text {
                    text: I18n.t("system.hardwarechart.waiting_for_data")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                }
            }

            Text {
                anchors.centerIn: parent
                visible: !root.available
                text: root.unavailableText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
            }

            MouseArea {
                id: hoverArea
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton

                onPositionChanged: function(mouse) {
                    if (!root.available || root.sampleCount() <= 0) {
                        root.hoverIndex = -1
                        root.hoverX = -1
                        return
                    }
                    var w = width
                    var plotW = Math.max(1, w - root.padLeft - root.padRight)
                    var rel = Math.max(0, Math.min(1, (mouse.x - root.padLeft) / plotW))
                    var n = root.sampleCount()
                    var idx = n > 1 ? Math.round(rel * (n - 1)) : 0
                    root.hoverIndex = Math.max(0, Math.min(n - 1, idx))
                    root.hoverX = mouse.x
                }
                onExited: {
                    root.hoverX = -1
                    root.hoverIndex = -1
                }
            }

            Rectangle {
                id: tooltip
                visible: root.hoverIndex >= 0 && root.available && root.sampleCount() > 0
                z: 10
                width: tipCol.implicitWidth + 16
                height: tipCol.implicitHeight + 10
                radius: Theme.radiusSm
                color: Theme.glassPopupSolid
                border.color: Theme.glassBorderHover
                border.width: 1
                x: Math.max(4, Math.min(parent.width - width - 4,
                       root.hoverX < parent.width * 0.62 ? root.hoverX + 12 : root.hoverX - width - 12))
                y: 2

                ColumnLayout {
                    id: tipCol
                    anchors.centerIn: parent
                    spacing: 2
                    Repeater {
                        model: root.series || []
                        delegate: RowLayout {
                            required property var modelData
                            required property int index
                            spacing: 6
                            Rectangle {
                                implicitWidth: 6
                                implicitHeight: 6
                                radius: 3
                                color: modelData.color || Theme.accent
                            }
                            Text {
                                text: modelData.name || ""
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 9
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: {
                                    var v = root.seriesValueAt(index, root.hoverIndex)
                                    return v >= 0 ? root.formatValue(v) : "—"
                                }
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                    }
                }
            }
        }
    }

    function _schedulePaint() {
        if (root.visible && canvas.visible)
            canvas.requestPaint()
    }

    onVisibleChanged: if (visible) canvas.requestPaint()
    onSeriesChanged: _schedulePaint()
    onPeriodChanged: {
        hoverIndex = -1
        hoverX = -1
        _schedulePaint()
    }
    onMaxValueChanged: _schedulePaint()
    onMinMaxChanged: _schedulePaint()
    onAutoScaleChanged: _schedulePaint()
    onThresholdValueChanged: _schedulePaint()
    onAvailableChanged: _schedulePaint()
    onFormatterChanged: _schedulePaint()
    onHoverIndexChanged: _schedulePaint()
}
