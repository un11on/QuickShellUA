.pragma library
.import "../translations/I18nCore.js" as I18nCore

// ============================================================================
// ClipboardFormat — чисті хелпери для ClipboardManager.
//
// Тут немає QML-об'єктів, процесів, мережі та логування. Вміст буфера
// обміну обробляється лише у пам'яті з нативного індексу qsua clip.
// ============================================================================

var MAX_ITEMS = 300
var TYPE_ALL = "all"
var TYPE_TEXT = "text"
var TYPE_IMAGE = "image"

var IMAGE_MIME = {
    png: "image/png",
    jpeg: "image/jpeg",
    jpg: "image/jpeg",
    webp: "image/webp",
    gif: "image/gif",
    bmp: "image/bmp",
    tiff: "image/tiff",
    tif: "image/tiff"
}

var ALLOWED_MIME = [
    "",
    "image/png",
    "image/jpeg",
    "image/webp",
    "image/gif",
    "image/bmp",
    "image/tiff",
    "application/octet-stream"
]

var SIZE_UNIT_KEYS = {
    B: "clipboard.units.b",
    KiB: "clipboard.units.kib",
    MiB: "clipboard.units.mib",
    GiB: "clipboard.units.gib"
}

function sizeUnitLabel(code) {
    var key = SIZE_UNIT_KEYS[String(code || "")]
    return key ? I18nCore.t(key) : String(code || "")
}

function sizeText(value, unitCode) {
    return I18nCore.t("clipboard.units.value_unit", {
        value: String(value),
        unit: sizeUnitLabel(unitCode)
    })
}

var IMAGE_EXT = {
    png: "png",
    jpeg: "jpg",
    jpg: "jpg",
    webp: "webp",
    gif: "gif",
    bmp: "bmp",
    tiff: "tiff",
    tif: "tif"
}

var BINARY_RE = /^\[\[ binary data ([0-9]+(?:\.[0-9]+)?) (B|KiB|MiB|GiB)(?: ([A-Za-z0-9]+)(?: ([0-9]+)x([0-9]+))?)? \]\]$/

function imageExt(format) {
    var f = String(format === undefined || format === null ? "" : format).toLowerCase()
    var ext = IMAGE_EXT[f]
    return ext !== undefined ? ext : "img"
}

// Масштабує прямокутник у межі maxW×maxH зі збереженням пропорцій.
// Малі зображення не збільшуються (scale <= 1).
function fitWithin(w, h, maxW, maxH) {
    var iw = Number(w)
    var ih = Number(h)
    var mw = Number(maxW)
    var mh = Number(maxH)
    if (!(iw > 0 && ih > 0 && mw > 0 && mh > 0))
        return null
    var scale = Math.min(1, mw / iw, mh / ih)
    return {
        width: Math.max(1, Math.floor(iw * scale)),
        height: Math.max(1, Math.floor(ih * scale))
    }
}

function isSafeId(id) {
    var s = String(id === undefined || id === null ? "" : id)
    return /^[a-fA-F0-9]{4,64}$/.test(s)
}

function isAllowedMime(mime) {
    var m = String(mime === undefined || mime === null ? "" : mime)
    for (var i = 0; i < ALLOWED_MIME.length; ++i) {
        if (ALLOWED_MIME[i] === m)
            return true
    }
    return false
}

function parseBinaryPreview(preview) {
    var m = BINARY_RE.exec(String(preview || ""))
    if (!m)
        return null
    var fmt = String(m[3] || "").toLowerCase()
    var hasImageMime = IMAGE_MIME[fmt] !== undefined
    return {
        format: fmt,
        formatLabel: fmt === "" ? "BINARY" : fmt.toUpperCase(),
        mime: hasImageMime ? IMAGE_MIME[fmt] : "application/octet-stream",
        isImage: hasImageMime,
        width: m[4] ? parseInt(m[4], 10) : 0,
        height: m[5] ? parseInt(m[5], 10) : 0,
        sizeText: sizeText(m[1], m[2])
    }
}

// Розпізнавання сирого WebP preview, якщо починається з RIFF....WEBP.
function parseRawImagePreview(preview) {
    var p = String(preview === undefined || preview === null ? "" : preview)
    if (p.length < 12)
        return null
    // Ознака двійкових даних після UTF-8 перетворення.
    if (!/[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFD]/.test(p))
        return null
    var head = p.substring(0, 24).toUpperCase()
    if (head.indexOf("RIFF") === 0
            && head.indexOf("WEBP") >= 4 && head.indexOf("WEBP") <= 20) {
        return {
            format: "webp",
            formatLabel: "WEBP",
            mime: "image/webp",
            isImage: true,
            width: 0,
            height: 0,
            sizeText: ""
        }
    }
    return null
}

function formatBytes(bytes) {
    var n = Number(bytes)
    if (!isFinite(n) || n <= 0)
        return ""
    if (n < 1024)
        return sizeText(Math.round(n), "B")
    if (n < 1024 * 1024)
        return sizeText(Math.round(n / 1024 * 10) / 10, "KiB")
    if (n < 1024 * 1024 * 1024)
        return sizeText(Math.round(n / (1024 * 1024) * 10) / 10, "MiB")
    return sizeText(Math.round(n / (1024 * 1024 * 1024) * 10) / 10, "GiB")
}

function makeItem(id, preview) {
    var bin = parseBinaryPreview(preview)
    var rawImage = bin ? null : parseRawImagePreview(preview)
    if (bin || rawImage) {
        var info = bin || rawImage
        var dims = (info.width > 0 && info.height > 0)
            ? (info.width + "×" + info.height) : ""
        var dimsSearch = dims !== "" ? (info.width + "x" + info.height) : ""
        var metaParts = []
        if (rawImage) {
            metaParts.push(I18nCore.t("clipboard.clipboardformat.click_to_view"))
        } else {
            if (dims !== "")
                metaParts.push(dims)
            metaParts.push(info.sizeText)
        }
        var typeLabel = info.isImage ? I18nCore.t("clipboard.clipboardformat.image") : I18nCore.t("clipboard.clipboardformat.file")
        var title = typeLabel + " " + info.formatLabel
        var hayParts = [typeLabel, I18nCore.t("clipboard.clipboardformat.image_2"), "image", I18nCore.t("clipboard.clipboardformat.file_2"), "binary",
                        info.formatLabel, info.format, dims, dimsSearch, info.sizeText]
        if (info.format === "jpeg")
            hayParts.push("jpg")
        if (info.format === "png")
            hayParts.push(I18nCore.t("clipboard.clipboardformat.picture"))
        return {
            id: String(id),
            isImage: info.isImage,
            isBinary: true,
            preview: "",
            display: title,
            meta: metaParts.join(" · "),
            time: 0,
            mime: info.mime,
            formatLabel: info.formatLabel,
            width: info.width,
            height: info.height,
            sizeText: info.sizeText,
            ext: info.isImage ? imageExt(info.format) : "",
            hay: hayParts.join(" ").toLowerCase()
        }
    }

    var raw = String(preview === undefined || preview === null ? "" : preview)
    var hasText = raw.replace(/\s/g, "").length > 0
    var meta = hasText
        ? I18nCore.plural("clipboard.clipboardformat.text_chars", raw.length)
        : I18nCore.t("clipboard.clipboardformat.text_empty")
    return {
        id: String(id),
        isImage: false,
        isBinary: false,
        preview: raw,
        display: hasText ? raw : I18nCore.t("clipboard.clipboardformat.empty_text"),
        meta: meta,
        time: 0,
        mime: "",
        formatLabel: "",
        width: 0,
        height: 0,
        sizeText: "",
        ext: "",
        hay: (I18nCore.t("clipboard.clipboardformat.text_text") + raw).toLowerCase()
    }
}

// Побудова елемента списку з нативного запису qsua clip-d (index.json / NDJSON).
function fromNativeEntry(e) {
    if (!e || typeof e !== "object")
        return null
    var id = String(e.id || "")
    if (!isSafeId(id))
        return null
    var isImg = String(e.kind || "") === "image"
    var pinned = e.pinned === true
    var ts = Number(e.timestampMs || 0)
    var sizeBytes = Number(e.sizeBytes || 0)
    var sizeStr = formatBytes(sizeBytes)
    if (isImg) {
        var ext = String(e.ext || "png").toLowerCase()
        var fmtLabel = ext.toUpperCase()
        var w = Number(e.width || 0)
        var h = Number(e.height || 0)
        var dims = (w > 0 && h > 0) ? (w + "×" + h) : ""
        var dimsSearch = (w > 0 && h > 0) ? (w + "x" + h) : ""
        var metaParts = []
        if (dims !== "") metaParts.push(dims)
        if (sizeStr !== "") metaParts.push(sizeStr)
        var typeLabel = I18nCore.t("clipboard.clipboardformat.image")
        var title = typeLabel + " " + fmtLabel
        var hayParts = [typeLabel, I18nCore.t("clipboard.clipboardformat.image_2"), "image",
                        fmtLabel, ext, dims, dimsSearch, sizeStr]
        if (ext === "jpg" || ext === "jpeg") hayParts.push("jpg jpeg")
        if (ext === "png") hayParts.push(I18nCore.t("clipboard.clipboardformat.picture"))
        return {
            id: id,
            isImage: true,
            isBinary: true,
            pinned: pinned,
            preview: String(e.preview || title),
            display: title,
            meta: metaParts.join(" · "),
            time: ts,
            mime: String(e.mime || "image/png"),
            formatLabel: fmtLabel,
            width: w,
            height: h,
            sizeBytes: sizeBytes,
            sizeText: sizeStr,
            ext: ext,
            blobPath: String(e.blobPath || ""),
            thumbPath: String(e.thumbPath || ""),
            hay: hayParts.join(" ").toLowerCase()
        }
    }

    var raw = String(e.preview || "")
    var hasText = raw.replace(/\s/g, "").length > 0
    var meta = hasText
        ? I18nCore.plural("clipboard.clipboardformat.text_chars", raw.length)
        : I18nCore.t("clipboard.clipboardformat.text_empty")
    return {
        id: id,
        isImage: false,
        isBinary: false,
        pinned: pinned,
        preview: raw,
        display: hasText ? raw : I18nCore.t("clipboard.clipboardformat.empty_text"),
        meta: meta,
        time: ts,
        mime: String(e.mime || "text/plain;charset=utf-8"),
        formatLabel: "",
        width: 0,
        height: 0,
        sizeBytes: sizeBytes,
        sizeText: sizeStr,
        ext: "",
        blobPath: String(e.blobPath || ""),
        thumbPath: "",
        hay: (I18nCore.t("clipboard.clipboardformat.text_text") + " " + raw).toLowerCase()
    }
}

// Повертає { items: [...останні maxItems...], total: <кількість> }.
function parseList(raw, maxItems) {
    var limit = (typeof maxItems === "number" && maxItems > 0)
        ? Math.floor(maxItems) : MAX_ITEMS
    var text = String(raw === undefined || raw === null ? "" : raw)
    var lines = text.split("\n")
    var items = []
    var total = 0

    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i]
        if (line.length > 0 && line.charAt(line.length - 1) === "\r")
            line = line.substring(0, line.length - 1)
        if (line.length === 0)
            continue
        var tab = line.indexOf("\t")
        if (tab <= 0)
            continue
        var id = line.substring(0, tab)
        if (!isSafeId(id))
            continue
        total++
        if (items.length >= limit)
            continue
        items.push(makeItem(id, line.substring(tab + 1)))
    }

    return { items: items, total: total }
}

function fold(value) {
    return String(value === undefined || value === null ? "" : value).toLowerCase()
}

function filterEntries(items, query, typeFilter) {
    var list = Array.isArray(items) ? items : []
    var q = fold(query).replace(/^\s+|\s+$/g, "")
    var tokens = q.length > 0 ? q.split(/\s+/) : []
    var tf = String(typeFilter || TYPE_ALL)
    var out = []

    for (var i = 0; i < list.length; ++i) {
        var item = list[i]
        if (!item)
            continue
        if (tf === TYPE_TEXT && item.isBinary)
            continue
        if (tf === TYPE_IMAGE && !item.isImage)
            continue
        var ok = true
        for (var t = 0; t < tokens.length; ++t) {
            if (item.hay.indexOf(tokens[t]) < 0) {
                ok = false
                break
            }
        }
        if (ok)
            out.push(item)
    }
    return out
}

function counts(items) {
    var list = Array.isArray(items) ? items : []
    var text = 0
    var images = 0
    for (var i = 0; i < list.length; ++i) {
        var item = list[i]
        if (!item)
            continue
        if (item.isImage)
            images++
        if (!item.isBinary)
            text++
    }
    return { all: list.length, text: text, images: images }
}

function pad2(n) {
    return n < 10 ? ("0" + n) : String(n)
}

// Показує відносний або абсолютний час копіювання запису.
function formatWhen(ts, now) {
    var t = Number(ts)
    if (!isFinite(t) || t <= 0)
        return ""
    var cur = Number(now)
    if (!isFinite(cur) || cur <= 0)
        cur = Date.now()
    var diff = Math.max(0, cur - t)
    if (diff < 60000)
        return I18nCore.t("clipboard.clipboardformat.just_now")
    if (diff < 3600000)
        return I18nCore.plural("clipboard.clipboardformat.minutes_ago",
            Math.floor(diff / 60000))
    if (diff < 86400000)
        return I18nCore.plural("clipboard.clipboardformat.hours_ago",
            Math.floor(diff / 3600000))

    var d = new Date(t)
    var c = new Date(cur)
    var hm = pad2(d.getHours()) + ":" + pad2(d.getMinutes())
    if (d.getFullYear() === c.getFullYear()
            && d.getMonth() === c.getMonth()
            && d.getDate() === c.getDate())
        return hm
    return pad2(d.getDate()) + "." + pad2(d.getMonth() + 1) + " " + hm
}
