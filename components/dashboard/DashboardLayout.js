.pragma library

// DashboardLayout — pure data/layout helpers for the main Dashboard.
// No QML objects, no I/O. Config stores the ordered card list; this module
// validates it and packs visible cards into a responsive 12/6/2-column grid.

var SIZES = ["compact", "normal", "wide", "large"]

var SIZE_META = {
    "compact": { columns12: 3, columns6: 2, columns2: 1, rows: 2 },
    "normal":  { columns12: 4, columns6: 3, columns2: 2, rows: 2 },
    "wide":    { columns12: 6, columns6: 6, columns2: 2, rows: 2 },
    "large":   { columns12: 6, columns6: 6, columns2: 2, rows: 4 }
}

var CARD_IDS = [
    "system",
    "media",
    "calendar",
    "tasks",
    "weather",
    "network",
    "storage",
    "system-info",
    "battery"
]

var DEFAULT_LAYOUT = [
    { id: "system", size: "wide", enabled: true },
    { id: "media", size: "wide", enabled: true },
    { id: "calendar", size: "large", enabled: true },
    { id: "tasks", size: "large", enabled: true },
    { id: "weather", size: "normal", enabled: true },
    { id: "network", size: "normal", enabled: true },
    { id: "storage", size: "normal", enabled: true },
    { id: "system-info", size: "compact", enabled: true },
    { id: "battery", size: "compact", enabled: false }
]

function clone(value) {
    return JSON.parse(JSON.stringify(value))
}

function isValidCardId(id) {
    return CARD_IDS.indexOf(String(id || "")) >= 0
}

function isValidSize(size) {
    return SIZES.indexOf(String(size || "")) >= 0
}

function defaultItemFor(id) {
    for (var i = 0; i < DEFAULT_LAYOUT.length; ++i) {
        if (DEFAULT_LAYOUT[i].id === id)
            return { id: DEFAULT_LAYOUT[i].id, size: DEFAULT_LAYOUT[i].size, enabled: true }
    }
    return null
}

function defaultSizeFor(id) {
    var item = defaultItemFor(id)
    return item ? item.size : "normal"
}

function defaultItems() {
    return clone(DEFAULT_LAYOUT)
}

// Invalid or missing data falls back to the default card set.
// An explicit empty array stays empty: the user removed every card.
function normalizeItems(raw) {
    if (!Array.isArray(raw))
        return defaultItems()
    var out = []
    var seen = {}
    for (var i = 0; i < raw.length; ++i) {
        var item = raw[i]
        if (!item || typeof item !== "object")
            continue
        var id = String(item.id || "")
        if (!isValidCardId(id) || seen[id])
            continue
        seen[id] = true
        var size = isValidSize(item.size) ? String(item.size) : defaultSizeFor(id)
        out.push({
            id: id,
            size: size,
            enabled: item.enabled !== false
        })
    }
    return out
}

function columnsForWidth(width) {
    var w = Number(width) || 0
    if (w >= 900)
        return 12
    if (w >= 560)
        return 6
    return 2
}

function spanFor(size, columns) {
    var meta = SIZE_META[size] || SIZE_META.normal
    var cols = Number(columns) || 12
    if (cols >= 12)
        return Math.min(cols, meta.columns12)
    if (cols >= 6)
        return Math.min(cols, meta.columns6)
    return Math.min(cols, meta.columns2)
}

function rowsFor(size) {
    var meta = SIZE_META[size] || SIZE_META.normal
    return meta.rows
}

function nextSize(size) {
    var i = SIZES.indexOf(String(size || ""))
    if (i < 0)
        return SIZES[1]
    return SIZES[(i + 1) % SIZES.length]
}

function sizeLabelKey(size) {
    if (isValidSize(size))
        return "dashboard.size_" + size
    return "dashboard.size_normal"
}

function sizeShortLabelKey(size) {
    if (isValidSize(size))
        return "dashboard.size_short_" + size
    return "dashboard.size_short_normal"
}

// First-fit shelf packer. Positions are in grid cells, not pixels.
// Returns { positions: { cardId: { col, row, cols, rows } }, rowCount, columns, order }.
function pack(items, columns) {
    var cols = Number(columns) || 12
    if (cols < 1)
        cols = 1
    var occ = []
    var positions = {}
    var order = []
    var rowCount = 0

    function ensureRow(row) {
        while (occ.length <= row) {
            var cells = []
            for (var c = 0; c < cols; ++c)
                cells.push(false)
            occ.push(cells)
        }
    }

    function fits(row, col, width, height) {
        ensureRow(row + height - 1)
        for (var r = row; r < row + height; ++r) {
            for (var c = col; c < col + width; ++c) {
                if (occ[r][c])
                    return false
            }
        }
        return true
    }

    var list = Array.isArray(items) ? items : []
    for (var i = 0; i < list.length; ++i) {
        var item = list[i]
        if (!item || !item.enabled || !isValidCardId(item.id))
            continue
        var size = isValidSize(item.size) ? item.size : "normal"
        var width = Math.min(cols, spanFor(size, cols))
        var height = rowsFor(size)
        var placed = null
        for (var row = 0; placed === null; ++row) {
            ensureRow(row)
            for (var col = 0; col <= cols - width; ++col) {
                if (fits(row, col, width, height)) {
                    placed = { row: row, col: col, cols: width, rows: height }
                    break
                }
            }
        }
        ensureRow(placed.row + height - 1)
        for (var rr = placed.row; rr < placed.row + height; ++rr) {
            for (var cc = placed.col; cc < placed.col + width; ++cc)
                occ[rr][cc] = true
        }
        positions[item.id] = placed
        order.push(item.id)
        rowCount = Math.max(rowCount, placed.row + height)
    }

    return {
        positions: positions,
        rowCount: rowCount,
        columns: cols,
        order: order
    }
}

function indexOf(items, id) {
    var list = Array.isArray(items) ? items : []
    for (var i = 0; i < list.length; ++i) {
        if (list[i] && list[i].id === id)
            return i
    }
    return -1
}

function moveItem(items, movedId, targetId, after) {
    var list = normalizeItems(items)
    var from = indexOf(list, movedId)
    if (from < 0)
        return list
    var moved = list[from]
    list.splice(from, 1)
    if (!targetId || targetId === movedId) {
        list.push(moved)
        return list
    }
    var targetIndex = indexOf(list, targetId)
    if (targetIndex < 0) {
        list.push(moved)
        return list
    }
    if (after)
        targetIndex += 1
    list.splice(targetIndex, 0, moved)
    return list
}

function moveBy(items, id, delta) {
    var list = normalizeItems(items)
    var from = indexOf(list, id)
    if (from < 0)
        return list
    var to = from + (Number(delta) < 0 ? -1 : 1)
    if (to < 0 || to >= list.length)
        return list
    var tmp = list[from]
    list[from] = list[to]
    list[to] = tmp
    return list
}
