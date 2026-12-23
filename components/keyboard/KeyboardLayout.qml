pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."
import "KeyboardLayoutLogic.js" as Logic

// ============================================================================
// KeyboardLayout — єдиний сервіс клавіатури QuickShellUA.
//
// Відповідає за:
//   • каталог системних XKB-розкладок (evdev.lst) і валідацію кодів;
//   • єдине визначення поточної розкладки (hyprctl devices + rawEvent
//     "activelayout"), яке використовують і індикатор, і сторінка налаштувань;
//   • застосування збережених у Config налаштувань до Hyprland через IPC
//     (input:kb_layout / input:kb_options), перевірку результату та
//     відновлення після запуску оболонки / reload конфігурації Hyprland;
//   • перевірку конфліктів із біндами Hyprland і безпечний динамічний бінд
//     лише для власної комбінації (з описом-маркером QuickShellUA).
//
// Жодного постійного опитування немає: тільки події Hyprland, одноразові
// debounce-таймери та короткі IPC-команди. Глобальні налаштування Hyprland
// і чуже розміщення розкладок не змінюються.
// ============================================================================
QtObject {
    id: root

    readonly property string managedBindDescription: "QuickShellUA keyboard layout"
    readonly property string managedBindCommand: "quickshell ipc call keyboardlayout next"
    readonly property int maxLayouts: Logic.MAX_LAYOUTS

    // ---------------- Каталог XKB ----------------
    property var catalog: []
    property var catalogMap: Logic.buildMap(catalog)
    property bool catalogLoaded: false
    property var _parsedCatalog: []
    property string _catalogLanguage: ""

    property Connections _i18nConnections: Connections {
        target: I18n
        function onLanguageChanged() {
            root._rebuildCatalog()
        }
    }

    function _rebuildCatalog() {
        root._catalogLanguage = I18n.language
        root.catalog = root._parsedCatalog.length > 0
            ? Logic.buildCatalog(root._parsedCatalog)
            : Logic.fallbackCatalog()
        root.catalogMap = Logic.buildMap(root.catalog)
    }

    Component.onCompleted: root._rebuildCatalog()

    // ---------------- Дані Hyprland ----------------
    property var hyprBinds: []
    property bool bindsLoaded: false
    property int bindsRevision: 0
    property var keyboards: []

    // ---------------- Поточна розкладка (єдине джерело) ----------------
    property var activeLayouts: ["us", "ua"]
    property int activeIndex: 0
    property string activeCode: "us"
    property string activeDisplay: "EN"
    property string activeKeymap: ""
    property string activeLayoutString: ""

    // ---------------- Стан застосування ----------------
    property bool applyBusy: false
    property string applyStageKey: ""
    property var applyStageParams: ({})
    readonly property string applyStage: applyStageKey === ""
        ? "" : I18n.t(applyStageKey, applyStageParams)
    property string lastErrorKey: ""
    property var lastErrorParams: ({})
    property string lastErrorDetailKey: ""
    property var lastErrorDetailParams: ({})
    property string lastSuccessKey: ""
    readonly property string lastError: {
        if (root.lastErrorKey === "")
            return ""
        var p = ({})
        for (var k in root.lastErrorParams)
            p[k] = root.lastErrorParams[k]
        if (root.lastErrorDetailKey !== "")
            p.error = I18n.t(root.lastErrorDetailKey, root.lastErrorDetailParams)
        return I18n.t(root.lastErrorKey, p)
    }
    readonly property string lastSuccess: root.lastSuccessKey === ""
        ? "" : I18n.t(root.lastSuccessKey)

    function _setApplyStage(key, params) {
        root.applyStageKey = String(key || "")
        root.applyStageParams = params && typeof params === "object" ? params : ({})
    }

    function _clearLastResult() {
        root.lastErrorKey = ""
        root.lastErrorParams = ({})
        root.lastErrorDetailKey = ""
        root.lastErrorDetailParams = ({})
        root.lastSuccessKey = ""
    }

    function _verifyError(key, params) {
        return {
            ok: false,
            error: I18n.t(key, params || ({})),
            errorKey: String(key || "keyboard.keyboardlayout.apply_error"),
            errorParams: params || ({})
        }
    }

    signal applyFinished(bool ok)
    signal activeChanged()
    signal bindsUpdated()

    // ---------------- Внутрішній стан ----------------
    property bool _started: false
    property string _preferredKeyboard: ""
    property string _activeManagedBind: ""
    property bool _switching: false

    property bool _devicesRunning: false
    property bool _devicesAgain: false
    property bool _bindsRunning: false
    property bool _bindsAgain: false
    property bool _reconcileBusy: false
    property bool _reconcileQueued: false

    property var _cmdQueue: []
    property var _cmdCurrent: null

    property var _pendingValidated: null
    property var _pendingOpts: null

    // ========================================================================
    // Системний список XKB-розкладок (/usr/share/X11/xkb/rules/evdev.lst)
    // ========================================================================
    property FileView _rulesFile: FileView {
        path: "/usr/share/X11/xkb/rules/evdev.lst"
        blockLoading: true
        printErrors: false
        onLoaded: root.ingestRules(text())
        onLoadFailed: function(error) {
            root._parsedCatalog = []
            root._rebuildCatalog()
            root.catalogLoaded = true
            if (root._started)
                root.scheduleReconcile(180)
        }
    }

    function ingestRules(raw) {
        root._parsedCatalog = Logic.parseEvdevLayouts(raw)
        root._rebuildCatalog()
        root.catalogLoaded = true
    }

    function layoutInfo(code) {
        return Logic.layoutInfo(root.catalogMap, code)
    }

    function layoutLabel(code) {
        return String(Logic.layoutInfo(root.catalogMap, code).label || "")
    }

    function layoutDisplay(code) {
        return Logic.displayCode(code)
    }

    // ========================================================================
    // Події Hyprland (без polling)
    // ========================================================================
    property Connections _hyprEvents: Connections {
        target: Hyprland
        function onRawEvent(event) {
            var name = event ? String(event.name || "") : ""
            if (name === "activelayout") {
                var data = event ? String(event.data || "") : ""
                var comma = data.indexOf(",")
                var kbName = comma > 0 ? data.substring(0, comma) : ""
                if (kbName.length > 0)
                    root._preferredKeyboard = kbName
                root.scheduleActiveRefresh()
            } else if (name === "activedevice") {
                var devData = event ? String(event.data || "") : ""
                if (devData.length > 0)
                    root._preferredKeyboard = devData
                root.scheduleActiveRefresh()
            } else if (name === "configreloaded") {
                // Hyprland reload повертає значення з hyprland.lua — повертаємо
                // збережені налаштування QuickShellUA, якщо вони відрізняються.
                root.scheduleReconcile(380)
            }
        }
    }

    property Timer _activeTimer: Timer {
        interval: 120
        repeat: false
        onTriggered: root.refreshDevices()
    }

    property Timer _reconcileTimer: Timer {
        interval: 350
        repeat: false
        onTriggered: root.reconcileSaved()
    }

    function scheduleActiveRefresh() {
        root._activeTimer.restart()
    }

    function scheduleReconcile(delay) {
        if (!root._started)
            return
        root._reconcileTimer.interval = delay && delay > 0 ? delay : 350
        root._reconcileTimer.restart()
    }

    // ========================================================================
    // Черга коротких IPC-команд (hyprctl)
    // ========================================================================
    property Process _cmdProc: Process {
        id: cmdProc
        stdout: StdioCollector {
            id: cmdOut
            waitForEnd: true
        }
        stderr: StdioCollector {
            id: cmdErr
            waitForEnd: true
        }
        onExited: function(code, status) {
            var cur = root._cmdCurrent
            root._cmdCurrent = null
            var out = String(cmdOut.text || "")
            var err = String(cmdErr.text || "").trim()
            if (cur && cur.onDone)
                cur.onDone(code, out, err)
            root._runNextCommand()
        }
    }

    function runCommand(cmd, onDone) {
        root._cmdQueue.push({ cmd: cmd, onDone: onDone })
        if (!root._cmdCurrent && !cmdProc.running)
            root._runNextCommand()
    }

    function _runNextCommand() {
        if (root._cmdCurrent || cmdProc.running)
            return
        if (root._cmdQueue.length === 0)
            return
        var item = root._cmdQueue.shift()
        root._cmdCurrent = item
        cmdProc.command = item.cmd
        cmdProc.running = true
    }

    // ========================================================================
    // Читання пристроїв і біндів
    // ========================================================================
    property Process _devicesProc: Process {
        id: devicesProc
        command: ["hyprctl", "-j", "devices"]
        stdout: StdioCollector {
            id: devicesOut
            waitForEnd: true
        }
        onExited: function(code, status) {
            root._devicesRunning = false
            if (code === 0)
                root.ingestDevices(devicesOut.text)
            if (root._devicesAgain) {
                root._devicesAgain = false
                root.refreshDevices()
            }
        }
    }

    function refreshDevices() {
        if (!root._started)
            return
        if (root._devicesRunning) {
            root._devicesAgain = true
            return
        }
        root._devicesRunning = true
        if (HyprService.active && HyprService.available) {
            HyprService.query("j/devices", function(ok, data) {
                root._devicesRunning = false
                if (ok && data)
                    root.ingestDevices(JSON.stringify(data))
                if (root._devicesAgain) {
                    root._devicesAgain = false
                    root.refreshDevices()
                }
            })
            return
        }
        root._devicesProc.command = ["hyprctl", "-j", "devices"]
        root._devicesProc.running = true
    }

    function _parseKeyboard(k) {
        if (!k || k.name === undefined)
            return null
        return {
            name: String(k.name || ""),
            layout: String(k.layout || ""),
            options: String(k.options || ""),
            activeIndex: Math.max(0, Math.round(Number(k.active_layout_index) || 0)),
            activeKeymap: String(k.active_keymap || ""),
            main: k.main === true
        }
    }

    function _splitLayouts(layoutString) {
        var parts = String(layoutString || "").split(",")
        var out = []
        for (var i = 0; i < parts.length; ++i) {
            var c = Logic.normalizeLayoutCode(parts[i])
            if (c !== "")
                out.push(c)
        }
        return out
    }

    function _equalsIgnoreSpace(a, b) {
        return String(a || "").replace(/\s+/g, "").toLowerCase()
            === String(b || "").replace(/\s+/g, "").toLowerCase()
    }

    function ingestDevices(raw) {
        var parsed = null
        try {
            parsed = JSON.parse(String(raw || ""))
        } catch (e) {
            return
        }
        var source = parsed && Array.isArray(parsed.keyboards) ? parsed.keyboards : []
        var list = []
        for (var i = 0; i < source.length; ++i) {
            var kb = root._parseKeyboard(source[i])
            if (kb && kb.name.length > 0)
                list.push(kb)
        }
        root.keyboards = list

        var chosen = null
        // Пріоритет: клавіатура, на якій щойно перемкнули розкладку (подія).
        if (root._preferredKeyboard.length > 0) {
            for (var p = 0; p < list.length; ++p) {
                if (list[p].name === root._preferredKeyboard && list[p].layout !== "") {
                    chosen = list[p]
                    break
                }
            }
        }
        // Далі — основна клавіатура Hyprland (main: true).
        if (!chosen) {
            for (var m = 0; m < list.length; ++m) {
                if (list[m].main && list[m].layout !== "") {
                    chosen = list[m]
                    break
                }
            }
        }
        // Запасний варіант — перша клавіатура з налаштованими розкладками.
        if (!chosen) {
            for (var f = 0; f < list.length; ++f) {
                if (list[f].layout !== "") {
                    chosen = list[f]
                    break
                }
            }
        }
        if (!chosen && list.length > 0)
            chosen = list[0]
        if (!chosen)
            return

        var codes = root._splitLayouts(chosen.layout)
        if (codes.length === 0)
            codes = (Config.keyboardLayouts && Config.keyboardLayouts.length > 0)
                ? Config.keyboardLayouts.slice() : ["us"]
        var idx = chosen.activeIndex
        if (idx < 0)
            idx = 0
        if (idx >= codes.length)
            idx = codes.length - 1

        root.activeLayouts = codes
        root.activeIndex = idx
        root.activeCode = String(codes[idx]).toLowerCase()
        root.activeDisplay = Logic.displayCode(root.activeCode)
        root.activeKeymap = chosen.activeKeymap
        root.activeLayoutString = chosen.layout
        root.activeChanged()
    }

    property Process _bindsProc: Process {
        id: bindsProc
        command: ["hyprctl", "-j", "binds"]
        stdout: StdioCollector {
            id: bindsOut
            waitForEnd: true
        }
        onExited: function(code, status) {
            root._bindsRunning = false
            if (code === 0)
                root.ingestBinds(bindsOut.text)
            if (root._bindsAgain) {
                root._bindsAgain = false
                root.refreshBinds()
            }
        }
    }

    function refreshBinds() {
        if (!root._started)
            return
        if (root._bindsRunning) {
            root._bindsAgain = true
            return
        }
        root._bindsRunning = true
        root._bindsProc.command = ["hyprctl", "-j", "binds"]
        root._bindsProc.running = true
    }

    function ingestBinds(raw) {
        var parsed = null
        try {
            parsed = JSON.parse(String(raw || "[]"))
        } catch (e) {
            return
        }
        root.hyprBinds = Array.isArray(parsed) ? parsed : []
        root.bindsLoaded = true
        root.bindsRevision++
        root.bindsUpdated()
    }

    // ========================================================================
    // Застосування налаштувань
    // ========================================================================
    function validateDraft(draft) {
        var d = draft || ({})
        var layoutRes = Logic.validateLayouts(d.layouts, root.catalogMap)
        if (!layoutRes.ok)
            return {
                ok: false,
                error: layoutRes.error,
                errorKey: layoutRes.errorKey || "keyboard.keyboardlayout.apply_error",
                errorParams: layoutRes.errorParams || ({})
            }
        var hotkey = Logic.resolveHotkey(d.hotkey, d.customShortcut)
        if (!hotkey.ok)
            return {
                ok: false,
                error: hotkey.error,
                errorKey: hotkey.errorKey || "keyboard.keyboardlayout.apply_error",
                errorParams: hotkey.errorParams || ({})
            }
        return {
            ok: true,
            error: "",
            errorKey: "",
            errorParams: ({}),
            layouts: layoutRes.layouts,
            hotkey: hotkey,
            indicatorEnabled: d.indicatorEnabled !== false,
            panelVisible: d.panelVisible !== false
        }
    }

    function _luaQuote(value) {
        return '"' + String(value === undefined || value === null ? "" : value)
            .replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"'
    }

    function _commandFailed(code, out, err) {
        if (code !== 0)
            return true
        var e = String(err || "")
        var o = String(out || "")
        return /(^|\n)\s*error\s*[:\[]/i.test(e) || /(^|\n)\s*error\s*[:\[]/i.test(o)
    }

    // Застосування input:kb_layout / input:kb_options.
    // Основний шлях для Lua-конфігу — hl.config через hyprctl eval.
    function _applyKbRaw(layoutStr, optionStr, useLua, onDone) {
        if (useLua) {
            var lua = "hl.config({input={kb_layout=" + root._luaQuote(layoutStr)
                + ", kb_options=" + root._luaQuote(optionStr) + "}})"
            root.runCommand(["hyprctl", "eval", lua], function(code, out, err) {
                if (root._commandFailed(code, out, err)) {
                    onDone(false, String(err || out || I18n.t("keyboard.keyboardlayout.hyprctl_eval_failed")).trim())
                    return
                }
                onDone(true, "")
            })
            return
        }
        // Класичний fallback (не-Lua конфіг або якщо eval не застосував зміни).
        root.runCommand(["hyprctl", "keyword", "input:kb_layout", layoutStr], function(code, out, err) {
            if (root._commandFailed(code, out, err)) {
                onDone(false, String(err || out || "input:kb_layout").trim())
                return
            }
            root.runCommand(["hyprctl", "keyword", "input:kb_options", optionStr], function(code2, out2, err2) {
                if (root._commandFailed(code2, out2, err2)) {
                    onDone(false, String(err2 || out2 || "input:kb_options").trim())
                    return
                }
                onDone(true, "")
            })
        })
    }

    function _mainKeyboardFromJson(raw) {
        var parsed = null
        try {
            parsed = JSON.parse(String(raw || ""))
        } catch (e) {
            return null
        }
        var src = parsed && Array.isArray(parsed.keyboards) ? parsed.keyboards : []
        var list = []
        for (var i = 0; i < src.length; ++i) {
            var kb = root._parseKeyboard(src[i])
            if (kb && kb.name.length > 0 && kb.layout !== "")
                list.push(kb)
        }
        if (root._preferredKeyboard.length > 0) {
            for (var p = 0; p < list.length; ++p)
                if (list[p].name === root._preferredKeyboard)
                    return list[p]
        }
        for (var m = 0; m < list.length; ++m)
            if (list[m].main)
                return list[m]
        return list.length > 0 ? list[0] : null
    }

    // Перевірка: getoption + реальний стан основної клавіатури в devices.
    function verifyKb(layoutStr, optionStr, onDone) {
        root.runCommand(["hyprctl", "-j", "getoption", "input:kb_layout"], function(code, out, err) {
            if (code !== 0) {
                onDone(root._verifyError("keyboard.keyboardlayout.could_not_read_input_kb_layout"))
                return
            }
            var gotLayout = ""
            try {
                var obj = JSON.parse(String(out || "{}"))
                gotLayout = String(obj.str === undefined || obj.str === null ? "" : obj.str)
            } catch (e) {
                onDone(root._verifyError("keyboard.keyboardlayout.invalid_input_kb_layout_response"))
                return
            }
            if (!root._equalsIgnoreSpace(gotLayout, layoutStr)) {
                onDone(root._verifyError("keyboard.keyboardlayout.input_kb_layout_mismatch", {
                    got: gotLayout, expected: layoutStr
                }))
                return
            }
            root.runCommand(["hyprctl", "-j", "getoption", "input:kb_options"], function(code2, out2, err2) {
                if (code2 !== 0) {
                    onDone(root._verifyError("keyboard.keyboardlayout.could_not_read_input_kb_options"))
                    return
                }
                var gotOpt = ""
                try {
                    var obj2 = JSON.parse(String(out2 || "{}"))
                    gotOpt = String(obj2.str === undefined || obj2.str === null ? "" : obj2.str)
                } catch (e2) {
                    onDone(root._verifyError("keyboard.keyboardlayout.invalid_input_kb_options_response"))
                    return
                }
                if (String(gotOpt).trim() !== String(optionStr).trim()) {
                    onDone(root._verifyError("keyboard.keyboardlayout.input_kb_options_mismatch", {
                        got: gotOpt, expected: optionStr
                    }))
                    return
                }
                root.runCommand(["hyprctl", "-j", "devices"], function(code3, out3, err3) {
                    if (code3 !== 0) {
                        onDone(root._verifyError("keyboard.keyboardlayout.could_not_verify_keyboards_in_hyprland"))
                        return
                    }
                    var kb = root._mainKeyboardFromJson(out3)
                    if (!kb) {
                        onDone({ ok: true, error: "" })
                        return
                    }
                    if (!root._equalsIgnoreSpace(kb.layout, layoutStr)) {
                        onDone(root._verifyError("keyboard.keyboardlayout.keyboard_has_layout_mismatch", {
                            name: kb.name, layout: kb.layout
                        }))
                        return
                    }
                    if (String(kb.options || "").trim() !== String(optionStr).trim()) {
                        onDone(root._verifyError("keyboard.keyboardlayout.keyboard_has_options_mismatch", {
                            name: kb.name, options: kb.options
                        }))
                        return
                    }
                    onDone({ ok: true, error: "" })
                })
            })
        })
    }

    function _unbindLua(combo, onDone) {
        if (!combo) {
            onDone()
            return
        }
        if (Hyprland.usingLua) {
            var lua = "pcall(function() hl.unbind(" + root._luaQuote(combo) + ") end)"
            root.runCommand(["hyprctl", "eval", lua], function(code, out, err) {
                onDone()
            })
        } else {
            root.runCommand(["hyprctl", "keyword", "unbind", combo], function(code, out, err) {
                onDone()
            })
        }
    }

    function _unbindAll(combos, index, onDone) {
        if (index >= combos.length) {
            onDone()
            return
        }
        root._unbindLua(combos[index], function() {
            root._unbindAll(combos, index + 1, onDone)
        })
    }

    function _bindManaged(combo, onDone) {
        if (Hyprland.usingLua) {
            var lua = "hl.bind(" + root._luaQuote(combo)
                + ", hl.dsp.exec_cmd(" + root._luaQuote(root.managedBindCommand)
                + "), {description=" + root._luaQuote(root.managedBindDescription) + "})"
            root.runCommand(["hyprctl", "eval", lua], function(code, out, err) {
                if (root._commandFailed(code, out, err)) {
                    onDone(false, String(err || out || I18n.t("keyboard.keyboardlayout.hl_bind_ended_with_an_error")).trim())
                    return
                }
                onDone(true, "")
            })
        } else {
            root.runCommand(["hyprctl", "keyword", "bind",
                combo + ",exec," + root.managedBindCommand], function(code, out, err) {
                if (root._commandFailed(code, out, err)) {
                    onDone(false, String(err || out || I18n.t("keyboard.keyboardlayout.bind_failed_with_an_error")).trim())
                    return
                }
                onDone(true, "")
            })
        }
    }

    function _verifyManagedBind(combo, onDone) {
        root.runCommand(["hyprctl", "-j", "binds"], function(code, out, err) {
            if (code !== 0) {
                onDone(false)
                return
            }
            root.ingestBinds(out)
            onDone(Logic.hasManagedBind(combo, root.hyprBinds, root.managedBindDescription))
        })
    }

    function _collectOldManagedBinds() {
        var out = []
        function add(c) {
            var combo = String(c || "")
            if (combo === "" || out.indexOf(combo) >= 0)
                return
            if (Logic.hasManagedBind(combo, root.hyprBinds, root.managedBindDescription))
                out.push(combo)
        }
        add(root._activeManagedBind)
        var saved = Logic.resolveHotkey(Config.keyboardHotkey, Config.keyboardCustomShortcut)
        if (saved.ok)
            add(saved.bindCombo)
        return out
    }

    function applyDraft(draft, opts) {
        if (root.applyBusy)
            return false
        root.applyBusy = true
        root._setApplyStage("keyboard.keyboardlayout.checking_settings")
        root._clearLastResult()
        var options = opts || ({})
        root._pendingOpts = options

        var validated = root.validateDraft(draft)
        if (!validated.ok) {
            root._finishApply(false, validated.errorKey, validated.errorParams, options)
            return false
        }
        root._pendingValidated = validated

        // Свіжий список біндов перед перевіркою конфліктів.
        root.runCommand(["hyprctl", "-j", "binds"], function(code, out, err) {
            if (code !== 0) {
                root._finishApply(false, "keyboard.keyboardlayout.failed_to_check_active_hyprland_binds", {}, options)
                return
            }
            root.ingestBinds(out)
            var conflict = Logic.findBindConflict(validated.hotkey, root.hyprBinds,
                root.managedBindDescription)
            if (conflict) {
                var comboLabel = conflict.key
                    ? Logic.conflictLabel(conflict)
                    : String(validated.hotkey.display || "")
                root._finishApply(false,
                    "keyboard.keyboardlayout.conflict_value", { combo: comboLabel },
                    options)
                return
            }
            root._executeApply()
        })
        return true
    }

    function _executeApply() {
        var v = root._pendingValidated
        var opts = root._pendingOpts || ({})
        if (!v) {
            root._finishApply(false, "keyboard.keyboardlayout.internal_application_error", {}, opts)
            return
        }
        var layoutStr = v.layouts.join(",")
        var optStr = v.hotkey.xkbOption || ""
        var bindCombo = v.hotkey.bindCombo || ""

        root._setApplyStage("keyboard.keyboardlayout.applying_layouts")
        root._applyKbRaw(layoutStr, optStr, Hyprland.usingLua === true, function(ok, err) {
            if (!ok) {
                root._finishApply(false,
                    "keyboard.keyboardlayout.hyprland_rejected_keyboard_options_value",
                    { error: err || "" }, opts,
                    err ? "" : "wallpaperservice.unknown_error")
                return
            }
            root._setApplyStage("wallpaperservice.verifying_result")
            root.verifyKb(layoutStr, optStr, function(res) {
                if (!res.ok) {
                    // Якщо Lua-шлях не застосував зміни до клавіатур — пробуємо keyword.
                    if (Hyprland.usingLua === true) {
                        root._applyKbRaw(layoutStr, optStr, false, function(ok2, err2) {
                            if (!ok2) {
                                var dk = err2 ? "" : String(res.errorKey || "")
                                root._finishApply(false,
                                    "keyboard.keyboardlayout.failed_to_apply_keyboard_options_value",
                                    { error: err2 || (dk === "" ? String(res.error || "") : "") },
                                    opts, dk, res.errorParams || ({}))
                                return
                            }
                            root.verifyKb(layoutStr, optStr, function(res2) {
                                if (!res2.ok) {
                                    root._finishApply(false,
                                        "keyboard.keyboardlayout.hyprland_did_not_apply_keyboard_settings_value",
                                        { error: "" }, opts,
                                        String(res2.errorKey || "keyboard.keyboardlayout.apply_error"),
                                        res2.errorParams || ({}))
                                    return
                                }
                                root._applyBindStage(v, bindCombo, opts)
                            })
                        })
                        return
                    }
                    root._finishApply(false,
                        "keyboard.keyboardlayout.hyprland_did_not_apply_keyboard_settings_value",
                        { error: "" }, opts,
                        String(res.errorKey || "keyboard.keyboardlayout.apply_error"),
                        res.errorParams || ({}))
                    return
                }
                root._applyBindStage(v, bindCombo, opts)
            })
        })
    }

    function _applyBindStage(v, bindCombo, opts) {
        root._setApplyStage(bindCombo !== ""
            ? "keyboard.keyboardlayout.hotkey_settings"
            : "keyboard.keyboardlayout.saving_settings")
        var oldBinds = root._collectOldManagedBinds()
        root._unbindAll(oldBinds, 0, function() {
            function finishBindOk() {
                root._persistApplied(v, bindCombo, opts)
            }
            if (bindCombo === "") {
                finishBindOk()
                return
            }
            root._bindManaged(bindCombo, function(ok, err) {
                if (!ok) {
                    root._finishApply(false,
                        "keyboard.keyboardlayout.failed_to_create_hyprland_bind_value",
                        { combo: v.hotkey.display, error: err || "" }, opts,
                        err ? "" : "keyboard.keyboardlayout.error")
                    return
                }
                root._verifyManagedBind(bindCombo, function(present) {
                    if (!present) {
                        root._finishApply(false,
                            "keyboard.keyboardlayout.hyprland_has_not_confirmed_bind_value",
                            { combo: v.hotkey.display }, opts)
                        return
                    }
                    finishBindOk()
                })
            })
        })
    }

    function _persistApplied(v, bindCombo, opts) {
        var persist = opts.persist !== false
        if (persist) {
            var customSaved = v.hotkey.mode === "custom"
                ? String(v.hotkey.customShortcut || "") : ""
            Config.setKeyboardSettings(v.layouts, v.hotkey.mode, customSaved, v.indicatorEnabled)
            if (opts.persistPanel !== false)
                root._applyPanelVisibility(opts.panelVisible !== false)
            Config.save()
        }
        root._activeManagedBind = bindCombo
        root.refreshDevices()
        root.refreshBinds()
        root._finishApply(true, "keyboard.keyboardlayout.keyboard_setting_applied", {}, opts)
    }

    function _finishApply(ok, messageKey, messageParams, opts, detailKey, detailParams) {
        root.applyBusy = false
        root._setApplyStage("")
        if (ok) {
            root.lastSuccessKey = String(messageKey || "")
                || "keyboard.keyboardlayout.keyboard_setting_applied"
            root.lastErrorKey = ""
            root.lastErrorParams = ({})
            root.lastErrorDetailKey = ""
            root.lastErrorDetailParams = ({})
        } else {
            root.lastErrorKey = String(messageKey || "")
                || "keyboard.keyboardlayout.apply_error"
            root.lastErrorParams = messageParams && typeof messageParams === "object"
                ? messageParams : ({})
            root.lastErrorDetailKey = String(detailKey || "")
            root.lastErrorDetailParams = detailParams && typeof detailParams === "object"
                ? detailParams : ({})
            root.lastSuccessKey = ""
        }
        if (!opts || opts.silent !== true)
            root.applyFinished(ok)
    }

    // ========================================================================
    // Розміщення індикатора на панелі через існуючий Panel.layout
    // ========================================================================
    function _panelModuleState() {
        var cur = Config.normalizeLayout(Config.panelLayout)
        var zones = ["left", "center", "right"]
        for (var z = 0; z < zones.length; ++z) {
            var list = cur[zones[z]]
            for (var i = 0; i < list.length; ++i) {
                if (list[i] && list[i].id === "keyboardlayout")
                    return { zone: zones[z], index: i }
            }
        }
        return { zone: "", index: -1 }
    }

    function panelModuleOnPanel() {
        return root._panelModuleState().zone !== ""
    }

    function _applyPanelVisibility(visible) {
        var cur = Config.normalizeLayout(Config.panelLayout)
        var state = root._panelModuleState()
        if (visible) {
            if (state.zone !== "")
                return
            var mod = null
            for (var d = cur.disabled.length - 1; d >= 0; --d) {
                if (cur.disabled[d] && cur.disabled[d].id === "keyboardlayout") {
                    mod = cur.disabled.splice(d, 1)[0]
                    break
                }
            }
            if (!mod) {
                mod = { id: "keyboardlayout", size: "normal", display: "both", enabled: true }
            }
            mod.enabled = true
            if (!mod.size) mod.size = "normal"
            if (!mod.display) mod.display = "both"
            var zone = "right"
            var insertAt = cur.right.length
            for (var c = 0; c < cur.center.length; ++c) {
                if (cur.center[c] && cur.center[c].id === "clock") {
                    zone = "center"
                    insertAt = c + 1
                    break
                }
            }
            cur[zone].splice(insertAt, 0, mod)
            Config.setPanelLayout(cur)
            return
        }
        if (state.zone === "")
            return
        var removed = cur[state.zone].splice(state.index, 1)[0]
        if (!removed)
            return
        removed.enabled = false
        for (var x = cur.disabled.length - 1; x >= 0; --x) {
            if (cur.disabled[x] && cur.disabled[x].id === "keyboardlayout")
                cur.disabled.splice(x, 1)
        }
        cur.disabled.push(removed)
        Config.setPanelLayout(cur)
    }

    // ========================================================================
    // Відновлення збережених налаштувань після запуску / reload Hyprland
    // ========================================================================
    function bootstrap() {
        if (root._started)
            return
        root._started = true
        if (!root.catalogLoaded && root._rulesFile && root._rulesFile.loaded)
            root.ingestRules(root._rulesFile.text())
        root.refreshDevices()
        root.refreshBinds()
        root.scheduleReconcile(220)
    }

    function refreshNow() {
        if (!root._started)
            root.bootstrap()
        root.refreshDevices()
        root.refreshBinds()
    }

    function reconcileSaved() {
        if (!root._started)
            return
        if (root._reconcileBusy) {
            root._reconcileQueued = true
            return
        }
        if (root.applyBusy) {
            root._reconcileQueued = true
            return
        }
        if (!root.catalogLoaded) {
            root.scheduleReconcile(160)
            return
        }
        var draft = {
            layouts: Config.keyboardLayouts,
            hotkey: Config.keyboardHotkey,
            customShortcut: Config.keyboardCustomShortcut,
            indicatorEnabled: Config.keyboardIndicatorEnabled,
            panelVisible: root.panelModuleOnPanel()
        }
        var v = root.validateDraft(draft)
        if (!v.ok) {
            root.lastSuccessKey = ""
            root.lastErrorKey = "keyboard.keyboardlayout.saved_settings_invalid_value"
            root.lastErrorParams = ({ error: "" })
            root.lastErrorDetailKey = String(v.errorKey || "keyboard.keyboardlayout.apply_error")
            root.lastErrorDetailParams = v.errorParams || ({})
            return
        }
        root._reconcileBusy = true
        var layoutStr = v.layouts.join(",")
        var optStr = v.hotkey.xkbOption || ""
        var bindCombo = v.hotkey.bindCombo || ""

        root.verifyKb(layoutStr, optStr, function(kbRes) {
            if (kbRes.ok) {
                if (bindCombo === "") {
                    root._finishReconcile(true)
                    return
                }
                root.runCommand(["hyprctl", "-j", "binds"], function(code, out, err) {
                    if (code === 0)
                        root.ingestBinds(out)
                    var present = code === 0
                        && Logic.hasManagedBind(bindCombo, root.hyprBinds, root.managedBindDescription)
                    if (present)
                        root._activeManagedBind = bindCombo
                    root._finishReconcile(present)
                })
                return
            }
            root._finishReconcile(false)
        })
    }

    function _finishReconcile(stateMatches) {
        root._reconcileBusy = false
        if (stateMatches) {
            if (root._reconcileQueued) {
                root._reconcileQueued = false
                root.scheduleReconcile(120)
            }
            return
        }
        if (root._reconcileQueued) {
            root._reconcileQueued = false
            root.scheduleReconcile(80)
            return
        }
        var draft = {
            layouts: Config.keyboardLayouts,
            hotkey: Config.keyboardHotkey,
            customShortcut: Config.keyboardCustomShortcut,
            indicatorEnabled: Config.keyboardIndicatorEnabled,
            panelVisible: root.panelModuleOnPanel()
        }
        // Тихе застосування збережених значень; settings.json не перезаписуємо.
        root.applyDraft(draft, { silent: true, persist: false, persistPanel: false })
    }

    // ========================================================================
    // Перемикання розкладки (клік по індикатору або власний бінд)
    // ========================================================================
    function _layoutNamesForSwitch() {
        var targetLayout = root.activeLayoutString
        if (targetLayout === "") {
            var cfg = Config.keyboardLayouts || ["us"]
            targetLayout = cfg.join(",")
        }
        var names = []
        for (var i = 0; i < root.keyboards.length; ++i) {
            var kb = root.keyboards[i]
            if (kb && kb.layout !== "" && root._equalsIgnoreSpace(kb.layout, targetLayout))
                names.push(kb.name)
        }
        if (names.length === 0) {
            for (var j = 0; j < root.keyboards.length; ++j) {
                if (root.keyboards[j] && root.keyboards[j].layout !== "")
                    names.push(root.keyboards[j].name)
            }
        }
        return names
    }

    function nextLayout() {
        if (root._switching)
            return
        var layouts = (root.activeLayouts && root.activeLayouts.length > 0)
            ? root.activeLayouts : (Config.keyboardLayouts || ["us"])
        if (layouts.length <= 1)
            return
        var names = root._layoutNamesForSwitch()
        if (names.length === 0) {
            root.refreshDevices()
            return
        }
        var target = String((root.activeIndex + 1) % layouts.length)
        var script = "t=\"$1\"; shift; for d in \"$@\"; do hyprctl switchxkblayout \"$d\" \"$t\" >/dev/null 2>&1 || true; done"
        var cmd = ["sh", "-c", script, "sh", target]
        for (var i = 0; i < names.length; ++i)
            cmd.push(names[i])
        root._switching = true
        root.runCommand(cmd, function(code, out, err) {
            root._switching = false
            root._preferredKeyboard = ""
            root.scheduleActiveRefresh()
        })
    }

    function stateJson() {
        return JSON.stringify({
            activeCode: root.activeCode,
            activeDisplay: root.activeDisplay,
            activeIndex: root.activeIndex,
            activeKeymap: root.activeKeymap,
            activeLayouts: root.activeLayouts,
            keyboards: root.keyboards.length,
            savedLayouts: Config.keyboardLayouts,
            savedHotkey: Config.keyboardHotkey,
            savedCustomShortcut: Config.keyboardCustomShortcut,
            managedBind: root._activeManagedBind,
            applyBusy: root.applyBusy,
            lastError: root.lastError
        })
    }
}
