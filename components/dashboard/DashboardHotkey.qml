pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."
import "../keyboard/KeyboardLayoutLogic.js" as KbLogic

// DashboardHotkey owns the Hyprland binding for the main Dashboard.
// hyprland.lua registers the default Ctrl+Shift+D binding with the same
// description; this singleton reconciles the configured combination on
// startup, after Hyprland reloads and when the user changes it in settings.
QtObject {
    id: root

    readonly property string managedDescription: "QuickShellUA dashboard"
    readonly property string managedCommand: "quickshell ipc call dashboardpanel toggle"

    property bool busy: false
    property bool bindsLoaded: false
    property var binds: []
    property string lastError: ""
    property string lastSuccess: ""
    signal applyFinished(bool ok, string message)

    property bool _started: false
    property var _queue: []
    property bool _cmdBusy: false
    property var _cmdCallback: null
    property bool _queuedReconcile: false
    property bool _suppressConfigReconcile: false
    property string _lastDesired: ""

    function _luaQuote(value) {
        return '"' + String(value === undefined || value === null ? "" : value)
            .replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"'
    }

    function _commandFailed(code, out) {
        if (code !== 0)
            return true
        var text = String(out || "")
        return /(^|\n)\s*error\s*[:\[]/i.test(text)
    }

    function _exec(command, callback) {
        root._queue.push({ command: command, callback: callback || null })
        root._runNext()
    }

    function _runNext() {
        if (root._cmdBusy || root._queue.length === 0)
            return
        var entry = root._queue.shift()
        root._cmdBusy = true
        root._cmdCallback = entry.callback
        cmdProc.command = entry.command
        cmdProc.running = true
    }

    property Process cmdProc: Process {
        stdout: StdioCollector { id: cmdOut; waitForEnd: true }
        stderr: StdioCollector { id: cmdErr; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            var callback = root._cmdCallback
            root._cmdCallback = null
            root._cmdBusy = false
            if (callback)
                callback(exitCode, String(cmdErr.text || cmdOut.text || "").trim(), String(cmdOut.text || "").trim())
            root._runNext()
        }
    }

    function _comboFromBind(bind) {
        if (!bind)
            return ""
        var key = String(bind.key || "")
        if (key === "" || key.indexOf("mouse:") === 0)
            return ""
        var mask = Number(bind.modmask) || 0
        var parts = []
        if (mask & 64) parts.push("SUPER")
        if (mask & 4) parts.push("CTRL")
        if (mask & 8) parts.push("ALT")
        if (mask & 1) parts.push("SHIFT")
        parts.push(key.toUpperCase())
        return parts.join(" + ")
    }

    function _managedCombosFrom(list) {
        var result = []
        var arr = Array.isArray(list) ? list : []
        for (var i = 0; i < arr.length; ++i) {
            var bind = arr[i]
            if (!bind || String(bind.description || "") !== root.managedDescription)
                continue
            var combo = root._comboFromBind(bind)
            if (combo !== "" && result.indexOf(combo) < 0)
                result.push(combo)
        }
        return result
    }

    function _parseBinds(raw) {
        try {
            var parsed = JSON.parse(String(raw || "[]"))
            return Array.isArray(parsed) ? parsed : null
        } catch (e) {
            return null
        }
    }

    function _unbindCombo(combo, callback) {
        if (Hyprland.usingLua) {
            root._exec(["hyprctl", "eval", "pcall(function() hl.unbind(" + root._luaQuote(combo) + ") end)"], function(code, output) {
                if (callback) callback(code, output)
            })
        } else {
            root._exec(["hyprctl", "keyword", "unbind", combo], function(code, output) {
                if (callback) callback(code, output)
            })
        }
    }

    function _unbindList(combos, index, callback) {
        if (index >= combos.length) {
            if (callback) callback()
            return
        }
        root._unbindCombo(combos[index], function() {
            root._unbindList(combos, index + 1, callback)
        })
    }

    function _bindCombo(combo, callback) {
        if (Hyprland.usingLua) {
            var lua = "hl.bind(" + root._luaQuote(combo)
                + ", hl.dsp.exec_cmd(" + root._luaQuote(root.managedCommand) + ")"
                + ", {description=" + root._luaQuote(root.managedDescription) + "})"
            root._exec(["hyprctl", "eval", lua], function(code, output) {
                if (callback)
                    callback(!root._commandFailed(code, output), output)
            })
        } else {
            root._exec(["hyprctl", "keyword", "bind", combo + ",exec," + root.managedCommand], function(code, output) {
                if (callback)
                    callback(!root._commandFailed(code, output), output)
            })
        }
    }

    function _normalizeCombo(raw) {
        var text = String(raw === undefined || raw === null ? "" : raw).trim()
        if (text === "") {
            return { ok: true, value: "", error: "" }
        }
        var parsed = KbLogic.parseCombo(text)
        if (!parsed.ok) {
            return {
                ok: false,
                value: "",
                error: String(parsed.error || I18n.t("dashboard.settings_hotkey_invalid"))
            }
        }
        return { ok: true, value: parsed.canonical, error: "" }
    }

    function _finish(ok, message, persist, silent) {
        root.busy = false
        if (ok) {
            // The bind list changed; force the next reconcile to re-read it.
            root.bindsLoaded = false
            if (persist && Config.dashboardHotkey !== root._lastDesired) {
                root._suppressConfigReconcile = true
                Config.setProp("Dashboard.hotkey", root._lastDesired)
                Qt.callLater(function() { root._suppressConfigReconcile = false })
            }
            if (!silent) {
                root.lastError = ""
                root.lastSuccess = message
                root.applyFinished(true, message)
            }
        } else {
            root.lastSuccess = ""
            root.lastError = message
            if (!silent)
                root.applyFinished(false, message)
        }
        if (root._queuedReconcile) {
            root._queuedReconcile = false
            Qt.callLater(function() { root.reconcile() })
        }
    }

    // Applies the desired combination. If persist=true, Config is updated only
    // after Hyprland accepted the new binding.
    function _applyDesired(desired, persist, silent) {
        root.busy = true
        root._lastDesired = desired
        if (!silent) {
            root.lastError = ""
            root.lastSuccess = ""
        }
        root._exec(["hyprctl", "-j", "binds"], function(code, output, stdout) {
            if (code !== 0) {
                root._finish(false, I18n.t("dashboard.settings_hotkey_failed", {
                    error: I18n.t("dashboard.settings_hotkey_hyprctl_unavailable")
                }), persist, silent)
                return
            }
            var list = root._parseBinds(stdout)
            if (list === null) {
                root._finish(false, I18n.t("dashboard.settings_hotkey_failed", {
                    error: I18n.t("dashboard.settings_hotkey_hyprctl_unavailable")
                }), persist, silent)
                return
            }
            root.binds = list
            root.bindsLoaded = true
            var current = root._managedCombosFrom(list)

            if (desired === "") {
                root._unbindList(current, 0, function() {
                    root._finish(true, "", persist, silent)
                })
                return
            }

            var parsed = KbLogic.parseCombo(desired)
            if (!parsed.ok) {
                root._finish(false, I18n.t("dashboard.settings_hotkey_failed", {
                    error: String(parsed.error || I18n.t("dashboard.settings_hotkey_invalid"))
                }), persist, silent)
                return
            }

            var conflict = KbLogic.findBindConflict(parsed, list, root.managedDescription)
            if (conflict) {
                root._finish(false, I18n.t("dashboard.settings_hotkey_failed", {
                    error: I18n.t("dashboard.settings_hotkey_conflict", {
                        combo: KbLogic.conflictLabel(conflict)
                    })
                }), persist, silent)
                return
            }

            var alreadyBound = current.indexOf(desired) >= 0
            var extras = []
            for (var i = 0; i < current.length; ++i) {
                if (current[i] !== desired)
                    extras.push(current[i])
            }

            function afterBind(ok, errorText) {
                if (!ok) {
                    root._finish(false, I18n.t("dashboard.settings_hotkey_failed", {
                        error: errorText || I18n.t("dashboard.settings_hotkey_bind_rejected")
                    }), persist, silent)
                    return
                }
                root._unbindList(extras, 0, function() {
                    root._finish(true, I18n.t("dashboard.settings_hotkey_applied"), persist, silent)
                })
            }

            if (alreadyBound)
                afterBind(true, "")
            else
                root._bindCombo(desired, afterBind)
        })
    }

    // Public: validate, check conflicts and apply a new combination.
    function applyHotkey(combo) {
        if (root.busy)
            return false
        var normalized = root._normalizeCombo(combo)
        if (!normalized.ok) {
            root.lastSuccess = ""
            root.lastError = I18n.t("dashboard.settings_hotkey_failed", { error: normalized.error })
            root.applyFinished(false, root.lastError)
            return false
        }
        root._applyDesired(normalized.value, true, false)
        return true
    }

    // Reconcile Hyprland with the persisted value without emitting UI events.
    function reconcile() {
        if (!root._started)
            return
        if (root.busy) {
            root._queuedReconcile = true
            return
        }
        var normalized = root._normalizeCombo(Config.dashboardHotkey)
        if (!normalized.ok)
            return
        var desired = normalized.value
        if (root.bindsLoaded) {
            var current = root._managedCombosFrom(root.binds)
            if (desired === "" && current.length === 0)
                return
            if (desired !== "" && current.length === 1 && current[0] === desired)
                return
        }
        root._applyDesired(desired, false, true)
    }

    property Connections configConnections: Connections {
        target: Config
        function onDashboardHotkeyChanged() {
            if (!root._started)
                return
            if (root._suppressConfigReconcile) {
                root._suppressConfigReconcile = false
                return
            }
            Qt.callLater(function() { root.reconcile() })
        }
    }

    property Connections hyprConnections: Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event && String(event.name || "") === "configreloaded")
                Qt.callLater(function() { root.reconcile() })
        }
    }

    Component.onCompleted: {
        root._started = true
        Qt.callLater(function() { root.reconcile() })
    }
}
