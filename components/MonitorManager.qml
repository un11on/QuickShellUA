import QtQuick 2.15
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "system/MonitorLayout.js" as Layout

QtObject {
    id: root

    // -------- Public state --------
    property var monitors: []           // current live monitors
    property var draft: []              // editable configuration
    property var selectedMonitor: null  // selected item from draft
    property string draftPrimary: ""
    property bool dirty: false
    property bool loading: true
    property string errorMessageKey: ""
    property var errorMessageParams: ({})
    property string errorMessageRaw: ""
    readonly property string errorMessage: root.errorMessageKey !== ""
        ? I18n.t(root.errorMessageKey, root.errorMessageParams)
        : root.errorMessageRaw
    property string validationErrorKey: ""
    property var validationErrorParams: ({})
    readonly property string validationError: root.validationErrorKey !== ""
        ? I18n.t(root.validationErrorKey, root.validationErrorParams)
        : ""
    property string applyStatusKey: ""
    property var applyStatusParams: ({})
    property string applyStatusRaw: ""
    readonly property string applyStatus: root.applyStatusKey !== ""
        ? I18n.t(root.applyStatusKey, root.applyStatusParams)
        : root.applyStatusRaw
    property string applyErrorKey: ""
    property var applyErrorParams: ({})
    property string applyErrorRaw: ""
    readonly property string applyError: root.applyErrorKey !== ""
        ? I18n.t(root.applyErrorKey, root.applyErrorParams)
        : root.applyErrorRaw
    property bool pendingConfirm: false
    property int confirmSeconds: 0
    property bool applying: false
    property bool rollbackActive: false
    property bool previousAvailable: false
    property bool identifySupported: false

    // -------- Internal --------
    property var _known: ({})
    property var _snapshot: null
    property bool _stateLoaded: false
    property bool _allLoaded: false
    property bool _cmdFailed: false
    property string _lastCmdResult: ""
    property var _cmdQueue: []
    property var _beforeApply: null
    property var _previousConfig: null
    property var _lastConfirmed: null
    property bool _verifyPhase: false
    property bool _afterRollbackCommit: false
    property string _pendingStatusKey: ""
    property var _pendingStatusParams: ({})
    property bool _dirtyFromState: false

    readonly property string _stateDir: (Quickshell.env("XDG_STATE_HOME")
        || (Quickshell.env("HOME") + "/.local/state")) + "/quickshell"
    readonly property string _statePath: root._stateDir + "/display-manager.json"

    Component.onCompleted: {
        root._loadState()
        root.refresh()
    }

    function clearErrorMessage() {
        root.errorMessageKey = ""
        root.errorMessageParams = ({})
        root.errorMessageRaw = ""
    }

    function clearValidationError() {
        root.validationErrorKey = ""
        root.validationErrorParams = ({})
    }

    function clearApplyStatus() {
        root.applyStatusKey = ""
        root.applyStatusParams = ({})
        root.applyStatusRaw = ""
    }

    function setApplyStatusKey(key, params) {
        root.applyStatusKey = String(key || "")
        root.applyStatusParams = params && typeof params === "object" ? params : ({})
        root.applyStatusRaw = ""
    }

    function clearApplyError() {
        root.applyErrorKey = ""
        root.applyErrorParams = ({})
        root.applyErrorRaw = ""
    }

    onDraftChanged: {
        if (root.pendingConfirm) return
        root.clearValidationError()
    }

    // -------- Initialization / discovery --------
    property Timer _initTimer: Timer {
        interval: 150
        repeat: true
        running: root.monitors.length === 0 || !root._allLoaded
        property int tries: 0
        onTriggered: {
            tries++
            root._refreshAll()
            if (root._allLoaded && root.monitors.length > 0) stop()
            if (tries > 40) stop()
        }
    }

    property Connections monitorConnections: Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (!event) return
            var name = String(event.name || "")
            if (name === "monitoradded" || name === "monitorremoved"
                    || name === "monitorconfig" || name === "monitoraddedv2") {
                if (!root.applying && !root.rollbackActive && !root._verifyPhase)
                    root._debounce.restart()
            }
        }
    }

    property Timer _debounce: Timer {
        interval: 350
        repeat: false
        onTriggered: root._refreshAll()
    }

    property Process _allProc: Process {
        id: allProc
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector { id: allOut; waitForEnd: true }
        onExited: function(code, status) {
            if (code === 0) {
                try {
                    var arr = JSON.parse(allOut.text)
                    if (Array.isArray(arr)) root._ingestAll(arr)
                } catch (e) {
                    root.errorMessageKey = "monitormanager.failed_to_parse_hyprctl_response"
                    root.errorMessageParams = ({})
                    root.errorMessageRaw = ""
                }
            }
            root._allLoaded = true
            root.loading = false
            root._rebuildLive()
        }
    }

    property Connections hyprServiceConn: Connections {
        target: HyprService
        function onMonitorsUpdated() {
            if (!root.applying && !root.rollbackActive && !root._verifyPhase) {
                if (Array.isArray(HyprService.monitors)) {
                    root._ingestAll(HyprService.monitors)
                    root._allLoaded = true
                    root.loading = false
                    root._rebuildLive()
                }
            }
        }
    }

    function _refreshAll() {
        if (HyprService.active && HyprService.available) {
            HyprService.query("j/monitors all", function(ok, data) {
                if (ok && Array.isArray(data)) {
                    root._ingestAll(data)
                } else if (Array.isArray(HyprService.monitors) && HyprService.monitors.length > 0) {
                    root._ingestAll(HyprService.monitors)
                }
                root._allLoaded = true
                root.loading = false
                root._rebuildLive()
            })
            return
        }
        if (!_allProc.running) _allProc.running = true
    }

    function refresh() {
        root.loading = true
        root._refreshAll()
    }

    function _isVirtualOutput(name) {
        if (!name) return true
        var n = String(name).toUpperCase()
        return n === "FALLBACK" || n.indexOf("HEADLESS") === 0
    }

    function _extractModes(raw) {
        var modes = []
        var rawModes = []
        if (raw && raw.availableModes) {
            if (Array.isArray(raw.availableModes)) rawModes = raw.availableModes
            else if (typeof raw.availableModes === "string") rawModes = [raw.availableModes]
        }
        for (var i = 0; i < rawModes.length; ++i) {
            var entry = rawModes[i]
            var w = 0, h = 0, rr = 0
            if (typeof entry === "object" && entry !== null) {
                w = Number(entry.width) || 0
                h = Number(entry.height) || 0
                rr = Number(entry.refreshRate) || 0
            } else if (typeof entry === "string") {
                var parts = entry.split("@")
                if (parts.length === 2) {
                    var res = parts[0].split("x")
                    w = parseInt(res[0], 10) || 0
                    h = parseInt(res[1], 10) || 0
                    rr = parseFloat(parts[1].replace(/hz$/i, "")) || 0
                }
            }
            if (w > 0 && h > 0 && rr > 0) modes.push({ width: w, height: h, refreshRate: rr })
        }
        var seen = {}, unique = []
        for (var j = 0; j < modes.length; ++j) {
            var m = modes[j]
            var key = m.width + "x" + m.height + "@" + (Math.round(m.refreshRate * 100) / 100)
            if (!seen[key]) { seen[key] = true; unique.push(m) }
        }
        return unique
    }

    function _normalize(raw, prev) {
        prev = prev || {}
        var modes = root._extractModes(raw)
        if (modes.length === 0) modes = prev.availableModes || []
        var w = Number(raw.width) || Number(prev.width) || 0
        var h = Number(raw.height) || Number(prev.height) || 0
        var rr = Number(raw.refreshRate) || Number(prev.refreshRate) || 0
        var sc = Number(raw.scale) || Number(prev.scale) || 1
        var tr = raw.transform !== undefined ? Number(raw.transform)
            : (prev.transform !== undefined ? Number(prev.transform) : 0)
        var x = raw.x !== undefined ? Number(raw.x) : (prev.x !== undefined ? Number(prev.x) : 0)
        var y = raw.y !== undefined ? Number(raw.y) : (prev.y !== undefined ? Number(prev.y) : 0)
        return {
            name: String(raw.name),
            description: String(raw.description || prev.description || raw.name || ""),
            x: x, y: y,
            width: w, height: h,
            scale: sc,
            refreshRate: rr,
            transform: tr,
            focused: root._isVirtualOutput(raw.name) ? false : !!raw.focused,
            disabled: !!raw.disabled,
            availableModes: modes,
            logicalWidth: Layout.logicalSize({ width: w, height: h, scale: sc, transform: tr }).width,
            logicalHeight: Layout.logicalSize({ width: w, height: h, scale: sc, transform: tr }).height
        }
    }

    function _ingestAll(arr) {
        if (!Array.isArray(arr)) return
        var prevKnown = root._known || {}
        var known = {}
        for (var i = 0; i < arr.length; ++i) {
            var raw = arr[i]
            if (!raw || !raw.name || root._isVirtualOutput(raw.name)) continue
            known[raw.name] = root._normalize(raw, prevKnown[raw.name] || {})
        }
        root._known = known
        root._saveStateLater()
    }

    function _rebuildLive() {
        var known = root._known || {}
        var arr = Object.keys(known).map(function(k) { return known[k] })
        arr.sort(function(a, b) {
            var ad = a.disabled ? 1 : 0, bd = b.disabled ? 1 : 0
            if (ad !== bd) return ad - bd
            var ax = a.x || 0, bx = b.x || 0
            if (ax !== bx) return ax - bx
            var ay = a.y || 0, by = b.y || 0
            if (ay !== by) return ay - by
            return String(a.name).localeCompare(String(b.name))
        })
        root.monitors = Layout.clone(arr)
        if (!root.dirty && !root.pendingConfirm && !root.applying && !root.rollbackActive && !root._verifyPhase)
            root._syncDraftFromLive()
        if (!root._dirtyFromState)
            root._dirtyFromState = false
    }

    function _syncDraftFromLive() {
        var live = Layout.clone(root.monitors)
        root.draft = Layout.clone(live)
        var prim = Config.monitorsPrimary || ""
        // Keep a previously chosen primary only if it is still a live output.
        var ok = false
        for (var i = 0; i < live.length; ++i)
            if (live[i].name === prim && !live[i].disabled) ok = true
        if (!ok) {
            prim = ""
            for (var f = 0; f < live.length; ++f)
                if (live[f].focused && !live[f].disabled) { prim = live[f].name; break }
            if (prim === "") {
                for (var e = 0; e < live.length; ++e)
                    if (!live[e].disabled) { prim = live[e].name; break }
            }
        }
        root.draftPrimary = prim
        root.dirty = false
        root.clearValidationError()
        var keep = root.selectedMonitor ? root.selectedMonitor.name : ""
        if (!root.selectMonitor(keep) && live.length > 0)
            root.selectMonitor(live[0].name)
    }

    function _saveDraftAndRefreshSelection(name) {
        root._rebuildDraft()
        if (name && !root.selectMonitor(name) && root.draft.length > 0)
            root.selectMonitor(root.draft[0].name)
    }

    function _rebuildDraft() {
        // draft is mutated through copies; just refresh selectedMonitor.
        var keep = root.selectedMonitor ? root.selectedMonitor.name : ""
        if (keep) {
            var found = null
            for (var i = 0; i < root.draft.length; ++i)
                if (root.draft[i].name === keep) found = root.draft[i]
            root.selectedMonitor = found ? Layout.clone(found) : null
        }
    }

    function selectMonitor(name) {
        for (var i = 0; i < root.draft.length; ++i) {
            if (root.draft[i].name === name) {
                root.selectedMonitor = Layout.clone(root.draft[i])
                return true
            }
        }
        return false
    }

    function getMonitor(name) {
        for (var i = 0; i < root.monitors.length; ++i)
            if (root.monitors[i].name === name) return root.monitors[i]
        return null
    }

    function getDraftMonitor(name) {
        for (var i = 0; i < root.draft.length; ++i)
            if (root.draft[i].name === name) return root.draft[i]
        return null
    }

    function activeCount(list) {
        var src = list || root.monitors
        var n = 0
        for (var i = 0; i < src.length; ++i)
            if (!src[i].disabled) n++
        return n
    }

    // -------- Draft editing (never touches Hyprland until apply) --------
    function updateDraft(name, patch) {
        if (root.pendingConfirm) return
        var list = Layout.clone(root.draft)
        var changed = false
        for (var i = 0; i < list.length; ++i) {
            if (list[i].name !== name) continue
            var m = list[i]
            var keys = ["width", "height", "refreshRate", "scale", "transform", "x", "y", "disabled"]
            for (var k = 0; k < keys.length; ++k) {
                var key = keys[k]
                if (patch[key] !== undefined && m[key] !== patch[key]) {
                    m[key] = patch[key]
                    changed = true
                }
            }
            var sz = Layout.logicalSize(m)
            m.logicalWidth = sz.width
            m.logicalHeight = sz.height
            // If resolution changed, make sure refresh rate is one of its modes.
            if (patch.width !== undefined || patch.height !== undefined) {
                var rates = Layout.refreshRates(m, m.width, m.height)
                if (rates.length > 0) {
                    var rr = Number(patch.refreshRate !== undefined ? patch.refreshRate : m.refreshRate)
                    if (rates.indexOf(rr) < 0)
                        m.refreshRate = rates[0]
                }
            }
            break
        }
        if (!changed) return
        root.draft = list
        root._prevPrimaryHook()
        root._saveDraftAndRefreshSelection(name)
        root._markDirty()
        root._validateNow()
    }

    function _prevPrimaryHook() {}

    function setDraftPrimary(name) {
        if (root.pendingConfirm) return
        var m = root.getDraftMonitor(name)
        if (!m || m.disabled) return
        if (root.draftPrimary === name) return
        root.draftPrimary = name
        root._markDirty()
        root._validateNow()
    }

    function autoArrangeDraft() {
        if (root.pendingConfirm) return
        root.draft = Layout.autoArrange(root.draft, root.draftPrimary)
        root._rebuildDraft()
        root._markDirty()
        root._validateNow()
    }

    function cancelDraft() {
        if (root.pendingConfirm || root.applying) return
        root.draft = Layout.clone(root.monitors)
        root.draftPrimary = Config.monitorsPrimary || root.draftPrimary
        var keep = root.selectedMonitor ? root.selectedMonitor.name : ""
        root.dirty = false
        root.clearValidationError()
        root.clearApplyError()
        root.clearApplyStatus()
        if (!root.selectMonitor(keep) && root.draft.length > 0)
            root.selectMonitor(root.draft[0].name)
    }

    function _markDirty() {
        root.dirty = true
        root.clearApplyError()
        root.clearApplyStatus()
    }

    function _validateNow() {
        var v = Layout.validate(root.draft, root.draftPrimary)
        if (v.ok) {
            root.clearValidationError()
        } else {
            root.validationErrorKey = String(v.errorKey || "")
            root.validationErrorParams = v.errorParams && typeof v.errorParams === "object"
                ? v.errorParams : ({})
        }
        return v.ok
    }

    function validateDraft() { return root._validateNow() }

    // -------- Hyprland commands (Lua or classic keyword) --------
    function _luaStr(v) {
        return '"' + String(v).replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"'
    }

    function _usingLua() {
        return typeof Hyprland.usingLua !== "undefined" && Hyprland.usingLua === true
    }

    function _monitorCommands(m) {
        if (!m || !m.name) return []
        var lua = root._usingLua()
        var name = root._luaStr(m.name)
        if (m.disabled) {
            if (lua) return [["hyprctl", "eval", "hl.monitor({output=" + name + ",disabled=true})"]]
            return [["hyprctl", "keyword", "monitor", m.name + ",disable"]]
        }
        var w = Number(m.width) || 0
        var h = Number(m.height) || 0
        var rr = Number(m.refreshRate) || 0
        var mode = (w > 0 && h > 0 && rr > 0)
            ? (w + "x" + h + "@" + (Math.round(rr * 1000) / 1000).toString())
            : "preferred"
        var x = Math.round(Number(m.x) || 0)
        var y = Math.round(Number(m.y) || 0)
        var pos = x + "x" + y
        var sc = Number(m.scale) > 0 ? Number(m.scale) : 1
        var tr = Number(m.transform) >= 0 ? Math.round(Number(m.transform)) : 0
        if (lua) {
            var apply = "hl.monitor({output=" + name
                + ",mode=" + root._luaStr(mode)
                + ",position=" + root._luaStr(pos)
                + ",scale=" + sc
                + ",transform=" + tr + "})"
            var clear = "hl.monitor({output=" + name + ",disabled=false})"
            return [["hyprctl", "eval", clear + "; " + apply]]
        }
        return [["hyprctl", "keyword", "monitor",
                 m.name + "," + mode + "," + pos + "," + sc + "," + tr]]
    }

    function _enqueueConfig(list) {
        root._cmdQueue = []
        root._cmdFailed = false
        root._lastCmdResult = ""
        for (var i = 0; i < (list || []).length; ++i) {
            // Disable first, then configure remaining outputs.
            if (list[i].disabled) {
                var dc = root._monitorCommands(list[i])
                for (var d = 0; d < dc.length; ++d) root._cmdQueue.push(dc[d])
            }
        }
        for (var j = 0; j < (list || []).length; ++j) {
            if (!list[j].disabled) {
                var cc = root._monitorCommands(list[j])
                for (var c = 0; c < cc.length; ++c) root._cmdQueue.push(cc[c])
            }
        }
        if (root._cmdQueue.length > 0 && !cmdProc.running)
            root._runNext()
        else
            root._onCommandsFinished()
    }

    property Process cmdProc: Process {
        stdout: StdioCollector { id: cmdOut; waitForEnd: true }
        stderr: StdioCollector { id: cmdErr; waitForEnd: true }
        onExited: function(code, status) {
            if (code !== 0) root._cmdFailed = true
            var out = String(cmdOut.text || "").trim()
            var err = String(cmdErr.text || "").trim()
            root._lastCmdResult = err.length > 0 ? err : out
            root._cmdQueue.shift()
            if (root._cmdQueue.length > 0) root._runNext()
            else root._onCommandsFinished()
        }
    }

    function _runNext() {
        if (root._cmdQueue.length === 0) return
        cmdProc.command = root._cmdQueue[0]
        cmdProc.running = true
    }

    function _onCommandsFinished() {
        root._cmdQueue = []
        if (root._beforeApply === null)
            return
        // Wait for Hyprland to settle after batch, then refresh and verify.
        root._verifyPhase = true
        root.applying = root._afterRollbackCommit === false
        root.rollbackActive = root._afterRollbackCommit === true
        verifyTimer.restart()
    }

    // -------- Apply / confirm / rollback --------
    function _copyConfig(list, primary) {
        return { monitors: Layout.clone(list || []), primary: String(primary || "") }
    }

    function applyDraft() {
        if (root.pendingConfirm || root.applying || root.rollbackActive || root._verifyPhase) return false
        if (!root._validateNow()) return false
        root._beforeApply = root._copyConfig(root.monitors, Config.monitorsPrimary || "")
        root._afterRollbackCommit = false
        root._pendingStatusKey = ""
        root._pendingStatusParams = ({})
        root.applying = true
        root.clearApplyError()
        root.setApplyStatusKey("monitormanager.applying_configuration")
        root._enqueueConfig(root.draft)
        return true
    }

    function confirmApply() {
        if (!root.pendingConfirm) return
        confirmTimer.stop()
        root.pendingConfirm = false
        root.confirmSeconds = 0
        // Verify the enabled outputs are still present before committing.
        var expected = root.draft
        var missing = ""
        for (var i = 0; i < expected.length; ++i) {
            if (expected[i].disabled) continue
            var live = root.getMonitor(expected[i].name)
            if (!live || live.disabled) { missing = expected[i].name; break }
        }
        if (missing !== "") {
            root.rollbackPending("monitormanager.display_disappeared_value", { name: missing })
            return
        }
        root._previousConfig = root._beforeApply
        root._lastConfirmed = root._copyConfig(root.draft, root.draftPrimary)
        root._beforeApply = null
        root.previousAvailable = root._previousConfig !== null
        root.dirty = false
        root.setApplyStatusKey("monitormanager.configuration_applied_and_confirmed")
        root.clearApplyError()
        if (root.draftPrimary && root.draftPrimary.length > 0) {
            Config.setProp("Monitors.primary", root.draftPrimary)
            Config.setProp("Monitors.multiMonitorMode", true)
        }
        root._saveStateNow()
        root._refreshAll()
    }

    function rollbackPending(key, params) {
        if (!root._beforeApply) {
            root.pendingConfirm = false
            confirmTimer.stop()
            return
        }
        confirmTimer.stop()
        root.pendingConfirm = false
        root.confirmSeconds = 0
        root._afterRollbackCommit = true
        root._pendingStatusKey = String(key || "monitormanager.restored_the_previous_configuration")
        root._pendingStatusParams = params && typeof params === "object" ? params : ({})
        root.setApplyStatusKey("monitormanager.reverting_to_previous_configuration")
        root.clearApplyError()
        var target = Layout.clone(root._beforeApply.monitors)
        root.rollbackActive = true
        root.applying = false
        root._enqueueConfig(target)
    }

    function _finishRollback() {
        var target = root._beforeApply
        root.rollbackActive = false
        root._verifyPhase = false
        root._afterRollbackCommit = false
        if (target) {
            root.draft = Layout.clone(target.monitors)
            root.draftPrimary = target.primary
        }
        root.dirty = false
        root.pendingConfirm = false
        root.confirmSeconds = 0
        root.setApplyStatusKey(root._pendingStatusKey !== ""
            ? root._pendingStatusKey : "monitormanager.restored_the_previous_configuration",
            root._pendingStatusParams)
        root.clearApplyError()
        root._pendingStatusKey = ""
        root._pendingStatusParams = ({})
        root._beforeApply = null
        root._refreshAll()
        root._rebuildDraft()
    }

    function restorePrevious() {
        if (!root._previousConfig || root.pendingConfirm || root.applying
                || root.rollbackActive || root._verifyPhase) return false
        root.draft = Layout.clone(root._previousConfig.monitors)
        root.draftPrimary = root._previousConfig.primary || ""
        root.dirty = true
        root._rebuildDraft()
        return root.applyDraft()
    }

    function _finishApplyVerification() {
        root._verifyPhase = false
        if (root._afterRollbackCommit) {
            root._finishRollback()
            return
        }
        root.applying = false
        root._refreshAll()
        var draftActive = 0
        for (var i = 0; i < root.draft.length; ++i)
            if (!root.draft[i].disabled) draftActive++
        var liveActive = root.activeCount(root.monitors)
        var ok = !root._cmdFailed && draftActive > 0 && liveActive > 0
        if (ok) {
            for (var j = 0; j < root.draft.length; ++j) {
                if (root.draft[j].disabled) continue
                var live = root.getMonitor(root.draft[j].name)
                if (!live || live.disabled) { ok = false; break }
            }
        }
        if (!ok) {
            if (root._lastCmdResult.length > 0)
                root.rollbackPending("monitormanager.apply_error_value", { error: root._lastCmdResult })
            else
                root.rollbackPending("monitormanager.failed_to_apply_configuration_reverted_to_pr")
            return
        }
        root.pendingConfirm = true
        root.confirmSeconds = 15
        root.setApplyStatusKey("monitormanager.confirm_the_new_configuration_within_15_seco")
        root.clearApplyError()
        confirmTimer.restart()
    }

    property Timer verifyTimer: Timer {
        // After commands finish, let Hyprland settle and read monitors twice.
        interval: 650
        repeat: false
        onTriggered: {
            root._refreshAll()
            verifyTimer2.restart()
        }
    }
    property Timer verifyTimer2: Timer {
        interval: 650
        repeat: false
        onTriggered: root._finishApplyVerification()
    }

    property Timer confirmTimer: Timer {
        interval: 1000
        repeat: true
        onTriggered: {
            root.confirmSeconds--
            if (root.confirmSeconds <= 0)
                root.rollbackPending("monitormanager.confirmation_timed_out_previous_configuratio")
        }
        onRunningChanged: if (!running && root.pendingConfirm) stop()
    }

    function identify() {
        // Dynamic identify is not exposed via hyprctl on all versions; kept as
        // a no-op for API compatibility with older UI callers.
    }

    // -------- State persistence (cache + confirmed/previous profiles) --------
    function _saveStateLater() {
        if (!root._stateLoaded) return
        if (!saveDebounce) {
            saveDebounce = Qt.createQmlObject(
                'import QtQuick 2.15; Timer { interval: 500; repeat: false }',
                root, "mmSaveDebounce")
            saveDebounce.triggered.connect(function() { root._saveStateNow() })
        }
        saveDebounce.restart()
    }
    property var saveDebounce: null
    property string _savePayload: ""
    property Process _saveProc: Process {
        stdinEnabled: true
        onStarted: {
            if (root._savePayload.length > 0) write(root._savePayload)
            root._savePayload = ""
        }
    }
    function _saveStateNow() {
        if (!root._stateLoaded) return
        root._savePayload = JSON.stringify({
            known: root._known || {},
            confirmed: root._lastConfirmed,
            previous: root._previousConfig
        })
        root._saveProc.command = ["sh", "-c",
            "mkdir -p -- \"$1\" && cat > \"$2\"", "sh", root._stateDir, root._statePath]
        root._saveProc.running = true
    }

    property Process _loadProc: Process {
        command: ["cat", root._statePath]
        stdout: StdioCollector { id: loadOut; waitForEnd: true }
        onExited: function(code, status) {
            try {
                if (code === 0 && loadOut.text && loadOut.text.trim().length > 0) {
                    var obj = JSON.parse(loadOut.text)
                    if (obj) {
                        if (obj.known) {
                            var k = obj.known, cleaned = {}
                            for (var n in k)
                                if (!root._isVirtualOutput(n) && k[n] && k[n].name) cleaned[n] = k[n]
                            root._known = cleaned
                        }
                        if (obj.confirmed) root._lastConfirmed = obj.confirmed
                        if (obj.previous) root._previousConfig = obj.previous
                        root.previousAvailable = root._previousConfig !== null
                    }
                }
            } catch (e) {}
            root._stateLoaded = true
            root._refreshAll()
        }
    }

    function _loadState() {
        if (!root._loadProc.running) root._loadProc.running = true
    }
}
