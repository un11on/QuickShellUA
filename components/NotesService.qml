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
                loadNoteProc.noteId = target
                loadNoteProc.running = true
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
        deleteProc.noteId = target
        deleteProc.running = true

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
            loadNoteProc.noteId = next.id
            loadNoteProc.running = true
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

    function _drainSaveQueue() {
        if (saveProc.running || root._saveQueue.length === 0)
            return
        var job = root._saveQueue.shift()
        saveProc.jobPayload = JSON.stringify({
            dir: root.notesDir,
            noteId: job.noteId,
            content: job.content,
            indexJson: job.indexJson
        })
        saveProc.running = true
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

    // Initial load of index.json + active note
    property Process initProc: Process {
        command: [
            "python3", "-c",
            "import json, os, sys\n" +
            "d = sys.argv[1]\n" +
            "os.makedirs(d, mode=0o700, exist_ok=True)\n" +
            "idx_p = os.path.join(d, 'index.json')\n" +
            "data = {'notes': [], 'activeId': '', 'fontSize': 13}\n" +
            "if os.path.isfile(idx_p):\n" +
            "    try:\n" +
            "        data = json.load(open(idx_p, 'r', encoding='utf-8'))\n" +
            "    except Exception:\n" +
            "        pass\n" +
            "aid = data.get('activeId', '')\n" +
            "notes = data.get('notes', [])\n" +
            "if not aid and notes:\n" +
            "    aid = notes[0].get('id', '')\n" +
            "content = ''\n" +
            "if aid:\n" +
            "    np = os.path.join(d, os.path.basename(aid) + '.md')\n" +
            "    if os.path.isfile(np):\n" +
            "        content = open(np, 'r', encoding='utf-8', errors='replace').read()\n" +
            "print(json.dumps({'data': data, 'activeId': aid, 'content': content}))\n",
            root.notesDir
        ]
        stdout: StdioCollector { id: initOut; waitForEnd: true }
        onExited: {
            root.loaded = true
            try {
                var res = JSON.parse(String(initOut.text || "{}"))
                var d = res.data || {}
                var list = Array.isArray(d.notes) ? d.notes : []
                root.fontSize = Math.max(11, Math.min(22, Number(d.fontSize) || 13))
                if (list.length === 0) {
                    // Create welcome starter note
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
        }
    }

    property Process loadNoteProc: Process {
        property string noteId: ""
        command: [
            "python3", "-c",
            "import os, sys\n" +
            "p = os.path.join(sys.argv[1], os.path.basename(sys.argv[2]) + '.md')\n" +
            "if os.path.isfile(p):\n" +
            "    sys.stdout.write(open(p, 'r', encoding='utf-8', errors='replace').read())\n",
            root.notesDir, loadNoteProc.noteId
        ]
        stdout: StdioCollector { id: loadOut; waitForEnd: true }
        onExited: {
            if (loadNoteProc.noteId === root.activeId)
                root.activeContent = String(loadOut.text || "")
        }
    }

    property Process saveProc: Process {
        property string jobPayload: ""
        stdinEnabled: true
        command: [
            "python3", "-c",
            "import json, os, sys\n" +
            "job = json.loads(sys.stdin.readline())\n" +
            "d = job['dir']\n" +
            "os.makedirs(d, mode=0o700, exist_ok=True)\n" +
            "nid = os.path.basename(job.get('noteId', ''))\n" +
            "if nid:\n" +
            "    p = os.path.join(d, nid + '.md')\n" +
            "    tmp = p + '.tmp'\n" +
            "    with open(tmp, 'w', encoding='utf-8') as f:\n" +
            "        f.write(job.get('content', ''))\n" +
            "    os.replace(tmp, p)\n" +
            "idx = job.get('indexJson', '')\n" +
            "if idx:\n" +
            "    ip = os.path.join(d, 'index.json')\n" +
            "    itmp = ip + '.tmp'\n" +
            "    with open(itmp, 'w', encoding='utf-8') as f:\n" +
            "        f.write(idx)\n" +
            "    os.replace(itmp, ip)\n"
        ]
        onStarted: {
            write(saveProc.jobPayload + "\n")
        }
        onExited: {
            saveProc.jobPayload = ""
            if (root._saveQueue.length > 0)
                root._drainSaveQueue()
            else if (!debounceTimer.running)
                root.saving = false
        }
    }

    property Process deleteProc: Process {
        property string noteId: ""
        command: [
            "python3", "-c",
            "import os, sys\n" +
            "p = os.path.join(sys.argv[1], os.path.basename(sys.argv[2]) + '.md')\n" +
            "try:\n" +
            "    os.remove(p)\n" +
            "except FileNotFoundError:\n" +
            "    pass\n",
            root.notesDir, deleteProc.noteId
        ]
    }

    Component.onCompleted: initProc.running = true
}
