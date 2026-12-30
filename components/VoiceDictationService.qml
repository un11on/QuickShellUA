pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// ============================================================================
// VoiceDictationService — локальне розпізнавання голосу через whisper.cpp
// (`whisper-cli`) для нотаток Super+S та буфера обміну.
// 0.0% idle CPU/GPU: pw-record і whisper-cli запускаються виключно по кліку,
// WAV у $XDG_RUNTIME_DIR/qsua/voice_note.wav видаляється одразу після обробки.
// ============================================================================
QtObject {
    id: root

    property string state: "idle" // "idle" | "recording" | "transcribing" | "error"
    property int elapsedSec: 0
    property string statusHint: ""
    property bool needsInstall: false
    property bool installing: false
    property int installProgress: 0
    property string installStatus: ""
    property string lastTranscript: ""
    property string _target: "notes"
    property string _resolvedBin: ""
    property string _resolvedModel: ""
    property string _probeOut: ""
    property string _whisperOut: ""
    property string _whisperErr: ""
    property string _installErr: ""

    readonly property bool recording: state === "recording"
    readonly property bool transcribing: state === "transcribing"
    readonly property bool busy: recording || transcribing

    readonly property string elapsedFormatted: {
        var s = Math.max(0, root.elapsedSec)
        var mins = Math.floor(s / 60)
        var secs = s % 60
        return mins + ":" + (secs < 10 ? "0" + secs : String(secs))
    }

    signal transcriptReady(string text, string target)

    function _wavPath() {
        var rt = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
        return rt + "/qsua/voice_note.wav"
    }

    function _cleanTranscript(raw) {
        var s = String(raw || "")
        s = s.replace(/\[BLANK_AUDIO\]/gi, " ")
        s = s.replace(/\[MUSIC\]/gi, " ")
        s = s.replace(/\(silence\)/gi, " ")
        s = s.replace(/\r\n/g, "\n")
        s = s.replace(/[ \t]+/g, " ")
        s = s.replace(/\n{3,}/g, "\n\n")
        return s.trim()
    }

    // Runs ONLY while recording (0% idle CPU otherwise); safety cap = 120s
    property Timer _elapsedTimer: Timer {
        interval: 1000
        repeat: true
        running: root.recording
        onTriggered: {
            root.elapsedSec += 1
            if (root.elapsedSec >= 120)
                root.stopAndTranscribe()
        }
    }

    // Step 1: Resolve whisper binary + ggml-*.bin model on demand
    property Process _probeProc: Process {
        stdout: SplitParser {
            onRead: function(line) { root._probeOut += line + "\n" }
        }
        onExited: function(code) {
            var lines = root._probeOut.trim().split("\n")
            root._probeOut = ""
            var bin = (lines.length > 0 ? lines[0].trim() : "")
            var model = (lines.length > 1 ? lines[1].trim() : "")
            if (code !== 0 || !bin) {
                root.state = "error"
                root.needsInstall = true
                root.statusHint = I18n.t("voice.missing_bin")
                return
            }
            if (!model) {
                root.state = "error"
                root.needsInstall = true
                root.statusHint = I18n.t("voice.missing_model")
                return
            }
            root.needsInstall = false
            root._resolvedBin = bin
            root._resolvedModel = model
            root._beginRecording()
        }
    }

    // Step 2: Record 16kHz mono s16 WAV via pw-record
    property Process _recordProc: Process {
        onExited: {
            if (root.state === "transcribing") {
                root._beginTranscribe()
            } else {
                root._cleanupWav()
            }
        }
    }

    // Step 3: Run whisper-cli and immediately remove temporary WAV
    property Process _whisperProc: Process {
        stdout: SplitParser {
            onRead: function(line) { root._whisperOut += line + "\n" }
        }
        stderr: SplitParser {
            onRead: function(line) { root._whisperErr += line + "\n" }
        }
        onExited: function(code) {
            root._cleanupWav()
            var cleaned = root._cleanTranscript(root._whisperOut)
            var err = root._whisperErr.trim()
            root._whisperOut = ""
            root._whisperErr = ""

            if (code !== 0 && cleaned.length === 0) {
                root.state = "error"
                root.statusHint = err.length > 0 ? err.split("\n")[0] : I18n.t("voice.failed")
                return
            }
            root.state = "idle"
            root.elapsedSec = 0
            if (cleaned.length > 0) {
                root.lastTranscript = cleaned
                if (root._target === "clipboard")
                    Quickshell.clipboardText = cleaned
                root.transcriptReady(cleaned, root._target)
            } else {
                root.statusHint = I18n.t("voice.empty_result")
            }
        }
    }

    function _cleanupWav() {
        Quickshell.execDetached(["rm", "-f", root._wavPath()])
    }

    function _beginRecording() {
        var wav = root._wavPath()
        root.elapsedSec = 0
        root.statusHint = ""
        root.state = "recording"
        _recordProc.command = [
            "sh", "-c",
            "mkdir -p \"$(dirname \"$1\")\" && rm -f \"$1\" && exec pw-record --format s16 --rate 16000 --channels 1 \"$1\"",
            "_", wav
        ]
        _recordProc.running = true
    }

    function _beginTranscribe() {
        var wav = root._wavPath()
        var lang = String(Config.voiceLanguage || "auto").trim()
        if (!lang) lang = "auto"
        root._whisperOut = ""
        root._whisperErr = ""
        _whisperProc.command = [
            "sh", "-c",
            "trap 'rm -f \"$2\"' EXIT; \"$1\" -m \"$3\" -f \"$2\" -l \"$4\" --no-timestamps",
            "_", root._resolvedBin, wav, root._resolvedModel, lang
        ]
        _whisperProc.running = true
    }

    function start(target) {
        if (root.busy)
            return false
        root._target = String(target || "notes")
        root.statusHint = ""
        root._probeOut = ""
        var cfgBin = String(Config.voiceWhisperBin || "").trim()
        var cfgModel = String(Config.voiceModelPath || "").trim()
        _probeProc.command = [
            "sh", "-c",
            "BIN=\"$1\"; "
            + "if [ -n \"$BIN\" ]; then BIN=$(command -v \"$BIN\" 2>/dev/null || ([ -x \"$BIN\" ] && printf '%s' \"$BIN\")); "
            + "else "
            + "  if [ -x \"$HOME/.local/bin/whisper-cli\" ]; then BIN=\"$HOME/.local/bin/whisper-cli\"; "
            + "  else for c in whisper-cli whisper-cpp whisper; do BIN=$(command -v \"$c\" 2>/dev/null); [ -n \"$BIN\" ] && break; done; fi; "
            + "fi; "
            + "MOD=\"$2\"; WHISPER_DATA=\"$3\"; "
            + "if [ -z \"$MOD\" ] || [ ! -f \"$MOD\" ]; then MOD=\"\"; "
            + "for d in \"$WHISPER_DATA\" \"$HOME/.local/share/quickshellua/whisper\" \"$HOME/.local/share/whisper\" \"$HOME/.cache/whisper\" \"/usr/share/whisper.cpp\"; do "
            + "  if [ -n \"$d\" ] && [ -d \"$d\" ]; then for f in \"$d\"/ggml-*.bin; do [ -f \"$f\" ] && MOD=\"$f\" && break; done; fi; "
            + "  [ -n \"$MOD\" ] && break; "
            + "done; fi; "
            + "printf '%s\\n%s\\n' \"$BIN\" \"$MOD\"",
            "_", cfgBin, cfgModel, Paths.whisperModelDir
        ]
        _probeProc.running = true
        return true
    }

    function stopAndTranscribe() {
        if (!root.recording)
            return
        root.state = "transcribing"
        if (_recordProc.running) {
            // Send SIGINT to pw-record so WAV header is flushed cleanly
            Quickshell.execDetached(["pkill", "-INT", "-f", root._wavPath()])
        } else {
            root._beginTranscribe()
        }
    }

    function toggle(target) {
        if (root.recording) {
            root.stopAndTranscribe()
            return false
        }
        if (root.transcribing)
            return false
        return root.start(target)
    }

    function cancel() {
        if (_recordProc.running)
            _recordProc.running = false
        if (_whisperProc.running)
            _whisperProc.running = false
        root.state = "idle"
        root.elapsedSec = 0
        root._cleanupWav()
    }

    // Rootless auto-installer for whisper-cli + ggml-base.bin with Smart Capsule progress
    property Process _installProc: Process {
        command: [
            "env",
            "QSUA_IMMUTABLE=" + (Paths.immutable ? "1" : "0"),
            "QSUA_DATA_DIR=" + Paths.dataDir,
            "bash",
            Quickshell.shellDir + "/scripts/install_whisper.sh"
        ]
        stdout: SplitParser {
            onRead: function(line) {
                var s = String(line || "").trim()
                if (s.indexOf("STAGE:") === 0) {
                    var parts = s.split(":")
                    if (parts.length >= 4) {
                        var pct = Math.max(0, Math.min(100, parseInt(parts[2], 10) || 0))
                        var msg = parts.slice(3).join(":")
                        root.installProgress = pct
                        root.installStatus = msg
                        LiveActivityService.update("whisper-install", {
                            detail: msg,
                            progress: pct / 100.0
                        })
                    }
                }
            }
        }
        stderr: SplitParser {
            onRead: function(line) {
                if (line && line.trim())
                    root._installErr = line.trim()
            }
        }
        onExited: function(code) {
            root.installing = false
            if (code === 0) {
                root.installProgress = 100
                root.installStatus = ""
                root.needsInstall = false
                root.statusHint = ""
                root.state = "idle"
                LiveActivityService.finish("whisper-install", {
                    detail: I18n.t("voice.install_done"),
                    failed: false
                })
            } else {
                root.state = "error"
                root.statusHint = root._installErr !== "" ? root._installErr : I18n.t("voice.install_failed")
                LiveActivityService.finish("whisper-install", {
                    detail: root.statusHint,
                    failed: true
                })
            }
            root._installErr = ""
        }
    }

    function installWhisper() {
        if (root.installing || _installProc.running)
            return false
        root.installing = true
        root.installProgress = 5
        root.installStatus = I18n.t("voice.installing_short")
        root._installErr = ""
        LiveActivityService.start({
            id: "whisper-install",
            title: I18n.t("voice.install_capsule_title"),
            detail: root.installStatus,
            glyph: "󰍬",
            progress: 0.05,
            source: "voice"
        })
        _installProc.running = true
        return true
    }

    function dismissHint() {
        root.statusHint = ""
        root.needsInstall = false
        if (root.state === "error")
            root.state = "idle"
    }
}
