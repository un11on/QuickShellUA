pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// ============================================================================
// ScratchpadService — строго подійний менеджер special-воркспейсів Hyprland.
//
// Бюджет продуктивності:
//   • 0.0% idle CPU/GPU: жодного фонового polling'а.
//   • Оновлення карти special:* виконується лише при старті та після реальних
//     подій Hyprland від hypr-d (snapshot, workspaces, activewindow, monitors)
//     через одноразовий debounce 50 мс.
// ============================================================================
QtObject {
    id: root

    // Ім'я активного зараз special-воркспейса без префікса "special:" (або "")
    property string activeSpecial: ""
    // Карта { "<specialName>": [ clientObj, ... ] }
    property var specialWindows: ({})
    // Повний список усіх вікон у будь-яких special:* воркспейсах
    property var allSpecialClients: []
    // Вікна в special:stash та інших користувацьких special:* (поза активними слотами)
    property var stashedClients: []
    property int totalWindowCount: 0
    property string lastNotice: ""
    property int revision: 0

    property bool _refreshing: false
    property bool _pendingRefresh: false

    // Одноразовий debounce при серії подій Hyprland (не працює в простої)
    property Timer _debounceTimer: Timer {
        interval: 50
        repeat: false
        onTriggered: root.refreshNow()
    }

    // Прив'язка до подійного потоку hypr-d (0 polling)
    property Connections _hyprConn: Connections {
        target: CompositorService
        function onSnapshotReceived() { root.scheduleRefresh() }
        function onWorkspacesUpdated() { root.scheduleRefresh() }
        function onActiveWindowUpdated() { root.scheduleRefresh() }
        function onMonitorsUpdated() { root.scheduleRefresh() }
    }

    property Connections _cfgConn: Connections {
        target: Config
        function onSettingsChanged() { root._rebuildDerivedLists() }
    }

    // One-shot резолвер автокоманди для слота (запускається лише по кліку на незапущений слот)
    property Process _launchResolver: Process {
        property string pendingSlotId: ""
        property string pendingSlotLabel: ""
        property string _outBuf: ""

        stdout: SplitParser {
            onRead: function(line) {
                if (line && line.trim() !== "")
                    _launchResolver._outBuf = line.trim()
            }
        }
        onExited: function() {
            var raw = _launchResolver._outBuf
            var sid = _launchResolver.pendingSlotId
            var slabel = _launchResolver.pendingSlotLabel
            _launchResolver._outBuf = ""
            _launchResolver.pendingSlotId = ""
            _launchResolver.pendingSlotLabel = ""

            if (raw.indexOf("FOUND|") === 0) {
                var resolvedCmd = raw.slice(6).trim()
                if (resolvedCmd !== "" && sid !== "") {
                    root.lastNotice = ""
                    CompositorService.execOnWorkspace("special:" + sid, resolvedCmd, false, function() {
                        root.scheduleRefresh()
                    })
                    return
                }
            }
            var msg = I18n.t("scratchpad.app_not_found", { name: slabel || sid })
            root.lastNotice = msg
            LiveActivityService.start({
                id: "scratchpad-notice",
                title: I18n.t("scratchpad.title"),
                detail: msg,
                glyph: "󰀦",
                ttlMs: 3600,
                source: "scratchpad"
            })
        }
    }

    function scheduleRefresh() {
        if (!CompositorService.active)
            return
        _debounceTimer.restart()
    }

    function _stripSpecialPrefix(name) {
        var s = String(name || "").trim()
        if (s.indexOf("special:") === 0)
            return s.slice(8)
        return s
    }

    function refreshNow() {
        if (!CompositorService.active)
            return
        if (root._refreshing) {
            root._pendingRefresh = true
            return
        }
        root._refreshing = true
        root._pendingRefresh = false

        CompositorService.query("j/monitors", function(okMon, monData) {
            var activeSpec = ""
            if (okMon) {
                var mons = null
                try {
                    mons = (typeof monData === "string") ? JSON.parse(monData) : monData
                } catch (e) { mons = null }
                if (Array.isArray(mons)) {
                    for (var i = 0; i < mons.length; ++i) {
                        var m = mons[i]
                        if (!m) continue
                        var sw = m.specialWorkspace
                        var swName = sw && sw.name ? root._stripSpecialPrefix(sw.name) : ""
                        if (m.focused === true && swName !== "") {
                            activeSpec = swName
                            break
                        }
                        if (activeSpec === "" && swName !== "")
                            activeSpec = swName
                    }
                }
            }

            CompositorService.query("j/clients", function(okCli, cliData) {
                var map = {}
                var all = []
                if (okCli) {
                    var clients = null
                    try {
                        clients = (typeof cliData === "string") ? JSON.parse(cliData) : cliData
                    } catch (e) { clients = null }
                    if (Array.isArray(clients)) {
                        for (var j = 0; j < clients.length; ++j) {
                            var c = clients[j]
                            if (!c || !c.workspace) continue
                            var wsName = String(c.workspace.name || "")
                            if (wsName.indexOf("special:") !== 0) continue
                            var specName = wsName.slice(8)
                            if (!specName) continue
                            var item = {
                                address: String(c.address || ""),
                                title: String(c.title || c.initialTitle || c["class"] || specName),
                                className: String(c["class"] || c.initialClass || ""),
                                pid: Number(c.pid || 0),
                                specialName: specName,
                                workspaceName: wsName
                            }
                            if (!map[specName])
                                map[specName] = []
                            map[specName].push(item)
                            all.push(item)
                        }
                    }
                }

                root.activeSpecial = activeSpec
                root.specialWindows = map
                root.allSpecialClients = all
                root.totalWindowCount = all.length
                root._rebuildDerivedLists()
                root.revision++

                root._refreshing = false
                if (root._pendingRefresh) {
                    root._pendingRefresh = false
                    root.scheduleRefresh()
                }
            })
        })
    }

    function _rebuildDerivedLists() {
        var slotSet = {}
        var slots = Config.scratchpadSlots || []
        for (var i = 0; i < slots.length; ++i) {
            if (slots[i] && slots[i].id && slots[i].enabled !== false)
                slotSet[String(slots[i].id)] = true
        }
        var stashed = []
        var all = root.allSpecialClients || []
        for (var j = 0; j < all.length; ++j) {
            var item = all[j]
            if (!item) continue
            if (item.specialName === "stash" || !slotSet[item.specialName])
                stashed.push(item)
        }
        root.stashedClients = stashed
    }

    function slotWindowCount(slotId) {
        var id = String(slotId || "").trim()
        if (!id) return 0
        var list = root.specialWindows ? root.specialWindows[id] : null
        return Array.isArray(list) ? list.length : 0
    }

    function isSlotRunning(slotId) {
        return root.slotWindowCount(slotId) > 0
    }

    function isSlotOpen(slotId) {
        var id = String(slotId || "").trim()
        return id !== "" && root.activeSpecial === id
    }

    function findSlotById(slotId) {
        var id = String(slotId || "").trim()
        var slots = Config.scratchpadSlots || []
        for (var i = 0; i < slots.length; ++i) {
            if (slots[i] && String(slots[i].id) === id)
                return slots[i]
        }
        return null
    }

    function toggleSpecial(name) {
        if (!CompositorService.hasCapability("specialWorkspaces"))
            return false
        var clean = root._stripSpecialPrefix(name)
        if (!clean) return false
        return CompositorService.focusWorkspace("special:" + clean, function() {
            root.scheduleRefresh()
        })
    }

    function toggleSlot(slotOrId) {
        var slot = (typeof slotOrId === "string") ? root.findSlotById(slotOrId) : slotOrId
        var sid = slot && slot.id ? String(slot.id).trim() : String(slotOrId || "").trim()
        if (!sid) return false

        // Якщо у special:<sid> вже є вікно — миттєво показуємо/ховаємо воркспейс
        if (root.isSlotRunning(sid)) {
            return root.toggleSpecial(sid)
        }

        // Якщо слот відкритий порожнім — закриваємо його
        if (root.isSlotOpen(sid)) {
            return root.toggleSpecial(sid)
        }

        // Інакше запускаємо команду слота прямо у special:<sid>
        var customCmd = slot && slot.command ? String(slot.command).trim() : ""
        var label = slot && slot.label ? String(slot.label) : sid
        if (customCmd !== "") {
            // Перевіряємо наявність першого токена команди перед запуском, щоб м'яко повідомити про помилку
            _resolveAndLaunch(sid, label, customCmd)
            return true
        }
        _resolveAndLaunch(sid, label, "")
        return true
    }

    function _resolveAndLaunch(slotId, label, customCmd) {
        if (_launchResolver.running)
            _launchResolver.running = false
        _launchResolver.pendingSlotId = slotId
        _launchResolver.pendingSlotLabel = label
        _launchResolver._outBuf = ""

        var script =
            "SLOT_ID=\"$1\"; CUSTOM_CMD=\"$2\"; " +
            "if [ -n \"$CUSTOM_CMD\" ]; then " +
            "  BIN=\"${CUSTOM_CMD%% *}\"; " +
            "  if command -v \"$BIN\" >/dev/null 2>&1 || [ -x \"$BIN\" ]; then " +
            "    printf 'FOUND|%s\\n' \"$CUSTOM_CMD\"; exit 0; " +
            "  fi; " +
            "  printf 'MISSING|%s\\n' \"$BIN\"; exit 0; " +
            "fi; " +
            "case \"$SLOT_ID\" in " +
            "  term) " +
            "    for c in \"${TERMINAL:-}\" kitty foot alacritty wezterm ghostty konsole xterm; do " +
            "      [ -n \"$c\" ] && command -v \"$c\" >/dev/null 2>&1 && { printf 'FOUND|%s\\n' \"$c\"; exit 0; }; " +
            "    done ;; " +
            "  telegram) " +
            "    for c in Telegram telegram-desktop org.telegram.desktop ayugram-desktop; do " +
            "      command -v \"$c\" >/dev/null 2>&1 && { printf 'FOUND|%s\\n' \"$c\"; exit 0; }; " +
            "    done; " +
            "    if command -v flatpak >/dev/null 2>&1 && flatpak info org.telegram.desktop >/dev/null 2>&1; then " +
            "      printf 'FOUND|flatpak run org.telegram.desktop\\n'; exit 0; " +
            "    fi ;; " +
            "  notes) " +
            "    for c in obsidian gnome-text-editor mousepad kate gedit featherpad; do " +
            "      command -v \"$c\" >/dev/null 2>&1 && { printf 'FOUND|%s\\n' \"$c\"; exit 0; }; " +
            "    done; " +
            "    for t in \"${TERMINAL:-}\" kitty foot alacritty; do " +
            "      [ -n \"$t\" ] && command -v \"$t\" >/dev/null 2>&1 && { printf 'FOUND|%s -e %s\\n' \"$t\" \"${EDITOR:-nano}\"; exit 0; }; " +
            "    done ;; " +
            "  calc) " +
            "    for c in qalculate-gtk gnome-calculator kcalc galculator speedcrunch mate-calc; do " +
            "      command -v \"$c\" >/dev/null 2>&1 && { printf 'FOUND|%s\\n' \"$c\"; exit 0; }; " +
            "    done ;; " +
            "esac; " +
            "printf 'MISSING|%s\\n' \"$SLOT_ID\""

        _launchResolver.command = ["bash", "-c", script, "--", slotId, customCmd]
        _launchResolver.running = true
    }

    function stashActiveWindow() {
        if (!CompositorService.hasCapability("specialWorkspaces"))
            return false
        var aw = CompositorService.activeWindow
        var addr = aw && aw.address ? String(aw.address).trim() : ""
        if (addr === "" || addr === "0x0")
            return false

        // Не ховаємо вікно, яке вже лежить у special:*
        var all = root.allSpecialClients || []
        for (var i = 0; i < all.length; ++i) {
            if (all[i] && all[i].address === addr)
                return false
        }

        return CompositorService.moveWindowToWorkspaceSilent(addr, "special:stash", function() {
            root.scheduleRefresh()
        })
    }

    function unstashWindow(address) {
        if (!CompositorService.hasCapability("specialWorkspaces"))
            return false
        var addr = String(address || "").trim()
        if (!addr) return false
        var wsId = (CompositorService.activeWorkspace && Number(CompositorService.activeWorkspace.id) > 0)
            ? String(CompositorService.activeWorkspace.id)
            : "1"
        return CompositorService.moveWindowToWorkspace(addr, wsId, function() {
            CompositorService.focusWindow(addr, function() {
                root.scheduleRefresh()
            })
        })
    }

    function closeWindow(address) {
        var addr = String(address || "").trim()
        if (!addr) return false
        return CompositorService.closeWindow(addr, function() {
            root.scheduleRefresh()
        })
    }

    Component.onCompleted: {
        if (CompositorService.active)
            root.scheduleRefresh()
    }
}
