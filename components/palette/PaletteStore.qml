import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// Separate, non-critical storage for palette history and favorites.
// Failure to read or write this file must never disable the palette itself.
QtObject {
    id: root

    readonly property string storagePath: Quickshell.shellDir + "/palette.json"
    readonly property int maxFavorites: 64
    readonly property int maxHistory: 50

    property var favorites: []
    property var history: []
    property bool available: true
    property string lastErrorKey: ""
    property var lastErrorParams: ({})
    property string lastErrorRaw: ""
    readonly property string lastError: root.lastErrorKey.length > 0
        ? I18n.t(root.lastErrorKey, root.lastErrorParams)
        : root.lastErrorRaw
    property bool ready: false

    property bool _dirty: false

    property FileView file: FileView {
        path: root.storagePath
        blockLoading: true
        atomicWrites: true
        printErrors: false

        onLoaded: root.loadFromText(text())
        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound) {
                root.ready = true
                return
            }
            root.available = false
            root.setLastErrorRaw("palette.json: " + FileViewError.toString(error))
            root.ready = true
        }
        onSaved: {
            root.available = true
            root.clearLastError()
        }
        onSaveFailed: function(error) {
            root.available = false
            root.setLastErrorRaw("palette.json: " + FileViewError.toString(error))
        }
    }

    property Timer saveTimer: Timer {
        interval: 500
        repeat: false
        onTriggered: root.flush()
    }

    function clearLastError() {
        root.lastErrorKey = ""
        root.lastErrorParams = ({})
        root.lastErrorRaw = ""
    }

    function setLastErrorKey(key, params) {
        root.lastErrorKey = String(key || "")
        root.lastErrorParams = params || ({})
        root.lastErrorRaw = ""
    }

    function setLastErrorRaw(message) {
        root.lastErrorKey = ""
        root.lastErrorParams = ({})
        root.lastErrorRaw = String(message || "")
    }

    function validId(value) {
        return typeof value === "string"
                && value.length > 0
                && value.length <= 200
    }

    function uniqueIds(list, limit) {
        var out = []
        if (!Array.isArray(list))
            return out
        for (var i = 0; i < list.length && out.length < limit; ++i) {
            var value = list[i]
            if (root.validId(value) && out.indexOf(value) < 0)
                out.push(value)
        }
        return out
    }

    function loadFromText(raw) {
        var data = {}
        try {
            var parsed = JSON.parse(String(raw || "{}"))
            if (parsed && typeof parsed === "object")
                data = parsed
        } catch (error) {
            root.available = false
            root.setLastErrorKey("palette.palettestore.palette_json_corrupted_json")
        }
        root.favorites = root.uniqueIds(data.favorites, root.maxFavorites)
        root.history = root.uniqueIds(data.history, root.maxHistory)
        root.ready = true
    }

    function isFavorite(id) {
        return root.validId(id) && root.favorites.indexOf(id) >= 0
    }

    // Returns true when the id is now in favorites.
    function toggleFavorite(id) {
        if (!root.validId(id))
            return false
        var index = root.favorites.indexOf(id)
        var copy = root.favorites.slice()
        var added = false
        if (index >= 0) {
            copy.splice(index, 1)
        } else {
            copy.unshift(id)
            added = true
        }
        root.favorites = copy.slice(0, root.maxFavorites)
        root.scheduleSave()
        return added
    }

    function record(id) {
        if (!root.validId(id))
            return
        if (root.history.length > 0 && root.history[0] === id)
            return
        var copy = [id]
        for (var i = 0; i < root.history.length; ++i) {
            if (root.history[i] !== id)
                copy.push(root.history[i])
            if (copy.length >= root.maxHistory)
                break
        }
        root.history = copy
        root.scheduleSave()
    }

    function scheduleSave() {
        if (!root.ready)
            return
        root._dirty = true
        saveTimer.restart()
    }

    function flush() {
        if (!root.ready || !root._dirty)
            return
        var payload = {
            version: 1,
            favorites: root.favorites.slice(0, root.maxFavorites),
            history: root.history.slice(0, root.maxHistory)
        }
        try {
            root.file.setText(JSON.stringify(payload, null, 2))
            root._dirty = false
        } catch (error) {
            root.available = false
            root.setLastErrorRaw("palette.json: " + String(error))
        }
    }
}
