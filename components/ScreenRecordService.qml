pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// ScreenRecordService — single source of truth for Wayland screen recording
// across RadialPieMenu, Smart Capsule (LiveActivityService), ControlCenter,
// KeystrokeOverlay auto-enable, and IPC (`quickshell ipc call record ...`).
//
// Zero idle overhead:
//   • No startup subprocesses (backend detection runs lazily on demand).
//   • Elapsed timer runs strictly while `recording === true`.
// ============================================================================
QtObject {
    id: root

    property bool recording: false
    property bool busy: false
    property int elapsedSec: 0
    property string currentFile: ""
    property string currentDir: ""
    property int lastSizeBytes: 0
    property string backend: ""
    property string lastError: ""

    // Lazy capability snapshot (populated on Settings open or detect())
    property bool detected: false
    property bool hasGsr: false
    property bool hasWf: false
    property bool hasSlurp: false
    property string autoBackend: ""
    property string defaultDir: ""
    property string focusedOutput: ""
    property bool pickingDir: false

    readonly property bool hasAnyBackend: root.hasGsr || root.hasWf
    readonly property string effectiveSaveDir: {
        var custom = String(Config.screenRecordSaveDir || "").trim()
        if (custom.length > 0)
            return custom
        if (root.defaultDir.length > 0)
            return root.defaultDir
        var home = String(Quickshell.env("HOME") || "")
        return home.length > 0 ? (home + "/Videos/Recordings") : ""
    }

    signal recordingSaved(string filePath, string dirPath, int sizeBytes)
    signal recordingFailed(string message)

    property string _actionBuf: ""
    property string _detectBuf: ""
    property string _pickBuf: ""

    function formatElapsed(sec) {
        var s = Math.max(0, Math.floor(Number(sec) || 0))
        var m = Math.floor(s / 60)
        var r = s % 60
        return (m < 10 ? "0" : "") + m + ":" + (r < 10 ? "0" : "") + r
    }

    function _basename(path) {
        var s = String(path || "")
        var idx = s.lastIndexOf("/")
        return idx >= 0 ? s.slice(idx + 1) : s
    }

    function _dirname(path) {
        var s = String(path || "")
        var idx = s.lastIndexOf("/")
        return idx > 0 ? s.slice(0, idx) : s
    }

    function _scriptPath() {
        return Quickshell.shellDir + "/scripts/screen_record.sh"
    }

    function _runAction(action) {
        if (actionProc.running)
            return false
        var act = String(action || "status").trim().toLowerCase()
        root._actionBuf = ""
        root.busy = true
        var cmd = ["bash", root._scriptPath(), act]
        if (act === "start" || act === "toggle") {
            cmd.push("--dir", String(Config.screenRecordSaveDir || ""))
            cmd.push("--fps", String(Config.screenRecordFps))
            cmd.push("--audio", Config.screenRecordAudio ? "1" : "0")
            cmd.push("--mic", Config.screenRecordMic ? "1" : "0")
            cmd.push("--mode", String(Config.screenRecordCaptureMode || "screen"))
            cmd.push("--backend", String(Config.screenRecordBackend || "auto"))
        }
        actionProc.command = cmd
        actionProc.running = true
        return true
    }

    function toggle()  { return _runAction("toggle") }
    function start()   { return _runAction("start") }
    function stop()    { return _runAction("stop") }
    function refresh() { return _runAction("status") }

    function detect() {
        if (detectProc.running)
            return
        root._detectBuf = ""
        detectProc.command = ["bash", root._scriptPath(), "detect"]
        detectProc.running = true
    }

    function pickFolder() {
        if (pickProc.running)
            return
        root._pickBuf = ""
        root.pickingDir = true
        pickProc.command = ["bash", root._scriptPath(), "pick-dir", "--dir", String(Config.screenRecordSaveDir || "")]
        pickProc.running = true
    }

    function openFolder(dirPath) {
        var target = String(dirPath || root.effectiveSaveDir || "").trim()
        if (target.length === 0)
            return
        if (target === "~")
            target = String(Quickshell.env("HOME") || "")
        else if (target.indexOf("~/") === 0)
            target = String(Quickshell.env("HOME") || "") + target.slice(1)
        if (target.length === 0)
            return
        openFolderProc.command = ["sh", "-c", "mkdir -p \"$1\" && exec xdg-open \"$1\"", "_", target]
        openFolderProc.running = true
    }

    function _applyActionResult(res) {
        if (!res || typeof res !== "object")
            return
        if (res.cancelled === true) {
            root.lastError = ""
            return
        }

        var wasRecording = root.recording
        var nowRecording = res.recording === true
        root.recording = nowRecording
        root.elapsedSec = nowRecording ? Math.max(0, Number(res.elapsedSec || 0)) : 0
        if (res.file !== undefined && String(res.file).length > 0)
            root.currentFile = String(res.file)
        if (res.dir !== undefined && String(res.dir).length > 0)
            root.currentDir = String(res.dir)
        else if (root.currentFile.length > 0)
            root.currentDir = root._dirname(root.currentFile)
        if (res.backend !== undefined && String(res.backend).length > 0)
            root.backend = String(res.backend)
        if (res.sizeBytes !== undefined)
            root.lastSizeBytes = Math.max(0, Number(res.sizeBytes || 0))

        if (res.ok === false) {
            var errMsg = String(res.message || res.error || I18n.t("screenRecord.err_unknown"))
            root.lastError = errMsg
            LiveActivityService.start({
                id: "screen-record",
                title: I18n.t("screenRecord.err_title"),
                detail: errMsg,
                glyph: "󰅙",
                tint: String(Theme.accentRed),
                persistent: false,
                failed: true,
                ttlMs: 6500,
                source: "recorder",
                actions: []
            })
            root.recordingFailed(errMsg)
            return
        }

        root.lastError = ""

        if (nowRecording) {
            LiveActivityService.start({
                id: "screen-record",
                title: I18n.t("piemenu.recording_title"),
                detail: root.formatElapsed(root.elapsedSec),
                glyph: "󰑊",
                tint: String(Theme.accentRed),
                persistent: true,
                source: "recorder",
                actions: [{ id: "stop", label: I18n.t("piemenu.stop"), icon: "󰓛" }],
                onAction: function(actionId) {
                    if (actionId === "stop")
                        root.stop()
                }
            })
        } else if (wasRecording && root.currentFile.length > 0) {
            var savedDir = root.currentDir.length > 0 ? root.currentDir : root._dirname(root.currentFile)
            LiveActivityService.registerActionHandler("screen-record", function(actionId) {
                if (actionId === "open-dir")
                    root.openFolder(savedDir)
            })
            LiveActivityService.finish("screen-record", {
                title: I18n.t("piemenu.recording_saved"),
                detail: root._basename(root.currentFile),
                glyph: "󰕧",
                tint: String(Theme.accentGreen),
                persistent: false,
                actions: [{ id: "open-dir", label: I18n.t("screenRecord.open_folder"), icon: "󰉋" }]
            })
            root.recordingSaved(root.currentFile, savedDir, root.lastSizeBytes)
        } else if (!nowRecording) {
            LiveActivityService.dismiss("screen-record")
        }
    }

    property Process _actionProc: Process {
        id: actionProc
        stdout: SplitParser {
            onRead: function(line) { root._actionBuf += line + "\n" }
        }
        onExited: function(code) {
            root.busy = false
            var raw = root._actionBuf.trim()
            root._actionBuf = ""
            if (raw.length > 0) {
                try {
                    root._applyActionResult(JSON.parse(raw))
                    return
                } catch (e) {
                    console.warn("ScreenRecordService: JSON parse error:", e)
                }
            }
            if (code !== 0) {
                root.recording = false
                root.lastError = I18n.t("screenRecord.err_unknown")
                root.recordingFailed(root.lastError)
            }
        }
    }

    property Process _detectProc: Process {
        id: detectProc
        stdout: SplitParser {
            onRead: function(line) { root._detectBuf += line + "\n" }
        }
        onExited: function() {
            var raw = root._detectBuf.trim()
            root._detectBuf = ""
            if (raw.length > 0) {
                try {
                    var parsed = JSON.parse(raw)
                    if (parsed && parsed.ok) {
                        root.detected = true
                        root.hasGsr = parsed.hasGsr === true
                        root.hasWf = parsed.hasWf === true
                        root.hasSlurp = parsed.hasSlurp === true
                        root.autoBackend = String(parsed.autoBackend || "")
                        root.defaultDir = String(parsed.defaultDir || "")
                        root.focusedOutput = String(parsed.focusedOutput || "")
                    }
                } catch (e) {
                    console.warn("ScreenRecordService: detect JSON parse error:", e)
                }
            }
        }
    }

    property Process _pickProc: Process {
        id: pickProc
        stdout: SplitParser {
            onRead: function(line) { root._pickBuf += line + "\n" }
        }
        onExited: function() {
            root.pickingDir = false
            var raw = root._pickBuf.trim()
            root._pickBuf = ""
            if (raw.length > 0) {
                try {
                    var parsed = JSON.parse(raw)
                    if (parsed && parsed.ok && parsed.dir) {
                        Config.setProp("ScreenRecord.saveDir", String(parsed.dir))
                    }
                } catch (e) {
                    console.warn("ScreenRecordService: pick-dir JSON parse error:", e)
                }
            }
        }
    }

    property Process _openFolderProc: Process {
        id: openFolderProc
    }

    // Runs strictly while recording === true (0.0% idle CPU otherwise)
    property Timer _tickTimer: Timer {
        interval: 1000
        repeat: true
        running: root.recording
        onTriggered: {
            root.elapsedSec++
            LiveActivityService.update("screen-record", {
                detail: root.formatElapsed(root.elapsedSec)
            })
        }
    }
}
