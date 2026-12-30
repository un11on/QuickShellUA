import QtQuick
import "."

// ============================================================================
// WinterBarDecor — статичний (0.0% idle CPU) мінімалістичний зимовий декор
// для TopBar (режими solid та islands, орієнтації top / bottom / left / right).
//
// Склад (без бурульок і снігових шапок, 0 таймерів у спокої):
//   1. Апгрейд гірлянди (Theme.winterGarlandActive):
//      • тонка провисаюча нитка з плавними дугами 4–6 px (lineWidth: 1, alpha 0.22–0.35);
//      • виразні мікро-LED вогники (чітке ядро 3–3.5 px + м'який ореол боке 8–12 px);
//      • у вертикальному режимі (left / right) — орієнтована вздовж зовнішнього краю.
//   2. Декор на панелі (Theme.winterBarDecorActive):
//      • м'яке торцеве сяйво (Winter Bar Wash, alpha 0.08–0.16);
//      • горизонтальний solid: мінімалістичні хвойні гілочки з 2–3 ягодами/бусинами,
//        2–3 чіткі 6-променеві сніжинки-кристали (8–13 px) та міні-кулька (8–10 px);
//      • режим islands: акуратні міні-кристали, нитка й торцеве сяйво строго всередині капсул;
//      • вертикальний режим (left / right): компактні верхній/нижній кристали + торцеве сяйво.
// ============================================================================
Item {
    id: root

    property real radius: 0
    property bool isIsland: false
    property string zoneName: "center"
    property string panelPosition: PanelController.panelPosition
    property real leftClearance: 999
    property real rightClearance: 999

    readonly property bool isVertical: panelPosition === "left" || panelPosition === "right"
    readonly property bool showGarland: Theme.winterGarlandActive
    readonly property bool showDecor: Theme.winterBarDecorActive
    readonly property bool anyActive: (showGarland || showDecor) && root.visible && root.width > 12 && root.height > 12

    anchors.fill: parent
    enabled: false
    clip: true

    Loader {
        id: decorLoader
        anchors.fill: parent
        active: root.anyActive
        sourceComponent: Component {
            Canvas {
                id: barDecorCanvas
                anchors.fill: parent
                visible: root.anyActive
                renderTarget: Canvas.Image

                function repaint() {
                    if (visible && width > 12 && height > 12)
                        requestPaint()
                }

                onVisibleChanged: repaint()
                onWidthChanged: repaint()
                onHeightChanged: repaint()
                Component.onCompleted: repaint()

                Connections {
                    target: root
                    function onRadiusChanged() { barDecorCanvas.repaint() }
                    function onIsIslandChanged() { barDecorCanvas.repaint() }
                    function onZoneNameChanged() { barDecorCanvas.repaint() }
                    function onPanelPositionChanged() { barDecorCanvas.repaint() }
                    function onShowGarlandChanged() { barDecorCanvas.repaint() }
                    function onShowDecorChanged() { barDecorCanvas.repaint() }
                    function onLeftClearanceChanged() { barDecorCanvas.repaint() }
                    function onRightClearanceChanged() { barDecorCanvas.repaint() }
                }

                Connections {
                    target: Theme
                    function onWinterGarlandPaletteChanged() { barDecorCanvas.repaint() }
                    function onWinterIntensityScaleChanged() { barDecorCanvas.repaint() }
                    function onWinterMoodPresetChanged() { barDecorCanvas.repaint() }
                    function onWinterMoodActiveChanged() { barDecorCanvas.repaint() }
                    function onAccentChanged() { barDecorCanvas.repaint() }
                    function onAccentSecondaryChanged() { barDecorCanvas.repaint() }
                    function onIsLightThemeChanged() { barDecorCanvas.repaint() }
                }

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    if (!visible || width < 14 || height < 14) return

                    var scale = Math.max(0.32, Math.min(1.20, Theme.winterIntensityScale))
                    var pos = String(root.panelPosition || "top")
                    var vert = root.isVertical
                    var isLight = Theme.isLightTheme
                    var pal = Theme.festiveDecorPalette()
                    var bulbs = Theme.garlandPaletteRgb()
                    var garlandMode = String(Theme.winterGarlandPalette || "classic").toLowerCase()

                    function rgbaStr(rgb, a) {
                        return "rgba(" + rgb[0] + "," + rgb[1] + "," + rgb[2] + "," + Math.max(0, Math.min(1, a)).toFixed(3) + ")"
                    }

                    // 1. Строгий кліп за радіусом панелі / капсули-острівця
                    ctx.save()
                    var rad = Math.max(0, Math.min(root.radius, width * 0.5, height * 0.5))
                    if (rad > 0.5) {
                        ctx.beginPath()
                        ctx.moveTo(rad, 0)
                        ctx.lineTo(width - rad, 0)
                        ctx.arcTo(width, 0, width, rad, rad)
                        ctx.lineTo(width, height - rad)
                        ctx.arcTo(width, height, width - rad, height, rad)
                        ctx.lineTo(rad, height)
                        ctx.arcTo(0, height, 0, height - rad, rad)
                        ctx.lineTo(0, rad)
                        ctx.arcTo(0, 0, rad, 0, rad)
                        ctx.closePath()
                        ctx.clip()
                    }

                    // Колір торцевого сяйва (Winter Bar Wash) синхронізовано з mood / garlandPalette
                    function washColorRgb() {
                        if (Theme.winterMoodActive) {
                            var mp = Theme.winterMoodPreset
                            if (mp === "cozy_evening") return [218, 142, 62]
                            if (mp === "frost_dawn")   return [78, 186, 242]
                            return [74, 130, 214]
                        }
                        if (garlandMode === "icy")   return [110, 198, 245]
                        if (garlandMode === "theme") return pal.baubles[0]
                        return [140, 196, 232]
                    }

                    // Хелпер: 6-променева геометрична сніжинка-кристал (діаметр = 2 * r)
                    function drawCrystal(cx, cy, r, alpha) {
                        var col = isLight
                            ? rgbaStr([46, 108, 162], alpha)
                            : rgbaStr(garlandMode === "theme" ? pal.baubles[1] : [214, 240, 255], alpha)
                        ctx.save()
                        ctx.translate(cx, cy)
                        ctx.strokeStyle = col
                        ctx.lineWidth = r >= 5.5 ? 0.95 : 0.8
                        ctx.lineCap = "round"
                        for (var i = 0; i < 6; ++i) {
                            var a = i * Math.PI / 3
                            var ca = Math.cos(a), sa = Math.sin(a)
                            ctx.beginPath()
                            ctx.moveTo(0, 0)
                            ctx.lineTo(ca * r, sa * r)
                            ctx.stroke()
                            if (r >= 4.0) {
                                var mx = ca * r * 0.58
                                var my = sa * r * 0.58
                                var bLen = r * 0.30
                                ctx.beginPath()
                                ctx.moveTo(mx, my)
                                ctx.lineTo(mx + Math.cos(a + 0.68) * bLen, my + Math.sin(a + 0.68) * bLen)
                                ctx.moveTo(mx, my)
                                ctx.lineTo(mx + Math.cos(a - 0.68) * bLen, my + Math.sin(a - 0.68) * bLen)
                                ctx.stroke()
                            }
                        }
                        ctx.restore()
                    }

                    // Хелпер: мінімалістична хвойна гілочка з 2–3 ягодами/бусинами
                    function drawPineSprig(mirrorRight, baseAlpha) {
                        var sprigLen = Math.min(46, Math.max(28, height * 1.15))
                        var pineRgb = garlandMode === "icy"
                            ? (isLight ? [68, 126, 174] : [132, 188, 224])
                            : (garlandMode === "theme"
                                ? pal.baubles[2]
                                : (isLight ? [34, 102, 76] : [64, 148, 114]))
                        var berryRgb = pal.baubles[0]
                        var berry2Rgb = pal.baubles[1]
                        var isBottom = (pos === "bottom")

                        ctx.save()
                        if (mirrorRight) {
                            ctx.translate(width, 0)
                            ctx.scale(-1, 1)
                        }
                        if (isBottom) {
                            ctx.translate(0, height)
                            ctx.scale(1, -1)
                        }

                        var x0 = 4
                        var y0 = Math.min(9, height * 0.24)
                        var x1 = x0 + sprigLen
                        var y1 = Math.min(height * 0.58, y0 + 11)

                        // Тонке стебло
                        ctx.strokeStyle = rgbaStr(pineRgb, baseAlpha * 0.82)
                        ctx.lineWidth = 1.05
                        ctx.lineCap = "round"
                        ctx.beginPath()
                        ctx.moveTo(x0, y0)
                        ctx.quadraticCurveTo(x0 + sprigLen * 0.48, y0 + 3, x1, y1)
                        ctx.stroke()

                        // Легкі векторні хвоїнки
                        ctx.strokeStyle = rgbaStr(pineRgb, baseAlpha * 0.68)
                        ctx.lineWidth = 0.85
                        var pairs = 7
                        for (var p = 1; p <= pairs; ++p) {
                            var f = p / (pairs + 0.6)
                            var bx = x0 + (x1 - x0) * f
                            var by = y0 + (y1 - y0) * f + Math.sin(f * Math.PI) * 1.6
                            var nLen = (1.0 - f * 0.35) * 6.4
                            ctx.beginPath()
                            ctx.moveTo(bx, by)
                            ctx.lineTo(bx + nLen * 0.55, by - nLen * 0.82)
                            ctx.moveTo(bx, by)
                            ctx.lineTo(bx + nLen * 0.72, by + nLen * 0.68)
                            ctx.stroke()
                        }

                        // 3 крихітні ягоди / бусини у кольорі палітри гірлянди
                        var berries = [
                            [x0 + sprigLen * 0.26, y0 + 4.8, 1.85, berryRgb],
                            [x0 + sprigLen * 0.34, y0 + 7.6, 1.55, berry2Rgb],
                            [x0 + sprigLen * 0.56, y0 + 8.0, 1.65, berryRgb]
                        ]
                        for (var bi = 0; bi < berries.length; ++bi) {
                            var br = berries[bi]
                            ctx.fillStyle = rgbaStr(br[3], Math.min(0.92, baseAlpha * 1.15))
                            ctx.beginPath()
                            ctx.arc(br[0], br[1], br[2], 0, Math.PI * 2)
                            ctx.fill()
                            ctx.fillStyle = "rgba(255, 255, 255, " + (baseAlpha * 0.45).toFixed(3) + ")"
                            ctx.beginPath()
                            ctx.arc(br[0] - 0.45, br[1] - 0.45, br[2] * 0.34, 0, Math.PI * 2)
                            ctx.fill()
                        }

                        ctx.restore()
                    }

                    // Хелпер: крихітна міні-кулька (діаметр 8–10 px) з бликом у кутку панелі
                    function drawMiniBauble(cx, r, rgb, alpha) {
                        var isBottom = (pos === "bottom")
                        var cy = isBottom ? (height - r - 4.5) : (r + 7.5)
                        if (cy - r < 1 || cy + r > height - 1)
                            cy = height * 0.5

                        ctx.save()
                        ctx.globalAlpha = alpha
                        // Тонка ниточка до верхнього краю (лише в режимі top; у bottom — акуратний кутовий акцент)
                        if (!isBottom && cy - r > 2) {
                            ctx.strokeStyle = isLight ? "rgba(62, 78, 96, 0.40)" : "rgba(222, 236, 250, 0.34)"
                            ctx.lineWidth = 0.9
                            ctx.beginPath()
                            ctx.moveTo(cx, 0)
                            ctx.lineTo(cx, cy - r - 1.2)
                            ctx.stroke()
                        }

                        // Металевий ковпачок
                        ctx.fillStyle = rgbaStr(pal.cap, 0.88)
                        ctx.fillRect(cx - r * 0.28, (isBottom ? cy + r - 1.0 : cy - r - 1.6), r * 0.56, 1.8)

                        // Сферичний градієнт
                        var lr = Math.min(255, Math.round(rgb[0] + (255 - rgb[0]) * 0.46))
                        var lg = Math.min(255, Math.round(rgb[1] + (255 - rgb[1]) * 0.46))
                        var lb = Math.min(255, Math.round(rgb[2] + (255 - rgb[2]) * 0.46))
                        var dr = Math.round(rgb[0] * 0.58)
                        var dg = Math.round(rgb[1] * 0.58)
                        var db = Math.round(rgb[2] * 0.58)
                        var sg = ctx.createRadialGradient(cx - r * 0.3, cy - r * 0.3, r * 0.1, cx, cy, r)
                        sg.addColorStop(0.0, rgbaStr([lr, lg, lb], 0.96))
                        sg.addColorStop(0.6, rgbaStr(rgb, 0.94))
                        sg.addColorStop(1.0, rgbaStr([dr, dg, db], 0.92))
                        ctx.fillStyle = sg
                        ctx.beginPath()
                        ctx.arc(cx, cy, r, 0, Math.PI * 2)
                        ctx.fill()

                        // Малий скляний блік
                        ctx.fillStyle = "rgba(255, 255, 255, 0.58)"
                        ctx.beginPath()
                        ctx.arc(cx - r * 0.32, cy - r * 0.32, r * 0.24, 0, Math.PI * 2)
                        ctx.fill()
                        ctx.restore()
                    }

                    // Хелпер: виразний мікро-LED вогник (чітке ядро 3–3.5 px + м'який ореол боке 8–12 px)
                    function drawMicroLed(x, y, rgb, ledScale) {
                        var glowR = (8.5 + 3.0 * Math.min(1.15, scale)) * ledScale
                        var glowA = Math.min(0.62, 0.44 * scale)
                        var grad = ctx.createRadialGradient(x, y, 0.4, x, y, glowR)
                        grad.addColorStop(0.0, rgbaStr(rgb, glowA))
                        grad.addColorStop(0.42, rgbaStr(rgb, glowA * 0.34))
                        grad.addColorStop(1.0, rgbaStr(rgb, 0.0))
                        ctx.fillStyle = grad
                        ctx.beginPath()
                        ctx.arc(x, y, glowR, 0, Math.PI * 2)
                        ctx.fill()

                        // Чітке кольорове ядро (~3.2–3.5 px діаметр)
                        var coreR = 1.65 * ledScale
                        ctx.fillStyle = rgbaStr(rgb, Math.min(0.98, 0.80 + 0.18 * scale))
                        ctx.beginPath()
                        ctx.arc(x, y, coreR, 0, Math.PI * 2)
                        ctx.fill()

                        // Яскрава світла серцевина для миттєвої читабельності на темній панелі
                        ctx.fillStyle = "rgba(255, 255, 255, " + Math.min(0.92, 0.64 + 0.24 * scale).toFixed(3) + ")"
                        ctx.beginPath()
                        ctx.arc(x, y, coreR * 0.48, 0, Math.PI * 2)
                        ctx.fill()
                    }

                    // ================= A. М'ЯКЕ ТОРЦЕВЕ СЯЙВО (WINTER BAR WASH) =================
                    if (root.showDecor) {
                        var wRgb = washColorRgb()
                        var wAlpha = Math.max(0.06, Math.min(0.16, 0.12 * scale))
                        if (!vert) {
                            var edgeW = root.isIsland
                                ? Math.min(64, width * 0.36)
                                : Math.min(180, width * 0.18)
                            var lg = ctx.createLinearGradient(0, 0, edgeW, 0)
                            lg.addColorStop(0.0, rgbaStr(wRgb, wAlpha))
                            lg.addColorStop(0.6, rgbaStr(wRgb, wAlpha * 0.32))
                            lg.addColorStop(1.0, rgbaStr(wRgb, 0.0))
                            ctx.fillStyle = lg
                            ctx.fillRect(0, 0, edgeW, height)

                            var rg = ctx.createLinearGradient(width - edgeW, 0, width, 0)
                            rg.addColorStop(0.0, rgbaStr(wRgb, 0.0))
                            rg.addColorStop(0.4, rgbaStr(wRgb, wAlpha * 0.32))
                            rg.addColorStop(1.0, rgbaStr(wRgb, wAlpha))
                            ctx.fillStyle = rg
                            ctx.fillRect(width - edgeW, 0, edgeW, height)
                        } else {
                            var edgeH = root.isIsland
                                ? Math.min(54, height * 0.36)
                                : Math.min(150, height * 0.18)
                            var tg = ctx.createLinearGradient(0, 0, 0, edgeH)
                            tg.addColorStop(0.0, rgbaStr(wRgb, wAlpha))
                            tg.addColorStop(0.6, rgbaStr(wRgb, wAlpha * 0.32))
                            tg.addColorStop(1.0, rgbaStr(wRgb, 0.0))
                            ctx.fillStyle = tg
                            ctx.fillRect(0, 0, width, edgeH)

                            var bg = ctx.createLinearGradient(0, height - edgeH, 0, height)
                            bg.addColorStop(0.0, rgbaStr(wRgb, 0.0))
                            bg.addColorStop(0.4, rgbaStr(wRgb, wAlpha * 0.32))
                            bg.addColorStop(1.0, rgbaStr(wRgb, wAlpha))
                            ctx.fillStyle = bg
                            ctx.fillRect(0, height - edgeH, width, edgeH)
                        }
                    }

                    // ================= B. ДЕКОР КРАЇВ ПАНЕЛІ (ХВОЯ, СНІЖИНКИ, МІНІ-КУЛЬКИ) =================
                    if (root.showDecor) {
                        var crysAlpha = Math.max(0.22, Math.min(0.46, 0.36 * scale))
                        if (!vert) {
                            if (!root.isIsland) {
                                // Горизонтальний solid-бар: хвойні гілочки + сніжинки + міні-кульки по кутах
                                var leftFree = root.leftClearance >= 70
                                var rightFree = root.rightClearance >= 70
                                var leftSprigA = (leftFree ? 0.72 : 0.36) * Math.min(1.12, scale)
                                var rightSprigA = (rightFree ? 0.72 : 0.36) * Math.min(1.12, scale)

                                if (width >= 380) {
                                    drawPineSprig(false, Math.min(0.84, leftSprigA))
                                    drawPineSprig(true,  Math.min(0.84, rightSprigA))

                                    // 2–3 чіткі сніжинки-кристали (8–13 px діаметр => r = 4.0..6.5) біля кожного краю
                                    var lCrysA = leftFree ? crysAlpha : crysAlpha * 0.65
                                    var rCrysA = rightFree ? crysAlpha : crysAlpha * 0.65
                                    drawCrystal(70, height * 0.56, 5.6, lCrysA)
                                    drawCrystal(92, height * 0.30, 4.2, lCrysA * 0.82)
                                    if (width >= 900 && leftFree)
                                        drawCrystal(114, height * 0.68, 4.6, lCrysA * 0.72)

                                    drawCrystal(width - 70, height * 0.56, 5.6, rCrysA)
                                    drawCrystal(width - 92, height * 0.30, 4.2, rCrysA * 0.82)
                                    if (width >= 900 && rightFree)
                                        drawCrystal(width - 114, height * 0.68, 4.6, rCrysA * 0.72)

                                    // Крихітна міні-кулька (діаметр ~9 px) з бликом біля краю
                                    if (height >= 28) {
                                        drawMiniBauble(52, 4.4, pal.baubles[0], leftFree ? Math.min(0.86, 0.72 * scale) : Math.min(0.45, 0.36 * scale))
                                        drawMiniBauble(width - 52, 4.4, pal.baubles[1], rightFree ? Math.min(0.86, 0.72 * scale) : Math.min(0.45, 0.36 * scale))
                                    }
                                } else {
                                    // Вузький екран: лише пара компактних кристалів у кутах
                                    drawCrystal(16, height * 0.5, 4.6, crysAlpha)
                                    drawCrystal(width - 16, height * 0.5, 4.6, crysAlpha)
                                }
                            } else {
                                // Горизонтальний режим islands: делікатні міні-кристали всередині капсул-острівців
                                if (width >= 68) {
                                    var z = String(root.zoneName || "center")
                                    if (z === "left" || z === "center")
                                        drawCrystal(12, height * 0.64, 4.4, crysAlpha * 0.88)
                                    if (z === "right" || z === "center")
                                        drawCrystal(width - 12, height * 0.64, 4.4, crysAlpha * 0.88)
                                    if (width >= 180) {
                                        drawCrystal(28, height * 0.32, 3.6, crysAlpha * 0.65)
                                        drawCrystal(width - 28, height * 0.32, 3.6, crysAlpha * 0.65)
                                    }
                                }
                            }
                        } else {
                            // Вертикальний режим (left / right): компактні верхній/нижній міні-кристали
                            // (без широких гілок, щоб нічого не обрізалось у вузькій ~48 px панелі)
                            if (height >= 56) {
                                var cxV = width * 0.5
                                drawCrystal(cxV, 12, 4.8, crysAlpha * 0.92)
                                drawCrystal(cxV, height - 12, 4.8, crysAlpha * 0.92)
                                if (!root.isIsland && height >= 280) {
                                    drawCrystal(cxV - 7, 28, 3.5, crysAlpha * 0.62)
                                    drawCrystal(cxV + 7, height - 28, 3.5, crysAlpha * 0.62)
                                }
                            }
                        }
                    }

                    // ================= C. АПГРЕЙД ГІРЛЯНДИ (ПРОВИСАЮЧА НИТКА + ВИРАЗНІ МІКРО-LED) =================
                    if (root.showGarland) {
                        var wireAlpha = Math.max(0.22, Math.min(0.36, 0.28 * scale))
                        ctx.strokeStyle = Theme.garlandWireStroke()
                        ctx.lineWidth = 1.0

                        if (!vert) {
                            var padH = Math.min(Math.max(rad * 0.65, 10), 22)
                            var spanH = width - padH * 2
                            if (spanH >= 32) {
                                var countH = root.isIsland
                                    ? Math.max(3, Math.min(14, Math.round(spanH / 46)))
                                    : Math.max(12, Math.min(30, Math.round(spanH / 68)))
                                var isBot = (pos === "bottom")
                                var anchorY = isBot ? (height - 1.5) : 1.5
                                var sagH = Math.min(5.5, Math.max(4.0, height * 0.14))
                                var ctrlY = isBot ? (anchorY - sagH * 1.45) : (anchorY + sagH * 1.45)
                                var ledY = isBot ? (anchorY - sagH * 0.78) : (anchorY + sagH * 0.78)

                                ctx.save()
                                ctx.globalAlpha = wireAlpha
                                ctx.beginPath()
                                ctx.moveTo(padH, anchorY)
                                for (var i = 0; i < countH; ++i) {
                                    var x0 = padH + (i / countH) * spanH
                                    var x1 = padH + ((i + 1) / countH) * spanH
                                    ctx.quadraticCurveTo((x0 + x1) * 0.5, ctrlY, x1, anchorY)
                                }
                                ctx.stroke()
                                ctx.restore()

                                for (var bi = 0; bi < countH; ++bi) {
                                    var bx = padH + ((bi + 0.5) / countH) * spanH
                                    drawMicroLed(bx, ledY, bulbs[bi % bulbs.length], root.isIsland ? 0.92 : 1.0)
                                }
                            }
                        } else {
                            // Вертикальна гірлянда вздовж зовнішнього краю панелі (left → лівий край, right → правий край)
                            var padV = Math.min(Math.max(rad * 0.65, 10), 20)
                            var spanV = height - padV * 2
                            if (spanV >= 36) {
                                var countV = root.isIsland
                                    ? Math.max(3, Math.min(12, Math.round(spanV / 44)))
                                    : Math.max(10, Math.min(24, Math.round(spanV / 64)))
                                var isRightEdge = (pos === "right")
                                var anchorX = isRightEdge ? (width - 1.5) : 1.5
                                var sagV = 4.6
                                var ctrlX = isRightEdge ? (anchorX - sagV * 1.45) : (anchorX + sagV * 1.45)
                                var ledX = isRightEdge ? (anchorX - sagV * 0.80) : (anchorX + sagV * 0.80)

                                ctx.save()
                                ctx.globalAlpha = wireAlpha
                                ctx.beginPath()
                                ctx.moveTo(anchorX, padV)
                                for (var vi = 0; vi < countV; ++vi) {
                                    var y0 = padV + (vi / countV) * spanV
                                    var y1 = padV + ((vi + 1) / countV) * spanV
                                    ctx.quadraticCurveTo(ctrlX, (y0 + y1) * 0.5, anchorX, y1)
                                }
                                ctx.stroke()
                                ctx.restore()

                                for (var vbi = 0; vbi < countV; ++vbi) {
                                    var by = padV + ((vbi + 0.5) / countV) * spanV
                                    drawMicroLed(ledX, by, bulbs[vbi % bulbs.length], 0.92)
                                }
                            }
                        }
                    }

                    ctx.restore()
                }
            }
        }
    }
}
