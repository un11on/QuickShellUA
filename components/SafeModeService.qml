pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// ============================================================================
// SafeModeService — ізоляція збоїв модулів TopBar/віджетів та захист від
// краш-лупа (3 запуски підряд за 30 секунд -> безпечний режим).
// 0.0% idle CPU: одноразовий перевірочний маркер при старті.
// ============================================================================
QtObject {
    id: root

    property bool safeMode: false
    property int recentStarts: 0
    property var failures: ({})        // moduleId -> { moduleId, source, error, kind, ts }
    property var disabledModules: ({}) // moduleId -> true
    property var _notifiedIds: ({})
    property int revision: 0

    readonly property int failureCount: {
        var _r = root.revision
        return Object.keys(root.failures || ({})).length
    }

    function isModuleDisabled(moduleId) {
        var _r = root.revision
        return !!(root.disabledModules && root.disabledModules[String(moduleId || "")])
    }

    function reportFailure(moduleId, source, errorText, kind) {
        var id = String(moduleId || "unknown")
        var f = root.failures || ({})
        f[id] = {
            moduleId: id,
            source: String(source || ""),
            error: String(errorText || "Loader.Error"),
            kind: String(kind || "module"),
            ts: Date.now()
        }
        root.failures = f
        root.revision++

        if (!root._notifiedIds[id]) {
            var n = root._notifiedIds || ({})
            n[id] = true
            root._notifiedIds = n
            Quickshell.execDetached([
                "notify-send", "-a", "QuickShellUA", "-u", "normal", "-i", "dialog-warning",
                I18n.t("safemode.module_failed_title"),
                I18n.t("safemode.module_failed_body", { module: id })
            ])
        }
    }

    function clearFailure(moduleId) {
        var id = String(moduleId || "")
        if (!id || !root.failures || !(id in root.failures))
            return
        var f = root.failures
        delete f[id]
        root.failures = f
        root.revision++
    }

    function disableModule(moduleId, kind) {
        var id = String(moduleId || "")
        if (!id)
            return
        var d = root.disabledModules || ({})
        d[id] = true
        root.disabledModules = d
        root.clearFailure(id)
        root.revision++

        if (kind === "bar") {
            Config.setLayoutModuleProp(id, "enabled", false)
        }
    }

    function enterSafeMode() {
        root.safeMode = true
    }

    function exitSafeMode() {
        root.safeMode = false
        root.disabledModules = ({})
        root.failures = ({})
        root._notifiedIds = ({})
        root.revision++
        Quickshell.execDetached([
            "sh", "-c",
            "rm -f \"${XDG_RUNTIME_DIR:-/tmp}/qsua/boot_timestamps.txt\""
        ])
    }

    // Crash-loop detector: record start epoch; if >= 3 starts within 30s -> safeMode = true
    property string _bootBuf: ""
    property Process _bootCheckProc: Process {
        command: [
            "sh", "-c",
            "DIR=\"${XDG_RUNTIME_DIR:-/tmp}/qsua\"; mkdir -p \"$DIR\"; F=\"$DIR/boot_timestamps.txt\"; NOW=$(date +%s); CUT=$((NOW - 30)); "
            + "TMP=$(awk -v c=\"$CUT\" '$1 >= c {print $1}' \"$F\" 2>/dev/null || true); "
            + "printf '%s\\n%s\\n' \"$TMP\" \"$NOW\" | awk 'NF' > \"$F\"; wc -l < \"$F\""
        ]
        stdout: SplitParser {
            onRead: function(line) {
                root._bootBuf += line
            }
        }
        onExited: function(code) {
            if (code === 0) {
                var cnt = parseInt(root._bootBuf.trim(), 10)
                if (!isNaN(cnt)) {
                    root.recentStarts = cnt
                    if (cnt >= 3)
                        root.safeMode = true
                }
            }
            root._bootBuf = ""
        }
    }

    // One-shot stability timer: after 35s of healthy uptime, clear boot marker (0% idle after)
    property Timer _stableTimer: Timer {
        interval: 35000
        repeat: false
        running: true
        onTriggered: {
            if (!root.safeMode) {
                Quickshell.execDetached([
                    "sh", "-c",
                    "rm -f \"${XDG_RUNTIME_DIR:-/tmp}/qsua/boot_timestamps.txt\""
                ])
            }
        }
    }

    Component.onCompleted: {
        _bootCheckProc.running = true
    }
}
