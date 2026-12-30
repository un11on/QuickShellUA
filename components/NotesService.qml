pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// NotesService — сервіс збереження нотаток у ~/.local/share/quickshell/notes/
// (індекс index.json + окремі файли <id>.md).
//
// Жодних особистих текстів у settings.json. Автозбереження через 400 мс після
// останньої зміни (debounce Timer, repeat: false → 0.0% CPU у простої).
// ============================================================================
QtObject {
    id: root

    readonly property string notesDir: {
        var explicitData = String(Quickshell.env("QSUA_DATA_DIR") || "").trim()
        if (explicitData.length > 0)
            return Paths.dataDir + "/notes"
        var xdg = Quickshell.env("XDG_DATA_HOME")
        var base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.local/share")
        return base + "/quickshell/notes"
    }

    property var notes: []          // [{ id, title, pinned, updatedAt }]
    property string activeId: ""
    property string activeTitle: ""
    property string activeContent: ""
    property int fontSize: 13
    property bool saving: false
    property bool loaded: false

    // Live statistics for status bar
    readonly property int charCount: root.activeContent.length
    readonly property int wordCount: {
        var t = root.activeContent.trim()
        if (t === "") return 0
        return t.split(/\s+/).length
    }
    readonly property var taskStats: {
        var lines = root.activeContent.split("\n")
        var total = 0
        var done = 0
        for (var i = 0; i < lines.length; ++i) {
            var m = /^\s*[-*]\s+\[([ xX])\]/.exec(lines[i])
            if (m) {
                total++
                if (m[1].toLowerCase() === "x")
                    done++
            }
        }
        return { done: done, total: total }
    }

    function _sortedNotes(list) {
        var copy = list.slice()
        copy.sort(function(a, b) {
            if ((a.pinned === true) !== (b.pinned === true))
                return a.pinned === true ? -1 : 1
            return Number(b.updatedAt || 0) - Number(a.updatedAt || 0)
        })
        return copy
    }

    function setFontSize(sz) {
        var clamped = Math.max(11, Math.min(22, Number(sz) || 13))
        if (clamped === root.fontSize)
            return
        root.fontSize = clamped
        root._scheduleIndexSave()
    }

    function createNote() {
        root.flushSave()
        var id = "n" + Date.now().toString(36) + Math.floor(Math.random() * 1000).toString(36)
        var now = Date.now()
        var item = {
            id: id,
            title: I18n.t("sidepanel.notes.untitled"),
            pinned: false,
            updatedAt: now
        }
        var next = [item].concat(root.notes)
        root.notes = root._sortedNotes(next)
        root.activeId = id
        root.activeTitle = item.title
        root.activeContent = ""
        root._saveNow(id, "", true)
    }

    function selectNote(id) {
        var target = String(id || "")
        if (target === "" || target === root.activeId)
            return
        root.flushSave()
        for (var i = 0; i < root.notes.length; ++i) {
            if (root.notes[i].id === target) {
                root.activeId = target
                root.activeTitle = String(root.notes[i].title || "")
                root.activeContent = ""
                root._loadNote(target)
                root._scheduleIndexSave()
                return
            }
        }
    }

    function updateTitle(newTitle) {
        if (root.activeId === "")
            return
        var t = String(newTitle || "")
        root.activeTitle = t
        var now = Date.now()
        var list = []
        for (var i = 0; i < root.notes.length; ++i) {
            var n = root.notes[i]
            if (n.id === root.activeId) {
                list.push({
                    id: n.id,
                    title: t.trim() === "" ? I18n.t("sidepanel.notes.untitled") : t,
                    pinned: n.pinned === true,
                    updatedAt: now
                })
            } else {
                list.push(n)
            }
        }
        root.notes = root._sortedNotes(list)
        root.saving = true
        debounceTimer.restart()
    }

    function updateContent(newContent) {
        if (root.activeId === "")
            return
        var c = String(newContent === undefined || newContent === null ? "" : newContent)
        if (c === root.activeContent)
            return
        root.activeContent = c
        var now = Date.now()
        var list = []
        for (var i = 0; i < root.notes.length; ++i) {
            var n = root.notes[i]
            if (n.id === root.activeId) {
                list.push({
                    id: n.id,
                    title: n.title,
                    pinned: n.pinned === true,
                    updatedAt: now
                })
            } else {
                list.push(n)
            }
        }
        root.notes = root._sortedNotes(list)
        root.saving = true
        debounceTimer.restart()
    }

    function togglePin(id) {
        var target = String(id || root.activeId)
        if (target === "")
            return
        var list = []
        for (var i = 0; i < root.notes.length; ++i) {
            var n = root.notes[i]
            if (n.id === target) {
                list.push({
                    id: n.id,
                    title: n.title,
                    pinned: !(n.pinned === true),
                    updatedAt: n.updatedAt
                })
            } else {
                list.push(n)
            }
        }
        root.notes = root._sortedNotes(list)
        root._scheduleIndexSave()
    }

    function isPinned(id) {
        var target = String(id || root.activeId)
        for (var i = 0; i < root.notes.length; ++i)
            if (root.notes[i].id === target)
                return root.notes[i].pinned === true
        return false
    }

    function deleteNote(id) {
        var target = String(id || root.activeId)
        if (target === "")
            return
        debounceTimer.stop()
        var list = []
        for (var i = 0; i < root.notes.length; ++i)
            if (root.notes[i].id !== target)
                list.push(root.notes[i])
        DaemonService.request("notes", "delete", { argv: [root.notesDir, target] })

        if (list.length === 0) {
            root.notes = []
            root.activeId = ""
            root.activeTitle = ""
            root.activeContent = ""
            root.createNote()
            return
        }
        root.notes = root._sortedNotes(list)
        if (root.activeId === target) {
            var next = root.notes[0]
            root.activeId = next.id
            root.activeTitle = next.title
            root.activeContent = ""
            root._loadNote(next.id)
        }
        root._scheduleIndexSave()
    }

    // Toggle `- [ ]` <-> `- [x]` on a specific 0-based line index
    function toggleTaskLine(lineIdx) {
        var lines = root.activeContent.split("\n")
        if (lineIdx < 0 || lineIdx >= lines.length)
            return
        var line = lines[lineIdx]
        if (/^(\s*[-*]\s+\[) (\])/.test(line))
            lines[lineIdx] = line.replace(/^(\s*[-*]\s+\[) (\])/, "$1x$2")
        else if (/^(\s*[-*]\s+\[)[xX](\])/.test(line))
            lines[lineIdx] = line.replace(/^(\s*[-*]\s+\[)[xX](\])/, "$1 $2")
        else
            return
        root.updateContent(lines.join("\n"))
    }

    function flushSave() {
        if (debounceTimer.running) {
            debounceTimer.stop()
            if (root.activeId !== "")
                root._saveNow(root.activeId, root.activeContent, true)
        }
    }

    function _indexPayload() {
        return JSON.stringify({
            version: 1,
            activeId: root.activeId,
            fontSize: root.fontSize,
            notes: root.notes
        })
    }

    function _scheduleIndexSave() {
        root._saveNow("", "", true)
    }

    property var _saveQueue: []
    function _saveNow(noteId, content, writeIndex) {
        root._saveQueue.push({
            noteId: String(noteId || ""),
            content: String(content === undefined ? "" : content),
            indexJson: writeIndex ? root._indexPayload() : ""
        })
        root._drainSaveQueue()
    }

    property bool _saveInFlight: false

    function _drainSaveQueue() {
        if (root._saveInFlight || root._saveQueue.length === 0)
            return
        var job = root._saveQueue.shift()
        root._saveInFlight = true
        var payload = JSON.stringify({
            dir: root.notesDir,
            noteId: job.noteId,
            content: job.content,
            indexJson: job.indexJson
        }) + "\n"
        DaemonService.request("notes", "save", { stdin: payload }, function() {
            root._saveInFlight = false
            if (root._saveQueue.length > 0)
                root._drainSaveQueue()
            else if (!debounceTimer.running)
                root.saving = false
        }, 6000)
    }

    function _loadNote(noteId) {
        DaemonService.request("notes", "read", { argv: [root.notesDir, String(noteId || "")] }, function(ok, resp) {
            if (String(noteId || "") === root.activeId && ok && resp) {
                var txt = (resp.data !== undefined && resp.data !== null) ? String(resp.data) : ""
                root.activeContent = txt
            }
        }, 5000)
    }

    function _initNotes() {
        DaemonService.request("notes", "init", { argv: [root.notesDir] }, function(ok, resp) {
            root.loaded = true
            try {
                var raw = (ok && resp && resp.data !== undefined) ? resp.data : {}
                var res = (typeof raw === "string") ? JSON.parse(raw || "{}") : raw
                var d = res.data || {}
                var list = Array.isArray(d.notes) ? d.notes : []
                root.fontSize = Math.max(11, Math.min(22, Number(d.fontSize) || 13))
                if (list.length === 0) {
                    var id = "n" + Date.now().toString(36)
                    var starter = {
                        id: id,
                        title: I18n.t("sidepanel.notes.welcome_title"),
                        pinned: true,
                        updatedAt: Date.now()
                    }
                    var body = "# " + starter.title + "\n\n"
                        + "- [x] " + I18n.t("sidepanel.notes.welcome_task1") + "\n"
                        + "- [ ] " + I18n.t("sidepanel.notes.welcome_task2") + "\n"
                    root.notes = [starter]
                    root.activeId = id
                    root.activeTitle = starter.title
                    root.activeContent = body
                    root._saveNow(id, body, true)
                    return
                }
                root.notes = root._sortedNotes(list)
                var aid = String(res.activeId || root.notes[0].id)
                root.activeId = aid
                var foundTitle = ""
                for (var i = 0; i < root.notes.length; ++i)
                    if (root.notes[i].id === aid)
                        foundTitle = String(root.notes[i].title || "")
                root.activeTitle = foundTitle
                root.activeContent = String(res.content || "")
            } catch (e) {
                root.createNote()
            }
        }, 6000)
    }

    property Timer debounceTimer: Timer {
        interval: 400
        repeat: false
        onTriggered: {
            if (root.activeId !== "")
                root._saveNow(root.activeId, root.activeContent, true)
            else
                root.saving = false
        }
    }

    property Connections _daemonReadyConn: Connections {
        target: DaemonService
        function onDaemonReady() {
            if (!root.loaded)
                root._initNotes()
        }
    }

    Component.onCompleted: {
        if (DaemonService.ready)
            root._initNotes()
    }
}
