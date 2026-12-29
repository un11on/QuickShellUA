pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// ============================================================================
// UpdateMonitorService — тихий монітор системних оновлень для Smart Capsule.
// 0.0% idle CPU:
//   • Не опитує пакети циклічно: максимум одноразова відкладена перевірка
//     через ~4 хвилини після старту сесії, якщо минуло >= intervalHours (72 год).
//   • «Тихе вікно» працює суто подієво на сигналах fullscreen / DND / Eco /
//     запис екрана / голосовий тест — без жодних таймерів.
// ============================================================================
QtObject {
    id: root

    property bool checking: false
    property bool popupOpen: false
    property bool pendingShow: false
    property string packageManager: ""
    property string upgradeCommand: "sudo pacman -Syu"
    property var packages: [] // [{ name, oldVer, newVer }]
    property double lastCheckTs: 0
    property double lastNotifiedTs: 0
    property int dismissedCount: 0
    property string _rawOut: ""
    property string _cacheBuf: ""

    readonly property int count: Array.isArray(packages) ? packages.length : 0

    // Подієвий прапор «Тихого вікна»: відкладає показ у Smart Capsule, коли користувач зайнятий
    readonly property bool quietWindowBlocked: Config.updatesQuietWindowEnabled && (
        HyprService.trueFullscreen
        || NotificationService.dnd
        || EcoModeService.ecoActive
        || (HyprService.sharing && HyprService.sharing.active === true)
        || VoiceDictationService.busy
        || MediaAudioService.voiceCheckState !== "idle"
    )

    function _cachePath() {
        var cache = Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")
        return cache + "/qsua/sys_updates_state.json"
    }

    function _saveCache() {
        var payload = JSON.stringify({
            lastCheckTs: root.lastCheckTs,
            lastNotifiedTs: root.lastNotifiedTs,
            dismissedCount: root.dismissedCount,
            packageManager: root.packageManager,
            upgradeCommand: root.upgradeCommand,
            packages: root.packages
        })
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$(dirname \"$1\")\" && printf '%s' \"$2\" > \"$1\"",
            "_", root._cachePath(), payload
        ])
    }

    function _publishCapsule() {
        if (root.count <= 0)
            return
        root.pendingShow = false
        root.lastNotifiedTs = Date.now()
        root._saveCache()
        LiveActivityService.start({
            id: "sys-updates",
            title: I18n.t("updates.capsule_title", { count: root.count }),
            detail: I18n.t("updates.capsule_detail"),
            glyph: "󰚰",
            progress: -1,
            persistent: true,
            source: "updates",
            actions: [
                { id: "view", label: I18n.t("updates.view_action") },
                { id: "dismiss", label: I18n.t("updates.dismiss_action") }
            ],
            onAction: function(act) {
                if (act === "view")
                    root.openPopup()
                else if (act === "dismiss")
                    root.dismissUpdates()
            }
        })
    }

    function _maybeNotifyOrDefer() {
        if (!Config.updatesEnabled || root.count <= 0) {
            root.pendingShow = false
            LiveActivityService.dismiss("sys-updates")
            return
        }
        if (root.dismissedCount > 0 && root.count === root.dismissedCount)
            return
        if (root.quietWindowBlocked) {
            root.pendingShow = true
            return
        }
        root._publishCapsule()
    }

    onQuietWindowBlockedChanged: {
        if (!root.quietWindowBlocked && root.pendingShow && root.count > 0) {
            root._publishCapsule()
        }
    }

    // Load cached state once at startup
    property Process _loadCacheProc: Process {
        command: ["sh", "-c", "cat \"$1\" 2>/dev/null || true", "_", root._cachePath()]
        stdout: SplitParser {
            onRead: function(line) { root._cacheBuf += line + "\n" }
        }
        onExited: {
            var raw = root._cacheBuf.trim()
            root._cacheBuf = ""
            if (raw.length > 0) {
                try {
                    var obj = JSON.parse(raw)
                    root.lastCheckTs = Number(obj.lastCheckTs || 0)
                    root.lastNotifiedTs = Number(obj.lastNotifiedTs || 0)
                    root.dismissedCount = Number(obj.dismissedCount || 0)
                    if (obj.packageManager) root.packageManager = String(obj.packageManager)
                    if (obj.upgradeCommand) root.upgradeCommand = String(obj.upgradeCommand)
                    if (Array.isArray(obj.packages)) root.packages = obj.packages
                } catch (e) {}
            }
        }
    }

    property Process _checkProc: Process {
        command: ["bash", Quickshell.shellDir + "/scripts/check_sys_updates.sh"]
        stdout: SplitParser {
            onRead: function(line) { root._rawOut += line + "\n" }
        }
        onExited: function(code) {
            root.checking = false
            var raw = root._rawOut.trim()
            root._rawOut = ""
            if (code !== 0 || !raw)
                return
            try {
                var res = JSON.parse(raw)
                root.lastCheckTs = Date.now()
                if (res.pm) root.packageManager = String(res.pm)
                if (res.upgradeCmd) root.upgradeCommand = String(res.upgradeCmd)
                root.packages = Array.isArray(res.packages) ? res.packages : []
                if (root.count === 0)
                    root.dismissedCount = 0
                root._saveCache()
                root._maybeNotifyOrDefer()
            } catch (e) {}
        }
    }

    // One-shot delayed check (~4 min after session start), only if >= intervalHours elapsed
    property Timer _startupDelayTimer: Timer {
        interval: 240000
        repeat: false
        running: true
        onTriggered: {
            if (!Config.updatesEnabled)
                return
            var minGapMs = Math.max(1, Config.updatesIntervalHours) * 3600 * 1000
            if (Date.now() - root.lastCheckTs >= minGapMs)
                root.checkNow()
        }
    }

    function checkNow() {
        if (root.checking || _checkProc.running)
            return false
        root.checking = true
        root._rawOut = ""
        _checkProc.running = true
        return true
    }

    function openPopup() {
        root.popupOpen = true
    }

    function closePopup() {
        root.popupOpen = false
    }

    function copyUpgradeCommand() {
        Quickshell.clipboardText = root.upgradeCommand || "sudo pacman -Syu"
    }

    function runUpgradeInTerminal() {
        var cmd = root.upgradeCommand || "sudo pacman -Syu"
        var term = Quickshell.env("TERMINAL") || ""
        Quickshell.execDetached([
            "sh", "-c",
            "T=\"$1\"; "
            + "if [ -z \"$T\" ] || ! command -v \"$T\" >/dev/null 2>&1; then "
            + "  for c in kitty alacritty foot wezterm ghostty konsole gnome-terminal; do "
            + "    command -v \"$c\" >/dev/null 2>&1 && T=\"$c\" && break; "
            + "  done; "
            + "fi; "
            + "[ -n \"$T\" ] && exec \"$T\" -e sh -lc \"$2; echo; read -rp 'Press Enter to close...' _\"",
            "_", term, cmd
        ])
        root.closePopup()
    }

    function dismissUpdates() {
        root.dismissedCount = root.count
        root.pendingShow = false
        root.popupOpen = false
        LiveActivityService.dismiss("sys-updates")
        root._saveCache()
    }

    // Diagnostic helper for IPC testing without waiting for checkupdates
    function simulate(pkgs) {
        root.packages = Array.isArray(pkgs) ? pkgs : []
        root.dismissedCount = 0
        root._maybeNotifyOrDefer()
        return {
            count: root.count,
            quietBlocked: root.quietWindowBlocked,
            pendingShow: root.pendingShow
        }
    }

    Component.onCompleted: {
        _loadCacheProc.running = true
    }
}
