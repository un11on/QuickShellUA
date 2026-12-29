import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "."

// ============================================================================
// WorkspaceOverview — компактний плаваючий огляд робочих столів.
//
// Відкривається по Super + Tab (Hyprland-бінд → IPC workspaceoverview toggle),
// закривається по Esc або повторному Super + Tab.
//
// Композиція:
//   • повністю прозорий фон поверхні (без scrim/вуалі та compositor-blur);
//   • центральна панель, розмір якої залежить від кількості столів;
//   • горизонтальний ряд карток з реальними прев'ю вікон.
//
// Дані:
//   • Hyprland.workspaces — звичайні столи (special:* відфільтровано);
//     основний режим показує лише столи вибраного монітора за його
//     реальним HyprlandMonitor.id (ws.monitor / lastIpcObject.monitorID);
//   • компактний перемикач у заголовку (клік або Tab) дозволяє переглянути
//     інший монітор або режим «Усі монітори»;
//   • workspace.toplevels — вікна конкретного столу;
//   • toplevel.wayland     — Wayland.Toplevel для ScreencopyView.
//
// Прев'ю захоплюються лише поки Overview відкритий. Статичний кадр
// оновлюється рідко, живий потік вмикається тільки для наведеного вікна.
// Картки створюються лише для столів поточного фільтра.
//
// Важливо: Overview не змінює фокус при відкритті, наведенні чи оновленні
// даних. Hyprland-команди надсилаються лише після явного кліку/Enter.
// ============================================================================

ShellOverlayWindow {
    id: root

    overlayOpen: root.shown && !root.closing
    keyboardFocusActive: root.keyboardActive
    exclusiveFocus: true
    focusTarget: keyCatcher
    onRequestClose: root.dragMode ? root.cancelDrag() : root.close()

    // ================= Публічне API =================

    function open() {
        if (root.shown)
            return

        closeTimer.stop()

        // Оновлюємо дані безпосередньо перед відкриттям: за час, поки
        // Overview був закритий, Hyprland міг створити/знищити столи або
        // змінити набір моніторів. Це лише read-only IPC-запити.
        if (Hyprland.monitors)
            Hyprland.refreshMonitors()
        if (Hyprland.workspaces)
            Hyprland.refreshWorkspaces()
        if (Hyprland.toplevels)
            Hyprland.refreshToplevels()

        var scr = root._pickScreen()
        if (scr)
            root.screen = scr
        // Основний режим завжди стартує з монітора, на якому відкрито
        // Overview; «Усі монітори» — лише тимчасовий вибір користувача.
        root._applyInitialScope(scr)
        var windowMonitor = root._monitorIdForScreen(scr)
        if (windowMonitor < 0)
            windowMonitor = root._focusedMonitorId()
        root.windowMonitorId = windowMonitor

        // Запам'ятовуємо початковий контекст. Він не використовується для
        // примусового відновлення фокусу: Hyprland сам повертає попереднє
        // вікно, коли layer-surface втрачає клавіатурний фокус.
        root.sessionWorkspace = Hyprland.focusedWorkspace
            ? String(Hyprland.focusedWorkspace.name || "") : ""
        root.sessionWindow = Hyprland.activeToplevel
            ? String(Hyprland.activeToplevel.address || "") : ""

        root._resetDrag()
        root.pendingFocusAddress = ""
        root.workspaceRevision++
        root.windowRevision++
        root.selectedIndex = root._indexOfFocusedWorkspace()

        root.closing = false
        root.shown = true
        root.keyboardActive = true

        // Захист має бути застосований до появи surface, інакше перший рух
        // курсора може встигнути змінити фокус під панеллю.
        root._engageFocusGuard()

        root.visible = true

        // contentX — стан Flickable, який зберігається між відкриттями.
        // Якщо з минулого разу лишився прокрут, перша картка могла бути
        // прихована навіть тоді, коли всі столи вміщуються в панель.
        if (rowFlick)
            rowFlick.contentX = 0

        Qt.callLater(function() {
            if (root.shown && root.keyboardActive) {
                keyCatcher.forceActiveFocus()
                root._ensureSelectedVisible()
            }
        })
    }

    function close() {
        if (!root.shown || root.closing)
            return
        root.shown = false
        root.closing = true
        root.keyboardActive = false
        root._resetDrag()
        closeTimer.restart()
    }

    function toggle() {
        if (root.shown && !root.closing)
            root.close()
        else
            root.open()
    }

    // ================= Стан вікна =================

    visible: false
    color: "transparent"

    property bool shown: false
    property bool closing: false
    property bool keyboardActive: false

    // Екран фіксується в момент відкриття. Якщо користувач перемкне стіл,
    // Overview не повинен «стрибати» на інший монітор.
    screen: null

    property int workspaceRevision: 0
    property int windowRevision: 0
    property int selectedIndex: 0
    property int monitorRevision: 0

    // Область перегляду. "monitor" — столи одного монітора (основний режим),
    // "all" — усі монітори. Приналежність визначається за числовим
    // HyprlandMonitor.id, а не за назвою виходу.
    property string scopeMode: "monitor"
    property int scopeMonitorId: -1
    // Стан висувної панелі «Профілі» (0% idle, скидається при закритті)
    property bool profilesExpanded: false
    property string profileToast: ""
    property bool profileToastNeedsSettings: false
    property Timer _profileToastTimer: Timer {
        interval: 3200
        repeat: false
        onTriggered: {
            root.profileToast = ""
            root.profileToastNeedsSettings = false
        }
    }

    function launchWorkspaceProfile(profile) {
        if (!profile) return
        var apps = Array.isArray(profile.apps) ? profile.apps : []
        var validApps = []
        for (var i = 0; i < apps.length; ++i) {
            if (apps[i] && String(apps[i].cmd || "").trim() !== "")
                validApps.push(apps[i])
        }
        if (validApps.length === 0) {
            root.profileToastNeedsSettings = true
            root.profileToast = I18n.t("workspaceoverview.profile_empty_hint", { name: String(profile.name || "") })
            _profileToastTimer.restart()
            return
        }
        var cmds = []
        for (var j = 0; j < validApps.length; ++j) {
            var a = validApps[j]
            var ws = Math.max(1, Math.min(10, Math.round(Number(a.workspace) || 1)))
            var cmd = String(a.cmd).trim()
            var silentSuffix = (j === 0 && a.silent === false) ? "" : (j === 0 ? "" : " silent")
            cmds.push("dispatch exec [workspace " + ws + silentSuffix + "] " + cmd)
        }
        if (HyprService.active && cmds.length > 0) {
            HyprService.batch(cmds)
        } else {
            for (var k = 0; k < validApps.length; ++k) {
                var ak = validApps[k]
                var wsk = Math.max(1, Math.min(10, Math.round(Number(ak.workspace) || 1)))
                var sfx = k === 0 ? "" : " silent"
                Hyprland.dispatch("exec [workspace " + wsk + sfx + "] " + String(ak.cmd).trim())
            }
        }
        root.profileToastNeedsSettings = false
        root.profileToast = I18n.t("workspaceoverview.profile_launched", {
            name: String(profile.name || ""),
            count: validApps.length
        })
        _profileToastTimer.restart()
        LiveActivityService.start({
            id: "ws-profile",
            title: String(profile.name || ""),
            detail: root.profileToast,
            glyph: String(profile.icon || "󰍹"),
            ttlMs: 3000,
            source: "overview"
        })
        root.close()
    }
    // Монітор, на якому фактично відкрито поверхню Overview. Якщо його
    // від'єднано під час перегляду, коректно закриваємо сесію, щоб наступний
    // toggle одразу відкрив Overview на іншому екрані.
    property int windowMonitorId: -1

    // Захист від focus-follows-mouse. Коли layer-surface отримує
    // клавіатурний фокус, Hyprland може змінювати активне вікно/стіл під
    // курсором. На час відкритого Overview вимикаємо це глобальне
    // налаштування й повертаємо його початкове значення після закриття.
    property bool _focusGuardActive: false
    property var _focusGuardQueue: []
    property bool _focusGuardBusy: false

    // C-05 (не-Lua ветка): поточне значення misc:layers_hog_keyboard_focus
    // читається наперед через hogCaptureProc і зберігається, щоб повернути
    // саме його при закритті. true — дефолт Hyprland; використовується лише
    // якщо прочитати значення не вдалося.
    property bool _focusGuardSavedBool: true
    // Чи примусове відключення реально видано в поточній сесії. При закритті
    // команда відновлення не надсилається, якщо налаштування не торкалися.
    property bool _focusGuardTouched: false

    function _parseHogBool(val) {
        if (typeof val === "boolean")
            return val
        if (val && typeof val === "object" && val.int !== undefined)
            return Number(val.int) !== 0
        if (val && typeof val === "object" && val.bool !== undefined)
            return val.bool === true
        var t = String(val || "").toLowerCase()
        var m = t.match(/["']?bool["']?\s*[:\s]\s*(true|false)/)
        if (m)
            return m[1] === "true"
        var trimmed = t.trim()
        if (trimmed === "true")
            return true
        if (trimmed === "false")
            return false
        return null
    }

    function _enqueueFocusGuard(op) {
        root._focusGuardQueue.push(op)
        if (!root._focusGuardBusy)
            root._runFocusGuardQueue()
    }

    function _runFocusGuardQueue() {
        if (root._focusGuardBusy || root._focusGuardQueue.length === 0)
            return
        root._focusGuardBusy = true
        var op = root._focusGuardQueue.shift()
        var done = function() {
            root._focusGuardBusy = false
            root._runFocusGuardQueue()
        }
        if (op.type === "eval") {
            HyprService.evalLua(op.code, done)
        } else {
            HyprService.keyword(op.key, op.value, done)
        }
    }

    function _focusGuardEngageCommand() {
        if (Hyprland.usingLua) {
            return {
                type: "eval",
                code: "if hl._qsOverviewHogSaved == nil then "
                    + "hl._qsOverviewHogSaved = true; "
                    + "hl._qsOverviewHogValue = hl.get_config(\"misc.layers_hog_keyboard_focus\") "
                    + "end; "
                    + "hl.config({misc={layers_hog_keyboard_focus=false}})"
            }
        }
        return { type: "keyword", key: "misc:layers_hog_keyboard_focus", value: "false" }
    }

    function _focusGuardReleaseCommand() {
        if (Hyprland.usingLua) {
            return {
                type: "eval",
                code: "if hl._qsOverviewHogSaved then "
                    + "hl.config({misc={layers_hog_keyboard_focus="
                    + "(hl._qsOverviewHogValue == nil and true or hl._qsOverviewHogValue)}}); "
                    + "hl._qsOverviewHogSaved = nil; hl._qsOverviewHogValue = nil "
                    + "end"
            }
        }
        return {
            type: "keyword",
            key: "misc:layers_hog_keyboard_focus",
            value: root._focusGuardSavedBool ? "true" : "false"
        }
    }

    function _engageFocusGuard() {
        if (root._focusGuardActive)
            return
        root._focusGuardActive = true
        root._focusGuardTouched = false
        if (Hyprland.usingLua) {
            root._enqueueFocusGuard(root._focusGuardEngageCommand())
        } else {
            HyprService.query("j/getoption misc:layers_hog_keyboard_focus", function(ok, data) {
                if (!ok)
                    return
                var parsed = root._parseHogBool(data)
                if (parsed === null)
                    return
                root._focusGuardSavedBool = parsed
                if (root._focusGuardActive && root.shown) {
                    root._focusGuardTouched = true
                    root._enqueueFocusGuard(root._focusGuardEngageCommand())
                }
            })
        }
    }

    function _releaseFocusGuard() {
        if (!root._focusGuardActive)
            return
        root._focusGuardActive = false
        // На не-Lua хостах не відновлюємо, якщо в цій сесії відключення не
        // було видано: тоді значення не змінювалося і «відновлення» шкодить.
        if (!Hyprland.usingLua && !root._focusGuardTouched)
            return
        root._focusGuardTouched = false
        root._enqueueFocusGuard(root._focusGuardReleaseCommand())
    }

    // Початковий контекст (для діагностики та перевірки, що закриття без
    // вибору не змінює активне вікно). Не надсилає жодних команд.
    property string sessionWorkspace: ""
    property string sessionWindow: ""

    readonly property int openDuration: Theme.animEnabled
        ? Math.max(140, Theme.animDurFor("window", 220)) : 0
    readonly property int closeDuration: Theme.animEnabled
        ? Math.max(100, Theme.animDurFor("window", 170)) : 0

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    // Навмисно поза префіксом "quickshell": у hyprland.lua для цього
    // namespace явно вимкнено blur/dim_around, тому Overview не розмиває
    // робочий стіл і не впливає на інші компоненти QuickShellUA.
    WlrLayershell.namespace: "qsua-workspaceoverview"
    WlrLayershell.exclusiveZone: 0

    // ================= Дані =================

    // Нормалізована інформація про стіл.
    //
    // У Quickshell 0.3.2 / Hyprland 0.57+ властивість HyprlandWorkspace.id
    // дорівнює address.toInt(), тому для іменованих та special-столів вона
    // може бути -1. Реальний числовий id лежить у lastIpcObject.id, а
    // унікальна адреса — в address. Для відображення використовується name,
    // а не id, щоб -1 ніколи не потрапляв у заголовок картки.
    function _workspaceMeta(ws) {
        var ipc = (ws && ws.lastIpcObject) ? ws.lastIpcObject : ({})
        var rawName = String(ws && ws.name !== undefined
            ? ws.name : (ipc.name !== undefined ? ipc.name : ""))
        if (rawName === "" && ipc.name !== undefined)
            rawName = String(ipc.name)

        var type = String(ipc.type !== undefined ? ipc.type : "")
        var ipcId = Number(ipc.id)
        var numericId = (!isNaN(ipcId) && ipcId > 0) ? ipcId : -1
        var address = String(ws && ws.address !== undefined
            ? ws.address : (ipc.address !== undefined ? ipc.address : ""))

        var special = type === "special"
            || rawName === "special"
            || rawName.indexOf("special:") === 0

        var name = rawName
        if (name === "" && numericId > 0)
            name = String(numericId)

        // Приналежність до монітора — з реальних даних Hyprland:
        // насамперед живий HyprlandWorkspace.monitor.id, запасне джерело —
        // monitorID із lastIpcObject (останній IPC-знімок столу).
        var monitorId = -1
        if (ws && ws.monitor && ws.monitor.id !== undefined
                && ws.monitor.id !== null) {
            var mid = Number(ws.monitor.id)
            if (!isNaN(mid) && mid >= 0)
                monitorId = mid
        }
        if (monitorId < 0 && ipc.monitorID !== undefined
                && ipc.monitorID !== null) {
            var iid = Number(ipc.monitorID)
            if (!isNaN(iid) && iid >= 0)
                monitorId = iid
        }

        return {
            id: numericId,          // реальний числовий id, -1 якщо його немає
            name: name,             // канонічна назва для dispatch/порівняння
            address: address,       // унікальна адреса Hyprland 0.57+
            type: type,
            special: special,
            monitorId: monitorId,   // HyprlandMonitor.id власника столу
            hidden: special || name === ""
        }
    }

    // Унікальний ключ ідентичності столу (C-02/C-03). Звичайні столи мають
    // числовий id, а special/іменовані у Quickshell 0.3.2 / Hyprland 0.57+
    // отримують id = -1 — тому .id як ідентичність не використовуємо:
    //   id >= 0 → String(id); інакше реальна назва столу (запасна варіанта —
    // його унікальна адреса). Два різні столи ніколи не отримають однакові
    // ключі, а "-1" ніколи не стає ні ключем, ні текстом на екрані. Той сама
    // функція є в Workspaces.qml та WorkspaceOverviewWidget.qml — тримати
    // синхронними.
    function workspaceKey(ws) {
        if (!ws)
            return "unknown"
        var raw = (ws.id !== undefined && ws.id !== null) ? ws.id : NaN
        var rawId = Number(raw)
        if (!isNaN(rawId) && rawId >= 0)
            return String(rawId)
        var n = String(ws.name !== undefined ? ws.name : "")
        if (n !== "")
            return n
        var a = String(ws.address !== undefined ? ws.address : "")
        return a !== "" ? a : "unknown"
    }

    // ================= Монітори / область перегляду =================

    // Реальні активні монітори Hyprland. Беремо id/name із HyprlandMonitor;
    // вимкнені виходи не пропонуємо.
    readonly property var monitorList: {
        root.monitorRevision
        var vals = Hyprland.monitors ? Hyprland.monitors.values : []
        var out = []
        for (var i = 0; i < vals.length; ++i) {
            var m = vals[i]
            if (!m)
                continue
            var id = Number(m.id)
            if (isNaN(id) || id < 0)
                continue
            var ipc = m.lastIpcObject ? m.lastIpcObject : ({})
            if (ipc.disabled === true)
                continue
            out.push({
                monitor: m,
                id: id,
                name: String(m.name || "")
            })
        }
        out.sort(function(a, b) { return a.id - b.id })
        return out
    }

    readonly property var scopeMonitor: {
        root.monitorRevision
        root.scopeMonitorId
        var list = root.monitorList
        for (var i = 0; i < list.length; ++i) {
            if (list[i].id === root.scopeMonitorId)
                return list[i].monitor
        }
        return null
    }

    readonly property bool scopeShowsAll: root.scopeMode === "all"
        || root.monitorList.length === 0

    readonly property string scopeLabel: {
        if (root.scopeShowsAll)
            return I18n.t("wallpaperservice.all_monitors")
        var m = root.scopeMonitor
        var n = m ? String(m.name || "") : ""
        return n !== "" ? n : I18n.t("wallpaperpicker.monitor")
    }

    function _validMonitorId(value) {
        var id = Number(value)
        return (!isNaN(id) && id >= 0) ? id : -1
    }

    function _focusedMonitorId() {
        var m = Hyprland.focusedMonitor
        return m ? root._validMonitorId(m.id) : -1
    }

    function _firstAvailableMonitorId() {
        var list = root.monitorList
        return list.length > 0 ? root._validMonitorId(list[0].id) : -1
    }

    function _monitorIdForScreen(scr) {
        if (!scr)
            return -1
        var m = Hyprland.monitorFor(scr)
        return m ? root._validMonitorId(m.id) : -1
    }

    function _monitorExists(id) {
        var list = root.monitorList
        for (var i = 0; i < list.length; ++i) {
            if (list[i].id === id)
                return true
        }
        return false
    }

    function _applyInitialScope(scr) {
        var id = root._monitorIdForScreen(scr)
        if (id < 0)
            id = root._focusedMonitorId()
        if (id < 0)
            id = root._firstAvailableMonitorId()
        if (id >= 0) {
            root.scopeMode = "monitor"
            root.scopeMonitorId = id
        } else {
            root.scopeMode = "all"
            root.scopeMonitorId = -1
        }
    }

    // Якщо вибраний монітор зник (від'єднання/hotplug), переходимо на
    // монітор поточного вікна, далі на сфокусований або перший доступний.
    function _reconcileScope() {
        // Порожня модель під час refresh — не привід скидати вибір.
        if (root.monitorList.length === 0)
            return
        // Екран, на якому намальовано поверхню, зник (unplug): закриваємо
        // Overview, не залишаючи «завислий» стан shown на знищеному виході.
        if (root.shown && root.windowMonitorId >= 0
                && !root._monitorExists(root.windowMonitorId)) {
            root.close()
            return
        }
        if (root.scopeMode !== "monitor")
            return
        if (root._monitorExists(root.scopeMonitorId))
            return

        root._resetDrag()
        var id = root._monitorIdForScreen(root.screen)
        if (id < 0)
            id = root._focusedMonitorId()
        if (id < 0)
            id = root._firstAvailableMonitorId()
        if (id >= 0) {
            root.scopeMonitorId = id
        } else {
            root.scopeMode = "all"
            root.scopeMonitorId = -1
        }
        root._syncSelectionToScope()
    }

    function _syncSelectionToScope() {
        root.selectedIndex = root._indexOfFocusedWorkspace()
        if (rowFlick)
            rowFlick.contentX = 0
        if (root.shown)
            Qt.callLater(root._ensureSelectedVisible)
    }

    // Клік по чипу або Tab/Shift+Tab: наступний монітор, у кінці — «Усі».
    function cycleScope(delta) {
        var monitors = root.monitorList
        if (monitors.length === 0)
            return
        var total = monitors.length + 1
        var current = monitors.length
        if (root.scopeMode === "monitor") {
            current = 0
            for (var i = 0; i < monitors.length; ++i) {
                if (monitors[i].id === root.scopeMonitorId) {
                    current = i
                    break
                }
            }
        }
        var step = (delta === undefined || isNaN(Number(delta)))
            ? 1 : Math.round(Number(delta))
        var next = ((current + step) % total + total) % total
        root._resetDrag()
        if (next >= monitors.length) {
            root.scopeMode = "all"
            root.scopeMonitorId = -1
        } else {
            root.scopeMode = "monitor"
            root.scopeMonitorId = monitors[next].id
        }
        root._syncSelectionToScope()
    }

    // Усі звичайні столи. special:* не показуємо — це не повноцінні робочі
    // столи. Сортування: спочатку числові за ключем (номером), далі іменовані
    // за назвою — той самий ключ, що й для фільтрації та порівнянь.
    readonly property var allWorkspaceEntries: {
        root.workspaceRevision
        root.monitorRevision

        var vals = Hyprland.workspaces ? Hyprland.workspaces.values : []
        var out = []
        for (var i = 0; i < vals.length; ++i) {
            var ws = vals[i]
            if (!ws)
                continue
            var meta = root._workspaceMeta(ws)
            if (meta.hidden)
                continue
            out.push({
                workspace: ws,
                name: meta.name,
                address: meta.address,
                numericId: meta.id,
                monitorId: meta.monitorId,   // реальний HyprlandMonitor.id
                key: root.workspaceKey(ws)   // ідентичність для порівнянь
            })
        }

        out.sort(function(a, b) {
            // Сортування за тим самим ключем ідентичності: числові спершу по
            // номеру, іменовані потім за назвою (алфавіт).
            var ka = String(a.key !== undefined ? a.key : "")
            var kb = String(b.key !== undefined ? b.key : "")
            var an = Number(ka)
            var bn = Number(kb)
            if (!isNaN(an) && !isNaN(bn))
                return an - bn
            return ka.localeCompare(kb)
        })
        return out
    }

    // Відфільтрований список для Repeater: приховані столи не створюють
    // карток і не запускають жодних thumbnail-обробок.
    readonly property var workspaceList: {
        root.scopeMode
        root.scopeMonitorId
        root.monitorRevision
        var src = root.allWorkspaceEntries
        if (root.scopeShowsAll)
            return src

        var wanted = root.scopeMonitorId
        var out = []
        for (var i = 0; i < src.length; ++i) {
            if (wanted >= 0 && src[i].monitorId === wanted)
                out.push(src[i])
        }
        return out
    }

    readonly property int wsCount: root.workspaceList.length
    readonly property int totalWindows: {
        root.workspaceRevision
        root.windowRevision
        var n = 0
        for (var i = 0; i < root.workspaceList.length; ++i) {
            var ws = root.workspaceList[i].workspace
            if (ws && ws.toplevels && ws.toplevels.values)
                n += ws.toplevels.values.length
        }
        return n
    }

    // «Активний» у заголовку означає поточний стіл вибраної області:
    // для монітора — його activeWorkspace, для «Усі» — глобально
    // сфокусований стіл (як було раніше).
    readonly property string focusedWorkspaceLabel: {
        var fw = null
        if (root.scopeShowsAll) {
            fw = Hyprland.focusedWorkspace
        } else {
            var m = root.scopeMonitor
            fw = m ? m.activeWorkspace : null
        }
        if (!fw)
            return ""
        var meta = root._workspaceMeta(fw)
        return meta.hidden ? "" : meta.name
    }

    // ================= Геометрія / адаптивна композиція =================

    // Панель не розтягується на весь екран: картки мають фіксований
    // комфортний розмір, а ширина панелі залежить від їх кількості.
    readonly property var metrics: root._computeMetrics(
        root.width, root.height, root.wsCount)

    function _computeMetrics(screenW, screenH, n) {
        var W = screenW > 0 ? screenW : 1920
        var H = screenH > 0 ? screenH : 1080

        var outer = Math.round(Math.max(20, Math.min(72, Math.min(W, H) * 0.045)))
        var gap = Math.round(Math.max(10, Math.min(16, W * 0.008)))
        var pad = Math.round(Math.max(12, Math.min(20, W * 0.009)))
        var headerH = 60
        var footerH = 38

        var idealCardW = Math.round(Math.max(228, Math.min(286, W * 0.16)))
        var minCardW = Math.round(Math.max(184, Math.min(212, W * 0.145)))
        var maxPanelW = Math.min(W - outer * 2, 1720)
        var innerMaxW = Math.max(220, maxPanelW - pad * 2)

        var fitW = n > 0 ? (innerMaxW - Math.max(0, n - 1) * gap) / n : idealCardW
        var scroll = false
        var cardW = idealCardW
        if (n > 0) {
            if (n <= 9 && fitW >= minCardW) {
                cardW = Math.floor(Math.min(idealCardW, fitW))
            } else {
                scroll = true
            }
        }

        var contentW = n > 0 ? n * cardW + (n - 1) * gap : 0
        var viewportW = Math.min(innerMaxW, contentW)
        var panelW = Math.round(Math.max(440, viewportW + pad * 2))
        panelW = Math.min(panelW, maxPanelW)

        var cardH = Math.round(Math.max(186, Math.min(248, cardW * 0.86)))
        var maxPanelH = H - outer * 2
        var availCardH = maxPanelH - pad * 2 - headerH - footerH - 22
        if (availCardH < cardH)
            cardH = Math.max(144, Math.floor(availCardH))

        var scrollH = scroll ? 6 : 0
        var panelH = Math.round(pad * 2 + headerH + cardH + footerH + scrollH + 8)
        panelH = Math.min(panelH, maxPanelH)

        return {
            outer: outer,
            gap: gap,
            pad: pad,
            headerH: headerH,
            footerH: footerH,
            cardW: cardW,
            cardH: cardH,
            contentW: contentW,
            viewportW: viewportW,
            panelW: panelW,
            panelH: panelH,
            scroll: scroll,
            scrollH: scrollH
        }
    }

    function _pickScreen() {
        var monitorName = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name) : ""
        var screens = Quickshell.screens || []
        for (var i = 0; i < screens.length; ++i) {
            if (monitorName !== "" && screens[i].name === monitorName)
                return screens[i]
        }
        if (PanelController.panelScreen)
            return PanelController.panelScreen
        return screens.length > 0 ? screens[0] : null
    }

    function _workspaceFocused(ws) {
        if (!ws)
            return false
        if (ws.focused === true)
            return true

        var fw = Hyprland.focusedWorkspace
        if (!fw)
            return false
        if (fw === ws)
            return true

        var a = String(ws.address || "")
        var b = String(fw.address || "")
        if (a !== "" && a === b)
            return true
        return String(ws.name || "") === String(fw.name || "")
    }

    // Підсвітка активного столу в поточній області. Для одного монітора —
    // його activeWorkspace (ws.active), навіть якщо фокус зараз на іншому
    // екрані; для «Усі монітори» зберігаємо стару поведінку — глобальний
    // сфокусований стіл.
    function _workspaceHighlighted(ws) {
        if (!ws)
            return false
        if (root.scopeShowsAll)
            return root._workspaceFocused(ws)
        if (ws.active === true)
            return true
        var m = root.scopeMonitor
        var active = m ? m.activeWorkspace : null
        if (!active)
            return false
        if (active === ws)
            return true
        var a = String(ws.address || "")
        var b = String(active.address || "")
        return a !== "" && a === b
    }

    function _indexOfFocusedWorkspace() {
        for (var i = 0; i < root.workspaceList.length; ++i) {
            if (root._workspaceHighlighted(root.workspaceList[i].workspace))
                return i
        }
        return 0
    }

    function _ensureSelectedVisible() {
        if (!rowFlick || rowFlick.width <= 0 || root.wsCount <= 0)
            return

        // Коли прокрутка не потрібна, завжди повертаємося на початок.
        // Це також прибирає застарілий contentX після зменшення кількості
        // столів або після попереднього відкриття з прокруткою.
        if (!root.metrics.scroll
                || rowFlick.contentWidth <= rowFlick.width + 1) {
            rowFlick.contentX = 0
            return
        }

        var step = root.metrics.cardW + root.metrics.gap
        var left = root.selectedIndex * step
        var right = left + root.metrics.cardW
        if (left < rowFlick.contentX) {
            rowFlick.contentX = left
        } else if (right > rowFlick.contentX + rowFlick.width) {
            rowFlick.contentX = Math.min(right - rowFlick.width,
                Math.max(0, rowFlick.contentWidth - rowFlick.width))
        }
    }

    function _moveSelection(delta) {
        if (root.wsCount <= 0)
            return
        var next = Math.max(0, Math.min(root.wsCount - 1,
            root.selectedIndex + delta))
        if (next !== root.selectedIndex) {
            root.selectedIndex = next
            root._ensureSelectedVisible()
        }
    }

    // ================= Перемикання / фокус (Hyprland Lua + classic) =================

    function _normAddress(addr) {
        var a = String(addr || "")
        if (a === "")
            return ""
        return a.indexOf("0x") === 0 ? a : ("0x" + a)
    }

    function _luaWorkspaceValue(name) {
        var s = String(name)
        var num = Number(s)
        if (!isNaN(num) && s.trim() !== "")
            return String(num)
        return "\"" + s.replace(/\\/g, "\\\\").replace(/"/g, "\\\"") + "\""
    }

    function _focusWindow(address) {
        var addr = root._normAddress(address)
        if (addr === "")
            return false
        if (Hyprland.usingLua) {
            Hyprland.dispatch(
                "hl.dsp.focus({window = hl.get_window(\"address:" + addr + "\")})")
        } else {
            Hyprland.dispatch("focuswindow address:" + addr)
        }
        return true
    }

    function _activateWorkspace(ws) {
        if (!ws)
            return
        // HyprlandWorkspace.activate() — C++-метод, який коректно працює
        // і з Lua-конфігом Hyprland 0.57, і з класичним конфігом.
        if (typeof ws.activate === "function")
            ws.activate()
        else
            Hyprland.dispatch("workspace " + String(ws.name))
    }

    function _moveWindowToWorkspace(address, wsName) {
        var addr = root._normAddress(address)
        if (addr === "" || wsName === "")
            return
        if (Hyprland.usingLua) {
            Hyprland.dispatch(
                "hl.dsp.window.move({window = hl.get_window(\"address:" + addr
                + "\"), workspace = " + root._luaWorkspaceValue(wsName)
                + ", follow = false})")
        } else {
            Hyprland.dispatch("movetoworkspacesilent " + wsName
                + ",address:" + addr)
        }
    }

    function activateWindow(toplevel) {
        if (!toplevel)
            return
        // Поки layer-surface має Exclusive-фокус, Hyprland ігнорує focuswindow.
        // Тому спочатку закриваємо Overview, а фокус переносимо після зняття
        // поверхні (див. closeTimer / pendingFocusTimer).
        root.pendingFocusAddress = root._normAddress(toplevel.address)
        root.close()
    }

    function activateWorkspace(ws) {
        root._activateWorkspace(ws)
        root.close()
    }

    // ================= Перетягування =================

    property var dragSource: null
    property string dragSourceWorkspace: ""
    property string dropWorkspaceName: ""
    property var dragScenePos: Qt.point(-1, -1)
    property string pendingFocusAddress: ""
    readonly property bool dragMode: root.dragSource !== null

    function beginDrag(toplevel, workspaceName) {
        if (!toplevel)
            return
        root.dragSource = toplevel
        root.dragSourceWorkspace = String(workspaceName || "")
        root.dropWorkspaceName = ""
        root.dragScenePos = Qt.point(-1, -1)
    }

    function updateDrag(sceneX, sceneY) {
        if (!root.dragSource)
            return
        root.dragScenePos = Qt.point(sceneX, sceneY)
        root.dropWorkspaceName = root._workspaceAt(sceneX, sceneY)
    }

    function finishDrag(sceneX, sceneY) {
        if (!root.dragSource)
            return
        var target = root._workspaceAt(sceneX, sceneY)
        var src = root.dragSource
        if (target !== "" && target !== root.dragSourceWorkspace) {
            // movetoworkspacesilent / follow=false: переносимо вікно, але не
            // змінюємо фокус і не перемикаємо активний стіл.
            root._moveWindowToWorkspace(src.address, target)
            root.toastKey = "workspaceoverview.window_moved_value"
            root.toastParams = { workspace: target }
            toastTimer.restart()
        }
        root._resetDrag()
    }

    function cancelDrag() {
        root._resetDrag()
    }

    function _resetDrag() {
        root.dragSource = null
        root.dragSourceWorkspace = ""
        root.dropWorkspaceName = ""
        root.dragScenePos = Qt.point(-1, -1)
    }

    property var _cardRegistry: []

    function registerCard(card) {
        if (!card)
            return
        if (_cardRegistry.indexOf(card) < 0)
            _cardRegistry.push(card)
    }

    function unregisterCard(card) {
        var i = _cardRegistry.indexOf(card)
        if (i >= 0)
            _cardRegistry.splice(i, 1)
    }

    function _workspaceAt(sceneX, sceneY) {
        for (var i = 0; i < _cardRegistry.length; ++i) {
            var card = _cardRegistry[i]
            if (!card || !card.visible)
                continue
            var p = card.mapToItem(null, 0, 0)
            if (sceneX >= p.x && sceneX <= p.x + card.width
                    && sceneY >= p.y && sceneY <= p.y + card.height)
                return String(card.workspaceName || "")
        }
        return ""
    }

    property string toastKey: ""
    property var toastParams: ({})
    readonly property string toastText: root.toastKey.length > 0
        ? I18n.t(root.toastKey, root.toastParams)
        : ""
    Timer {
        id: toastTimer
        interval: 1700
        onTriggered: {
            root.toastKey = ""
            root.toastParams = ({})
        }
    }

    // ================= Задній план =================
    //
    // Фон поверхні повністю прозорий: жодного QML-розмиття, scrim-вуалі чи
    // compositor-blur. Робочий стіл поза карткою WORKSPACES лишається 100%
    // чітким. Прозорий MouseArea лише закриває оверлей при кліку мимо панелі.

    MouseArea {
        anchors.fill: parent
        onClicked: if (!Config.screenshotMode) root.close()
    }

    // ================= Контент =================

    Item {
        id: contentRoot
        anchors.fill: parent
        opacity: root.shown ? 1.0 : 0.0
        scale: root.shown ? 1.0 : 0.972
        transformOrigin: Item.Center

        Behavior on opacity {
            NumberAnimation {
                duration: root.shown ? root.openDuration : root.closeDuration
                easing.type: Theme.easingStandard
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: root.shown ? root.openDuration : root.closeDuration
                easing.type: Theme.easingStandard
            }
        }

        // ---------- Центральна панель ----------
        // М'яка тінь під чіткою карткою WORKSPACES (лише навколо панелі,
        // не на весь екран).
        MultiEffect {
            anchors.fill: panel
            source: panel
            shadowEnabled: true
            shadowColor: Qt.rgba(0, 0, 0, 0.42)
            shadowBlur: 0.8
            shadowHorizontalOffset: 0
            shadowVerticalOffset: 8
            opacity: root.shown ? 1.0 : 0.0
        }

        Rectangle {
            id: panel
            x: Math.round((root.width - width) / 2)
            y: Math.round((root.height - height) / 2)
            width: root.metrics.panelW
            height: root.metrics.panelH
            radius: Theme.radiusXl
            color: Qt.rgba(Theme.bgMantle.r, Theme.bgMantle.g,
                Theme.bgMantle.b, 0.94)
            border.width: 1
            border.color: Theme.glassBorder
            clip: true

            // Кліки по порожніх місцях панелі не повинні закривати Overview.
            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            Behavior on width {
                NumberAnimation {
                    duration: Theme.animNormal
                    easing.type: Theme.easingStandard
                }
            }
            Behavior on height {
                NumberAnimation {
                    duration: Theme.animNormal
                    easing.type: Theme.easingStandard
                }
            }

            // Майже непрозора база + скло теми. Панель не «пливе» у blur.
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Theme.glassPopupSolid
            }

            GradientBg {
                anchors.fill: parent
                enabled: Theme.cfgGradientEnabled
                intensity: Theme.cfgGradientIntensity
                target: "surf"
                solidColor: "transparent"
                radius: parent.radius
                border.width: 0
                opacity: 0.38
            }

            // Декоративні ефекти теми — лише всередині панелі.
            ThemeEffectOverlay {
                radius: panel.radius
                maxParticles: root.metrics.panelW > 720 ? 18 : 10
                showBorder: false
                suspended: !root.shown
                visible: root.shown
            }

            // Тонка акцентна лінія зверху — візуальний підпис QuickShellUA.
            Rectangle {
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.topMargin: 1
                width: Math.min(72, parent.width * 0.16)
                height: 2
                radius: 1
                color: Theme.accent
                opacity: Theme.effectsEnabled ? 0.85 : 0.55
            }

            Item {
                id: panelContent
                anchors.fill: parent
                anchors.margins: root.metrics.pad

                // ---------- Заголовок ----------
                Item {
                    id: header
                    width: parent.width
                    height: root.metrics.headerH

                    RowLayout {
                        anchors.fill: parent
                        spacing: 12

                        Item {
                            Layout.fillHeight: true
                            Layout.preferredWidth: titleBlock.implicitWidth
                            implicitWidth: titleBlock.implicitWidth

                            Row {
                                id: titleBlock
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 12

                                Rectangle {
                                    width: 3
                                    height: 30
                                    radius: 1.5
                                    color: Theme.accent
                                    opacity: 0.95
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 2

                                    Text {
                                        text: I18n.t("workspaceoverview.workspaces")
                                        color: Theme.text
                                        font.pixelSize: 17
                                        font.bold: true
                                        font.family: Theme.fontMono
                                        font.letterSpacing: 1.8
                                    }

                                    Text {
                                        text: {
                                            var base = root.wsCount > 0
                                                ? root._pluralWorkspaces(root.wsCount)
                                                : I18n.t("workspaceoverview.no_workspaces")
                                            base += "  •  " + root._pluralWindows(root.totalWindows)
                                            if (root.focusedWorkspaceLabel !== "")
                                                base += I18n.t("workspaceoverview.active_with_label", {
                                                label: root.focusedWorkspaceLabel
                                            })
                                            return base
                                        }
                                        color: Theme.textMuted
                                        font.pixelSize: 10
                                        font.family: Theme.fontMono
                                        elide: Text.ElideRight
                                        width: Math.min(implicitWidth, panelContent.width - 120)
                                    }
                                }
                            }
                        }

                        // Компактний перемикач області: поточний монітор або «Усі».
                        // Клік або Tab змінює екран; меню немає.
                        Rectangle {
                            id: scopeChip
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: scopeRow.implicitWidth + 18
                            implicitHeight: 26
                            radius: Theme.radiusSm
                            color: scopeMa.containsMouse
                                ? Theme.glassCardHover : Theme.glassCard
                            border.width: 1
                            border.color: scopeMa.containsMouse
                                ? Theme.accent : Theme.glassBorder

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                            Row {
                                id: scopeRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰍹"
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }

                                Text {
                                    id: scopeText
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, 150)
                                    text: I18n.t("workspaceoverview.screen_value", { name: root.scopeLabel })
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                    elide: Text.ElideRight
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "›"
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                    font.bold: true
                                }
                            }

                            MouseArea {
                                id: scopeMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.cycleScope(1)
                            }
                        }

                        // Компактний ярлик «Профілі» (розкриває 3 кнопки по кліку або наведенню)
                        Rectangle {
                            id: profilesToggleChip
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: profToggleRow.implicitWidth + 16
                            implicitHeight: 26
                            radius: Theme.radiusSm
                            color: (root.profilesExpanded || profToggleMa.containsMouse)
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                : Theme.glassCard
                            border.width: 1
                            border.color: (root.profilesExpanded || profToggleMa.containsMouse)
                                ? Theme.accent : Theme.glassBorder

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                            Row {
                                id: profToggleRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰀻"
                                    color: root.profilesExpanded ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: I18n.t("workspaceoverview.profiles_label")
                                    color: root.profilesExpanded ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.profilesExpanded ? "▴" : "▾"
                                    color: root.profilesExpanded ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                            }

                            MouseArea {
                                id: profToggleMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: root.profilesExpanded = true
                                onClicked: root.profilesExpanded = !root.profilesExpanded
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Підказки клавіш у заголовку — лише коли панель широка.
                        Row {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 7
                            visible: root.metrics.panelW > 760

                            Repeater {
                                model: [
                                    { key: "← →", label: I18n.t("workspaceoverview.select") },
                                    { key: "Enter", label: I18n.t("workspaceoverview.switch") },
                                    { key: "Esc", label: I18n.t("workspaceoverview.close") },
                                    { key: "Tab", label: I18n.t("workspaceoverview.screen_2") }
                                ]
                                delegate: Row {
                                    spacing: 5

                                    Rectangle {
                                        radius: 6
                                        color: Theme.glassCard
                                        border.color: Theme.glassBorder
                                        border.width: 1
                                        implicitWidth: keyText.implicitWidth + 12
                                        implicitHeight: 20

                                        Text {
                                            id: keyText
                                            anchors.centerIn: parent
                                            text: modelData.key
                                            color: Theme.textSub
                                            font.pixelSize: 9
                                            font.bold: true
                                            font.family: Theme.fontMono
                                        }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.label
                                        color: Theme.textMuted
                                        font.pixelSize: 9
                                        font.family: Theme.fontMono
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            width: 28
                            height: 28
                            radius: Theme.radiusSm
                            color: closeMa.containsMouse
                                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g,
                                    Theme.accentRed.b, 0.18)
                                : Theme.glassCard
                            border.width: 1
                            border.color: closeMa.containsMouse
                                ? Theme.accentRed : Theme.glassBorder

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                anchors.centerIn: parent
                                text: "\u2715"
                                color: closeMa.containsMouse ? Theme.accentRed : Theme.textSub
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                font.bold: true
                            }

                            MouseArea {
                                id: closeMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.close()
                            }
                        }
                    }
                }

                // ---------- Висувна плашка «Профілі» (3 налаштовувані профілі) ----------
                Rectangle {
                    id: profilesDrawer
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: header.bottom
                    height: root.profilesExpanded ? (profilesDrawerCol.implicitHeight + 14) : 0
                    z: 25
                    clip: true
                    radius: Theme.radiusMd
                    color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b,
                        Config.themeOpacity >= 0.999 ? 1.0 : Math.max(0.92, Config.themeOpacity))
                    border.width: root.profilesExpanded ? 1 : 0
                    border.color: Theme.softBorder
                    opacity: root.profilesExpanded ? 1.0 : 0.0

                    Behavior on height {
                        enabled: Theme.animEnabled
                        NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
                    }
                    Behavior on opacity {
                        enabled: Theme.animEnabled
                        NumberAnimation { duration: Theme.animFast }
                    }

                    HoverHandler { id: drawerHover }

                    ColumnLayout {
                        id: profilesDrawerCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 7
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Repeater {
                                model: Config.workspaceProfiles

                                delegate: Rectangle {
                                    id: profBtn
                                    required property var modelData
                                    readonly property int appCount: {
                                        var arr = modelData && Array.isArray(modelData.apps) ? modelData.apps : []
                                        var cnt = 0
                                        for (var i = 0; i < arr.length; ++i) {
                                            if (arr[i] && String(arr[i].cmd || "").trim() !== "") cnt++
                                        }
                                        return cnt
                                    }

                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: Theme.radiusSm
                                    color: profBtnMa.containsMouse
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : Theme.glassCard
                                    border.width: 1
                                    border.color: profBtnMa.containsMouse ? Theme.accent : Theme.softBorder

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 7

                                        Text {
                                            text: String(profBtn.modelData.icon || "󰍹")
                                            color: profBtnMa.containsMouse ? Theme.accent : Theme.textSub
                                            font.family: Theme.fontMono
                                            font.pixelSize: 13
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: String(profBtn.modelData.name || profBtn.modelData.id)
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            visible: profBtn.appCount > 0
                                            text: String(profBtn.appCount)
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 10
                                        }
                                    }

                                    MouseArea {
                                        id: profBtnMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.launchWorkspaceProfile(profBtn.modelData)
                                    }
                                }
                            }
                        }

                        // Статус-повідомлення або м'яка пропозиція відкрити налаштування
                        RowLayout {
                            visible: root.profileToast !== ""
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: root.profileToast
                                color: root.profileToastNeedsSettings ? Theme.accentYellow : Theme.accentGreen
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }

                            Text {
                                visible: root.profileToastNeedsSettings
                                text: I18n.t("workspaceoverview.profile_open_settings")
                                color: Theme.accent
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Font.DemiBold

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.close()
                                        SurfaceRouter.open("controlCenter", "profiles")
                                    }
                                }
                            }
                        }
                    }
                }

                // ---------- Ряд карток ----------
                Item {
                    id: rowHost
                    width: parent.width
                    height: root.metrics.cardH + root.metrics.scrollH + 6
                    anchors.top: header.bottom
                    anchors.topMargin: 6

                    Flickable {
                        id: rowFlick
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: root.metrics.cardH
                        contentWidth: Math.max(cardRow.width, width)
                        contentHeight: root.metrics.cardH
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        flickableDirection: Flickable.HorizontalFlick
                        pressDelay: 0
                        interactive: root.metrics.scroll && root.wsCount > 0
                        pixelAligned: true

                        Behavior on contentX {
                            NumberAnimation {
                                duration: Theme.animNormal
                                easing.type: Theme.easingStandard
                            }
                        }

                        onContentWidthChanged: {
                            if (root.shown)
                                Qt.callLater(root._ensureSelectedVisible)
                        }

                        Row {
                            id: cardRow
                            height: root.metrics.cardH
                            spacing: root.metrics.gap
                            x: root.metrics.scroll ? 0
                                : Math.max(0, (rowFlick.width - width) / 2)

                            Repeater {
                                model: root.workspaceList

                                delegate: Item {
                                    id: cardSlot
                                    readonly property var wsEntry: modelData
                                    readonly property int wsIndex: index

                                    width: root.metrics.cardW
                                    height: root.metrics.cardH
                                    visible: wsIndex >= 0

                                    WorkspaceOverviewCard {
                                        id: card

                                        x: 0
                                        y: 0
                                        workspace: cardSlot.wsEntry ? cardSlot.wsEntry.workspace : null
                                        workspaceName: cardSlot.wsEntry
                                            ? String(cardSlot.wsEntry.name || "") : ""
                                        cardIndex: cardSlot.wsIndex
                                        cardWidth: cardSlot.width
                                        cardHeight: cardSlot.height
                                        shown: root.shown
                                        selected: root.selectedIndex === cardSlot.wsIndex
                                        activeWorkspace: root._workspaceHighlighted(
                                            cardSlot.wsEntry ? cardSlot.wsEntry.workspace : null)
                                        overviewVisible: root.visible && root.shown
                                        dragMode: root.dragMode
                                        dragSourceAddress: root.dragSource
                                            ? String(root.dragSource.address || "") : ""
                                        isDropTarget: root.dragMode
                                            && root.dropWorkspaceName === (cardSlot.wsEntry
                                                ? String(cardSlot.wsEntry.name || "") : "")
                                        windowRevision: root.windowRevision

                                        onCardHovered: root.selectedIndex = cardSlot.wsIndex
                                        onWorkspaceActivated: root.activateWorkspace(
                                            cardSlot.wsEntry ? cardSlot.wsEntry.workspace : null)
                                        onWindowActivated: function(toplevel) {
                                            root.activateWindow(toplevel)
                                        }
                                        onWindowDragStarted: function(toplevel) {
                                            root.beginDrag(toplevel,
                                                cardSlot.wsEntry ? cardSlot.wsEntry.name : "")
                                        }
                                        onWindowDragMoved: function(sceneX, sceneY) {
                                            root.updateDrag(sceneX, sceneY)
                                        }
                                        onWindowDragFinished: function(sceneX, sceneY) {
                                            root.finishDrag(sceneX, sceneY)
                                        }
                                        onWindowDragCanceled: root.cancelDrag()

                                        Component.onCompleted: root.registerCard(card)
                                        Component.onDestruction: root.unregisterCard(card)
                                    }
                                }
                            }
                        }
                    }

                    // Порожній стан (усі столи special / модель ще не готова).
                    Column {
                        anchors.centerIn: parent
                        spacing: 8
                        visible: root.wsCount === 0

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "\uf00a"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 30
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: I18n.t("workspaceoverview.no_workspaces_found")
                            color: Theme.textSub
                            font.pixelSize: 12
                            font.family: Theme.fontMono
                        }
                    }

                    // Тонкий індикатор горизонтальної прокрутки.
                    Item {
                        id: scrollTrack
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: rowFlick.bottom
                        anchors.topMargin: 4
                        height: 3
                        visible: root.metrics.scroll && root.wsCount > 0
                        opacity: visible ? 0.9 : 0.0

                        Rectangle {
                            anchors.fill: parent
                            radius: 1.5
                            color: Qt.rgba(Theme.glassBorder.r, Theme.glassBorder.g,
                                Theme.glassBorder.b, 0.45)
                        }

                        Rectangle {
                            radius: 1.5
                            height: parent.height
                            color: Theme.accent
                            opacity: 0.75
                            width: Math.max(24, parent.width
                                * Math.min(1, rowFlick.width
                                    / Math.max(1, rowFlick.contentWidth)))
                            x: rowFlick.contentWidth > rowFlick.width
                                ? (parent.width - width) * (rowFlick.contentX
                                    / (rowFlick.contentWidth - rowFlick.width)) : 0

                            Behavior on x {
                                NumberAnimation {
                                    duration: Theme.animFast
                                    easing.type: Theme.easingStandard
                                }
                            }
                        }
                    }
                }

                // ---------- Футер ----------
                Item {
                    id: footer
                    width: parent.width
                    height: root.metrics.footerH
                    anchors.bottom: parent.bottom

                    Rectangle {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 1
                        color: Qt.rgba(Theme.glassBorder.r, Theme.glassBorder.g,
                            Theme.glassBorder.b, 0.5)
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.topMargin: 1
                        spacing: 8

                        Text {
                            text: "\uf0c9"
                            color: root.dragMode ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            Layout.alignment: Qt.AlignVCenter
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            text: root.dragMode
                                ? I18n.t("workspaceoverview.release_over_the_desired_workspace")
                                : I18n.t("workspaceoverview.drag_the_window_to_another_workspace")
                            color: root.dragMode ? Theme.accent : Theme.textMuted
                            font.pixelSize: 10
                            font.family: Theme.fontMono
                            elide: Text.ElideRight
                        }

                        Row {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 10
                            visible: root.metrics.panelW > 620

                            Repeater {
                                model: root.metrics.panelW > 760
                                    ? [
                                        { key: "← →", label: I18n.t("workspaceoverview.select") },
                                        { key: "Enter", label: I18n.t("workspaceoverview.switch") },
                                        { key: "Esc", label: I18n.t("workspaceoverview.close") },
                                        { key: "Tab", label: I18n.t("workspaceoverview.screen_2") }
                                    ]
                                    : [
                                        { key: "← →", label: I18n.t("workspaceoverview.select") },
                                        { key: "Enter", label: I18n.t("workspaceoverview.switch") },
                                        { key: "Esc", label: I18n.t("workspaceoverview.close") }
                                    ]
                                delegate: Row {
                                    spacing: 5

                                    Rectangle {
                                        radius: 5
                                        color: Theme.glassCard
                                        border.color: Theme.glassBorder
                                        border.width: 1
                                        implicitWidth: keyText2.implicitWidth + 10
                                        implicitHeight: 19

                                        Text {
                                            id: keyText2
                                            anchors.centerIn: parent
                                            text: modelData.key
                                            color: Theme.textSub
                                            font.pixelSize: 9
                                            font.bold: true
                                            font.family: Theme.fontMono
                                        }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.label
                                        color: Theme.textMuted
                                        font.pixelSize: 9
                                        font.family: Theme.fontMono
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            visible: root.metrics.panelW <= 620
                            text: I18n.t("workspaceoverview.esc_to_close")
                            color: Theme.textMuted
                            font.pixelSize: 9
                            font.family: Theme.fontMono
                        }

                        Rectangle {
                            width: 7
                            height: 7
                            radius: 3.5
                            color: root.dragMode ? Theme.accent : Theme.accentGreen
                            opacity: 0.85
                            Layout.alignment: Qt.AlignVCenter
                        }
                    }
                }
            }
        }
    }

    // ================= Перетягування: візуальний «привид» =================

    Item {
        id: dragGhost
        visible: root.dragMode && root.dragScenePos.x >= 0
        enabled: false
        z: 500
        width: Math.min(240, root.width * 0.22)
        height: width * 0.62

        x: Math.max(8, Math.min(root.width - width - 8,
            root.dragScenePos.x + width * 0.18))
        y: Math.max(8, Math.min(root.height - height - 8,
            root.dragScenePos.y + height * 0.18))

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusMd
            color: Theme.glassPopupSolid
            border.width: root.dropWorkspaceName !== "" ? 2 : 1
            border.color: root.dropWorkspaceName !== ""
                ? Theme.accent : Theme.glassBorderHover
            opacity: 0.94

            Column {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 6

                Text {
                    width: parent.width
                    text: root.dragSource ? String(root.dragSource.title || I18n.t("workspaceoverview.window")) : ""
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    font.bold: true
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                }

                Text {
                    width: parent.width
                    text: root.dragSource
                        ? String((root.dragSource.lastIpcObject
                            && root.dragSource.lastIpcObject.class)
                            || (root.dragSource.wayland
                                ? root.dragSource.wayland.appId : "") || "")
                        : ""
                    color: Theme.textMuted
                    font.pixelSize: 10
                    font.family: Theme.fontMono
                    elide: Text.ElideRight
                }

                Item { width: 1; height: 4 }

                Text {
                    width: parent.width
                    text: root.dropWorkspaceName !== ""
                        ? I18n.t("workspaceoverview.workspace_drop_value", {
                            name: root.dropWorkspaceName
                        })
                        : I18n.t("workspaceoverview.drag_to_the_desired_workspace")
                    color: root.dropWorkspaceName !== ""
                        ? Theme.accent : Theme.textSub
                    font.pixelSize: 11
                    font.bold: root.dropWorkspaceName !== ""
                    font.family: Theme.fontMono
                    elide: Text.ElideRight
                }
            }
        }
    }

    // ================= Toast =================

    Rectangle {
        id: toast
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.metrics.outer + root.metrics.footerH
        width: toastText.implicitWidth + 28
        height: 34
        radius: Theme.radiusSm
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.accent
        opacity: root.toastText !== "" ? 0.96 : 0.0
        visible: opacity > 0.01
        z: 600

        Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

        Text {
            id: toastText
            anchors.centerIn: parent
            text: root.toastText
            color: Theme.text
            font.pixelSize: 10
            font.family: Theme.fontMono
        }
    }

    // ================= Клавіатура =================

    Item {
        id: keyCatcher
        anchors.fill: parent
        z: 400
        focus: root.keyboardActive
        Keys.enabled: root.keyboardActive

        Keys.onTabPressed: function(event) {
            root.cycleScope(event.modifiers & Qt.ShiftModifier ? -1 : 1)
            event.accepted = true
        }

        Keys.onBacktabPressed: function(event) {
            root.cycleScope(-1)
            event.accepted = true
        }

        Keys.onEscapePressed: function(event) {
            if (root.dragMode) {
                root.cancelDrag()
                event.accepted = true
                return
            }
            root.close()
            event.accepted = true
        }

        Keys.onLeftPressed: function(event) {
            root._moveSelection(-1)
            event.accepted = true
        }

        Keys.onRightPressed: function(event) {
            root._moveSelection(1)
            event.accepted = true
        }

        Keys.onUpPressed: function(event) {
            root._moveSelection(-1)
            event.accepted = true
        }

        Keys.onDownPressed: function(event) {
            root._moveSelection(1)
            event.accepted = true
        }

        Keys.onReturnPressed: function(event) {
            if (root.workspaceList[root.selectedIndex]) {
                root.activateWorkspace(
                    root.workspaceList[root.selectedIndex].workspace)
                event.accepted = true
            }
        }

        Keys.onEnterPressed: function(event) {
            if (root.workspaceList[root.selectedIndex]) {
                root.activateWorkspace(
                    root.workspaceList[root.selectedIndex].workspace)
                event.accepted = true
            }
        }
    }

    // ================= Таймери / очищення =================

    Timer {
        id: closeTimer
        interval: root.closeDuration + 40
        onTriggered: {
            root.closing = false
            root.visible = false
            root._resetDrag()
            // Повертаємо глобальне налаштування лише після того, як surface
            // справді зник, щоб під час анімації закриття курсор не змінив
            // фокус під панеллю.
            root._releaseFocusGuard()
            if (root.pendingFocusAddress !== "")
                pendingFocusTimer.restart()
        }
    }

    Timer {
        id: pendingFocusTimer
        interval: 70
        onTriggered: {
            if (root.visible) {
                root.pendingFocusAddress = ""
                return
            }
            var a = root.pendingFocusAddress
            root.pendingFocusAddress = ""
            if (a !== "")
                root._focusWindow(a)
        }
    }

    // Одноразове оновлення даних після появи нового вікна. Модель Hyprland
    // зазвичай оновлюється сама; refresh потрібен лише як страховка для
    // прив'язки Wayland-дескриптора (ScreencopyView).
    Timer {
        id: toplevelRefreshTimer
        interval: 180
        onTriggered: {
            if (root.shown && Hyprland.toplevels) {
                Hyprland.refreshToplevels()
                root.windowRevision++
            }
        }
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            var name = event ? String(event.name) : ""

            if (name === "createworkspacev2" || name === "destroyworkspacev2"
                    || name === "createworkspace" || name === "destroyworkspace"
                    || name === "renameworkspace" || name === "moveworkspacev2"
                    || name === "moveworkspace") {
                root.workspaceRevision++
            }

            // Підключення/від'єднання монітора або перезавантаження конфігу:
            // оновлюємо реальні моделі Hyprland лише поки Overview відкритий.
            if (name === "monitoradded" || name === "monitoraddedv2"
                    || name === "monitorremoved" || name === "monitorremovedv2"
                    || name === "configreloaded") {
                root.monitorRevision++
                if (root.shown) {
                    if (Hyprland.monitors)
                        Hyprland.refreshMonitors()
                    if (Hyprland.workspaces)
                        Hyprland.refreshWorkspaces()
                }
            }

            if (name === "openwindow" || name === "closewindow"
                    || name === "movewindowv2" || name === "movewindow"
                    || name === "windowtitlev2" || name === "windowtitle") {
                root.windowRevision++
                if (root.shown)
                    toplevelRefreshTimer.restart()
            }
        }
    }

    Connections {
        target: Hyprland.monitors
        function onValuesChanged() {
            root.monitorRevision++
            if (root.shown)
                Qt.callLater(root._reconcileScope)
        }
    }

    Connections {
        target: Hyprland.workspaces
        function onValuesChanged() {
            root.workspaceRevision++
        }
    }

    Connections {
        target: Hyprland.toplevels
        function onValuesChanged() {
            root.windowRevision++
        }
    }

    onWsCountChanged: {
        if (root.wsCount === 0) {
            root.selectedIndex = 0
        } else if (root.selectedIndex >= root.wsCount) {
            root.selectedIndex = root.wsCount - 1
        } else if (root.selectedIndex < 0) {
            root.selectedIndex = 0
        }
        if (root.shown)
            Qt.callLater(root._ensureSelectedVisible)
    }

    onVisibleChanged: {
        if (!root.visible) {
            root.keyboardActive = false
            root.profilesExpanded = false
            root._resetDrag()
        } else if (root.shown) {
            Qt.callLater(function() {
                if (root.shown && root.keyboardActive)
                    keyCatcher.forceActiveFocus()
            })
        }
    }

    Component.onCompleted: {
        if (Hyprland.monitors)
            Hyprland.refreshMonitors()
        if (Hyprland.workspaces)
            Hyprland.refreshWorkspaces()
        if (Hyprland.toplevels)
            Hyprland.refreshToplevels()
    }

    function _pluralWindows(n) {
        return I18n.plural("workspaceoverview.window_count",
                           Math.max(0, Number(n) || 0))
    }

    function _pluralWorkspaces(n) {
        return I18n.plural("workspaceoverview.workspace_count",
                           Math.max(0, Number(n) || 0))
    }
}
