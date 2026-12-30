import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "."

// ============================================================================
// RadialPieMenu — compact cursor-centered radial action ring (0.0% idle CPU).
// Loaded lazily via IdleLazyLoader in shell.qml (`loaded: false` when closed).
// Automatically lays out N sectors (360 / N deg, default 3 x 120 deg).
// ============================================================================
ShellOverlayWindow {
    id: pieRoot

    overlayOpen: pieRoot.shown && !pieRoot.closing
    exclusiveFocus: true
    focusTarget: keySink
    onRequestClose: pieRoot.close()

    signal actionSelected(var item)

    property bool shown: false
    property bool closing: false
    property bool holdMode: false
    property bool recordingActive: false

    property real centerX: 960
    property real centerY: 540
    property int hoveredIndex: -1

    readonly property var actions: {
        var list = Config.pieMenuActions
        return (Array.isArray(list) && list.length > 0) ? list : []
    }
    readonly property int sectorCount: Math.max(1, actions.length)
    readonly property real outerRadius: Math.max(76, Math.min(180, Config.pieMenuRadius))
    readonly property real innerRadius: Math.max(24, Math.min(outerRadius - 36, Math.max(Config.pieMenuDeadZone, 34)))
    readonly property real deadZoneRadius: Math.max(14, Math.min(innerRadius, Config.pieMenuDeadZone))
    readonly property real ringDiameter: outerRadius * 2 + 24

    readonly property var hoveredItem: (hoveredIndex >= 0 && hoveredIndex < actions.length)
        ? actions[hoveredIndex] : null

    function _labelFor(item) {
        if (!item) return ""
        if (item.id === "record" && pieRoot.recordingActive)
            return I18n.t("piemenu.stop_recording")
        if (item.labelKey && String(item.labelKey).length > 0)
            return I18n.t(String(item.labelKey))
        return String(item.label || item.id || "")
    }

    function _resolveActiveScreen() {
        var focused = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name || "") : ""
        if (focused !== "") {
            for (var i = 0; i < Quickshell.screens.length; ++i) {
                if (Quickshell.screens[i] && Quickshell.screens[i].name === focused)
                    return Quickshell.screens[i]
            }
        }
        return PanelController.panelScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
    }

    function _clampCenter(lx, ly) {
        var sw = (pieRoot.screen && pieRoot.screen.width > 0) ? pieRoot.screen.width : 1920
        var sh = (pieRoot.screen && pieRoot.screen.height > 0) ? pieRoot.screen.height : 1080
        var pad = pieRoot.outerRadius + 16
        pieRoot.centerX = Math.max(pad, Math.min(sw - pad, lx))
        pieRoot.centerY = Math.max(pad, Math.min(sh - pad, ly))
    }

    function _openAt(lx, ly) {
        pieRoot._clampCenter(lx, ly)
        pieRoot.hoveredIndex = -1
        pieRoot.closing = false
        pieRoot.shown = true
        ringCanvas.requestPaint()
        Qt.callLater(function() {
            if (pieRoot.shown && !pieRoot.closing)
                keySink.forceActiveFocus()
        })
    }

    function open(asHold) {
        closeTimer.stop()
        pieRoot.holdMode = (asHold === true)
        var scr = pieRoot._resolveActiveScreen()
        if (scr) pieRoot.screen = scr
        var fallbackX = (scr && scr.width > 0) ? (scr.width / 2) : 960
        var fallbackY = (scr && scr.height > 0) ? (scr.height / 2) : 540

        if (HyprService.active) {
            var queried = HyprService.query("j/cursorpos", function(ok, data) {
                if (ok && data && typeof data === "object"
                        && data.x !== undefined && data.y !== undefined) {
                    var gx = Number(data.x)
                    var gy = Number(data.y)
                    // Match cursor monitor if different from focused
                    var hitScr = scr
                    for (var i = 0; i < Quickshell.screens.length; ++i) {
                        var s = Quickshell.screens[i]
                        if (s && gx >= s.x && gx < s.x + s.width && gy >= s.y && gy < s.y + s.height) {
                            hitScr = s
                            break
                        }
                    }
                    if (hitScr) pieRoot.screen = hitScr
                    var sx = hitScr ? Number(hitScr.x || 0) : 0
                    var sy = hitScr ? Number(hitScr.y || 0) : 0
                    pieRoot._openAt(gx - sx, gy - sy)
                } else {
                    pieRoot._openAt(fallbackX, fallbackY)
                }
            })
            if (queried)
                return
        }
        pieRoot._openAt(fallbackX, fallbackY)
    }

    function close() {
        if (!pieRoot.shown || pieRoot.closing)
            return
        pieRoot.closing = true
        pieRoot.hoveredIndex = -1
        closeTimer.restart()
    }

    function _triggerHovered() {
        var item = pieRoot.hoveredItem
        pieRoot.close()
        if (item)
            pieRoot.actionSelected(item)
    }

    function commitOrClose() {
        if (!pieRoot.shown || pieRoot.closing)
            return
        if (pieRoot.hoveredItem)
            pieRoot._triggerHovered()
        else
            pieRoot.close()
    }

    function _updateHover(mx, my) {
        var dx = mx - pieRoot.centerX
        var dy = my - pieRoot.centerY
        var dist = Math.sqrt(dx * dx + dy * dy)
        if (dist < pieRoot.deadZoneRadius || dist > pieRoot.outerRadius + 64) {
            if (pieRoot.hoveredIndex !== -1) {
                pieRoot.hoveredIndex = -1
                ringCanvas.requestPaint()
            }
            return
        }
        var n = pieRoot.sectorCount
        var span = 360.0 / n
        // Center sector 0 straight up (-90 deg)
        var startDeg = -90.0 - span / 2.0
        var deg = Math.atan2(dy, dx) * 180.0 / Math.PI
        var rel = ((deg - startDeg) % 360.0 + 360.0) % 360.0
        var idx = Math.floor(rel / span) % n
        if (idx !== pieRoot.hoveredIndex) {
            pieRoot.hoveredIndex = idx
            ringCanvas.requestPaint()
        }
    }

    Timer {
        id: closeTimer
        interval: Theme.animEnabled ? 110 : 1
        repeat: false
        onTriggered: {
            pieRoot.shown = false
            pieRoot.closing = false
            pieRoot.holdMode = false
        }
    }

    visible: pieRoot.shown
    color: "transparent"
    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.namespace: "qsua-piemenu"

    onRecordingActiveChanged: if (pieRoot.shown) ringCanvas.requestPaint()

    Item {
        id: keySink
        anchors.fill: parent
        focus: true

        Keys.onPressed: function(ev) {
            if (ev.key === Qt.Key_Escape) {
                pieRoot.close()
                ev.accepted = true
            } else if (ev.key >= Qt.Key_1 && ev.key <= Qt.Key_8) {
                var idx = ev.key - Qt.Key_1
                if (idx >= 0 && idx < pieRoot.actions.length) {
                    var item = pieRoot.actions[idx]
                    pieRoot.close()
                    pieRoot.actionSelected(item)
                    ev.accepted = true
                }
            } else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter || ev.key === Qt.Key_Space) {
                if (pieRoot.hoveredItem) {
                    pieRoot._triggerHovered()
                    ev.accepted = true
                }
            }
        }

        Keys.onReleased: function(ev) {
            if (ev.isAutoRepeat)
                return
            if (pieRoot.holdMode && Config.pieMenuTriggerOnRelease && pieRoot.hoveredItem) {
                pieRoot._triggerHovered()
                ev.accepted = true
            }
        }

        // Full-screen pointer tracker so fast cursor flicks never lose selection
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPositionChanged: function(mouse) {
                pieRoot._updateHover(mouse.x, mouse.y)
            }
            onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton) {
                    pieRoot.close()
                    return
                }
                pieRoot._updateHover(mouse.x, mouse.y)
                if (pieRoot.hoveredItem) {
                    pieRoot._triggerHovered()
                } else {
                    pieRoot.close()
                }
            }
            onReleased: function(mouse) {
                if (pieRoot.holdMode && Config.pieMenuTriggerOnRelease && mouse.button === Qt.LeftButton) {
                    pieRoot._updateHover(mouse.x, mouse.y)
                    if (pieRoot.hoveredItem)
                        pieRoot._triggerHovered()
                    else
                        pieRoot.close()
                }
            }
        }

        // Radial menu visual container centered around cursor
        Item {
            id: ringContainer
            x: Math.round(pieRoot.centerX - width / 2)
            y: Math.round(pieRoot.centerY - height / 2)
            width: pieRoot.ringDiameter
            height: pieRoot.ringDiameter

            opacity: (pieRoot.shown && !pieRoot.closing) ? 1.0 : 0.0
            scale: (pieRoot.shown && !pieRoot.closing) ? 1.0 : 0.88

            Behavior on opacity {
                enabled: Theme.animEnabled
                NumberAnimation { duration: 110; easing.type: Theme.easingStandard }
            }
            Behavior on scale {
                enabled: Theme.animEnabled
                NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
            }

            // Crisp N-sector vector ring (repaints strictly on hover/state change)
            Canvas {
                id: ringCanvas
                anchors.fill: parent
                antialiasing: true

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    var cx = width / 2
                    var cy = height / 2
                    var rOut = pieRoot.outerRadius
                    var rIn = pieRoot.innerRadius
                    var n = pieRoot.sectorCount
                    var spanRad = (Math.PI * 2.0) / n
                    var startRad = -Math.PI / 2.0 - spanRad / 2.0

                    // Outer base fill (honest solid/frosted surface)
                    var bgAlpha = Config.themeOpacity >= 0.999 ? 0.96 : Math.max(0.84, Config.themeOpacity)
                    var bgCol = Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b, bgAlpha)
                    var accentCol = Theme.accent
                    var recCol = Theme.accentRed
                    var borderCol = Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.9)

                    for (var i = 0; i < n; ++i) {
                        var a0 = startRad + i * spanRad
                        var a1 = a0 + spanRad
                        var isHov = (i === pieRoot.hoveredIndex)
                        var item = pieRoot.actions[i]
                        var isRec = item && item.id === "record" && pieRoot.recordingActive
                        var tint = isRec ? recCol : accentCol

                        ctx.beginPath()
                        ctx.arc(cx, cy, rOut, a0, a1, false)
                        ctx.arc(cx, cy, rIn, a1, a0, true)
                        ctx.closePath()

                        if (isHov) {
                            ctx.fillStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.28)
                        } else if (isRec) {
                            ctx.fillStyle = Qt.rgba(recCol.r, recCol.g, recCol.b, 0.16)
                        } else {
                            ctx.fillStyle = bgCol
                        }
                        ctx.fill()

                        // Subtle base underneath hovered tint so ring never turns see-through
                        if (isHov) {
                            ctx.save()
                            ctx.globalCompositeOperation = "destination-over"
                            ctx.fillStyle = bgCol
                            ctx.fill()
                            ctx.restore()
                        }

                        // Highlight arc on outer rim for hovered sector
                        if (isHov || isRec) {
                            ctx.beginPath()
                            ctx.arc(cx, cy, rOut - 1.5, a0 + 0.03, a1 - 0.03, false)
                            ctx.strokeStyle = tint
                            ctx.lineWidth = isHov ? 2.5 : 1.5
                            ctx.stroke()
                        }
                    }

                    // 1px outer & inner borders + radial sector dividers
                    ctx.strokeStyle = borderCol
                    ctx.lineWidth = Math.max(1, Theme.hairline)

                    ctx.beginPath()
                    ctx.arc(cx, cy, rOut, 0, Math.PI * 2)
                    ctx.stroke()

                    ctx.beginPath()
                    ctx.arc(cx, cy, rIn, 0, Math.PI * 2)
                    ctx.stroke()

                    for (var s = 0; s < n; ++s) {
                        var ang = startRad + s * spanRad
                        ctx.beginPath()
                        ctx.moveTo(cx + Math.cos(ang) * rIn, cy + Math.sin(ang) * rIn)
                        ctx.lineTo(cx + Math.cos(ang) * rOut, cy + Math.sin(ang) * rOut)
                        ctx.stroke()
                    }
                }
            }

            // Sector icons & short captions
            Repeater {
                model: pieRoot.actions

                delegate: Item {
                    id: sectorLabel
                    required property var modelData
                    required property int index

                    readonly property real spanRad: (Math.PI * 2.0) / pieRoot.sectorCount
                    readonly property real midRad: (-Math.PI / 2.0) + index * spanRad
                    readonly property real midR: (pieRoot.innerRadius + pieRoot.outerRadius) * 0.52
                    readonly property bool hovered: index === pieRoot.hoveredIndex
                    readonly property bool isRecActive: modelData && modelData.id === "record" && pieRoot.recordingActive

                    x: Math.round(ringContainer.width / 2 + Math.cos(midRad) * midR - width / 2)
                    y: Math.round(ringContainer.height / 2 + Math.sin(midRad) * midR - height / 2)
                    width: 68
                    height: 44

                    Column {
                        anchors.centerIn: parent
                        spacing: 2

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: sectorLabel.isRecActive ? "󰓛" : String(sectorLabel.modelData.icon || "•")
                            color: sectorLabel.isRecActive
                                ? Theme.accentRed
                                : (sectorLabel.hovered ? Theme.accent : Theme.text)
                            font.family: Theme.fontMono
                            font.pixelSize: sectorLabel.hovered ? 20 : 18
                            scale: sectorLabel.hovered ? 1.08 : 1.0
                            Behavior on scale {
                                enabled: Theme.animEnabled
                                NumberAnimation { duration: 90; easing.type: Theme.easingStandard }
                            }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 66
                            text: pieRoot._labelFor(sectorLabel.modelData)
                            color: sectorLabel.hovered ? Theme.text : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            font.weight: sectorLabel.hovered ? Font.DemiBold : Font.Medium
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Center hub showing active sector title or cancel glyph
            Rectangle {
                id: centerHub
                anchors.centerIn: parent
                width: pieRoot.innerRadius * 2 - 4
                height: width
                radius: width / 2
                color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b,
                    Config.themeOpacity >= 0.999 ? 0.98 : Math.max(0.88, Config.themeOpacity))
                border.width: Theme.hairline
                border.color: pieRoot.hoveredItem ? Theme.accent : Theme.softBorder

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 10
                    text: pieRoot.hoveredItem
                        ? pieRoot._labelFor(pieRoot.hoveredItem)
                        : (pieRoot.recordingActive ? "REC" : "✕")
                    color: pieRoot.hoveredItem
                        ? Theme.text
                        : (pieRoot.recordingActive ? Theme.accentRed : Theme.textMuted)
                    font.family: pieRoot.hoveredItem ? Theme.fontUi : Theme.fontMono
                    font.pixelSize: pieRoot.hoveredItem ? 9 : 12
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
        }
    }
}
