.pragma library

// ============================================================================
// NotificationAppearance — спільні метрики та нормалізація налаштувань
// Notification Center 2.0.
//
// Чистий JS без залежностей від QML-контексту: використовується і живими
// тостами/історією, і сторінкою налаштувань (живий передпросмотр).
// Усі кольори беруться з Theme у QML-компонентах; тут лише розміри/ключі.
// ============================================================================

var STYLES = ["colorif", "glass", "minimal", "solid"]
var POSITIONS = ["top-left", "top-right", "bottom-left", "bottom-right"]
var SIZES = ["compact", "normal", "large"]

var STYLE_LABELS = {
    colorif: "Colorif",
    glass: "Glass",
    minimal: "Minimal",
    solid: "Solid"
}

var POSITION_LABELS = {
    "top-left": "Верхній лівий",
    "top-right": "Верхній правий",
    "bottom-left": "Нижній лівий",
    "bottom-right": "Нижній правий"
}

var SIZE_LABELS = {
    compact: "Compact",
    normal: "Normal",
    large: "Large"
}

// Реальні розміри елементів (px), а не масштаб усього компонента.
// Один набір метрик застосовується до тостів і до історії, тож перемикання
// Compact / Normal / Large змінює ширину, відступи, іконки та шрифти.
var SIZE_METRICS = {
    compact: {
        width: 306,
        historyWidth: 408,
        padX: 10,
        padY: 8,
        radius: 12,
        iconBox: 26,
        iconSize: 17,
        appFont: 9,
        titleFont: 11,
        bodyFont: 10,
        timeFont: 8,
        actionFont: 9,
        actionHeight: 22,
        actionPadX: 8,
        gapInner: 2,
        headerGap: 6,
        imageMaxW: 84,
        imageMaxH: 64,
        bodyLines: 2,
        maxExpandedBody: 200,
        minToastHeight: 78,
        histPadX: 9,
        histPadY: 7,
        histTitleFont: 11,
        histBodyFont: 10,
        histTimeFont: 8,
        histHeaderFont: 10,
        histIconBox: 24,
        histIconSize: 16,
        histBodyLines: 2,
        histIndent: 26
    },
    normal: {
        width: 352,
        historyWidth: 430,
        padX: 12,
        padY: 10,
        radius: 16,
        iconBox: 32,
        iconSize: 21,
        appFont: 10,
        titleFont: 12,
        bodyFont: 11,
        timeFont: 9,
        actionFont: 10,
        actionHeight: 26,
        actionPadX: 10,
        gapInner: 3,
        headerGap: 8,
        imageMaxW: 128,
        imageMaxH: 92,
        bodyLines: 3,
        maxExpandedBody: 280,
        minToastHeight: 98,
        histPadX: 11,
        histPadY: 9,
        histTitleFont: 12,
        histBodyFont: 11,
        histTimeFont: 9,
        histHeaderFont: 11,
        histIconBox: 28,
        histIconSize: 19,
        histBodyLines: 3,
        histIndent: 32
    },
    large: {
        width: 386,
        historyWidth: 456,
        padX: 13,
        padY: 12,
        radius: 18,
        iconBox: 38,
        iconSize: 24,
        appFont: 11,
        titleFont: 13,
        bodyFont: 12,
        timeFont: 10,
        actionFont: 11,
        actionHeight: 29,
        actionPadX: 11,
        gapInner: 3,
        headerGap: 9,
        imageMaxW: 152,
        imageMaxH: 108,
        bodyLines: 3,
        maxExpandedBody: 340,
        minToastHeight: 118,
        histPadX: 13,
        histPadY: 11,
        histTitleFont: 13,
        histBodyFont: 12,
        histTimeFont: 10,
        histHeaderFont: 12,
        histIconBox: 34,
        histIconSize: 23,
        histBodyLines: 3,
        histIndent: 38
    }
}

function normalizeStyle(value) {
    var s = String(value || "").toLowerCase()
    return STYLES.indexOf(s) >= 0 ? s : "colorif"
}

function normalizePosition(value) {
    var p = String(value || "").toLowerCase()
    return POSITIONS.indexOf(p) >= 0 ? p : "top-right"
}

function normalizeSize(value) {
    var s = String(value || "").toLowerCase()
    return SIZES.indexOf(s) >= 0 ? s : "normal"
}

function metrics(sizeKey) {
    return SIZE_METRICS[normalizeSize(sizeKey)]
}

function clampInt(value, fallback, lo, hi) {
    var n = Math.round(Number(value))
    if (isNaN(n))
        return fallback
    return Math.max(lo, Math.min(hi, n))
}

function clampDuration(value) {
    return clampInt(value, 5000, 1000, 30000)
}

function clampGap(value) {
    return clampInt(value, 8, 0, 32)
}

function clampMargin(value) {
    return clampInt(value, 12, 0, 64)
}

function clampMaxVisible(value) {
    return clampInt(value, 3, 1, 8)
}

function styleLabel(value) {
    return STYLE_LABELS[normalizeStyle(value)]
}

function positionLabel(value) {
    return POSITION_LABELS[normalizePosition(value)]
}

function sizeLabel(value) {
    return SIZE_LABELS[normalizeSize(value)]
}
