pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// LiveActivityService — єдиний хаб живих активностей та прогресу для
// Smart Capsule.
//
// Бюджет продуктивності:
//   • Жодного постійного repeat-таймера у простої (0.0% CPU / 0.0% GPU1).
//   • Єдиний одноразовий Timer планується рівно до найближчого дедлайну
//     (TTL або retire 4000 мс після finish) і негайно зупиняється, коли
//     активних дедлайнів немає.
//   • До 5 одночасних записів; повторний start() із тим самим id оновлює запис.
// ============================================================================
QtObject {
    id: root

    readonly property int maxItems: 5
    readonly property int retireMs: 4000

    property var items: []
    property int _revision: 0
    property var _actionHandlers: ({})

    readonly property int activeCount: items ? items.length : 0

    readonly property bool hasProgress: {
        var list = root.items || []
        for (var i = 0; i < list.length; ++i) {
            var it = list[i]
            if (it && !it.finished && it.progress !== undefined && Number(it.progress) >= 0)
                return true
        }
        return false
    }

    // Пріоритет вибору головного елемента для пігулки:
    // 1) активна помилка / запис із failed
    // 2) активна (не завершена) задача з прогресом або persistent
    // 3) найсвіжіша активна задача
    // 4) найсвіжіша завершена (у фазі retire)
    readonly property var primaryItem: {
        var list = root.items || []
        if (list.length === 0)
            return null
        var best = null
        var bestScore = -1
        for (var i = 0; i < list.length; ++i) {
            var it = list[i]
            if (!it) continue
            var score = 0
            if (it.failed) score += 4000
            else if (!it.finished) {
                score += 2000
                if (Number(it.progress) >= 0) score += 600
                if (it.persistent) score += 200
            } else {
                score += 500
            }
            // Tie-break by most recently updated
            if (!best || score > bestScore || (score === bestScore && Number(it.updatedAt || 0) >= Number(best.updatedAt || 0))) {
                best = it
                bestScore = score
            }
        }
        return best
    }

    signal actionInvoked(string activityId, string actionId)

    // Єдиний подієвий одноразовий таймер для найближчого дедлайну (TTL / retire).
    property Timer _deadlineTimer: Timer {
        repeat: false
        running: false
        onTriggered: root._pruneExpired()
    }

    function _clampStr(val, maxLen) {
        var s = String(val === undefined || val === null ? "" : val).trim()
        return s.length > maxLen ? s.slice(0, maxLen) : s
    }

    function _clampProgress(val) {
        if (val === undefined || val === null || val === "")
            return -1
        var n = Number(val)
        if (isNaN(n)) return -1
        if (n < 0) return -1
        if (n > 1) return 1
        return n
    }

    function _sanitizeActions(raw) {
        if (!Array.isArray(raw))
            return []
        var out = []
        for (var i = 0; i < raw.length && out.length < 4; ++i) {
            var a = raw[i]
            if (!a || typeof a !== "object") continue
            var aid = _clampStr(a.id, 32)
            var lbl = _clampStr(a.label, 32)
            if (!aid || (!lbl && !a.icon)) continue
            out.push({
                id: aid,
                label: lbl,
                icon: _clampStr(a.icon, 8)
            })
        }
        return out
    }

    function _rescheduleTimer() {
        var list = root.items || []
        var now = Date.now()
        var nearest = 0
        for (var i = 0; i < list.length; ++i) {
            var dl = Number(list[i] && list[i]._deadline ? list[i]._deadline : 0)
            if (dl > 0 && (nearest === 0 || dl < nearest))
                nearest = dl
        }
        if (nearest <= 0) {
            _deadlineTimer.stop()
            return
        }
        var waitMs = Math.max(80, Math.min(2147483000, Math.round(nearest - now)))
        _deadlineTimer.stop()
        _deadlineTimer.interval = waitMs
        _deadlineTimer.start()
    }

    function _pruneExpired() {
        var now = Date.now()
        var list = root.items || []
        var kept = []
        var changed = false
        for (var i = 0; i < list.length; ++i) {
            var it = list[i]
            var dl = Number(it && it._deadline ? it._deadline : 0)
            if (dl > 0 && dl <= now + 40) {
                changed = true
                if (it && it.id && _actionHandlers[it.id])
                    delete _actionHandlers[it.id]
            } else {
                kept.push(it)
            }
        }
        if (changed) {
            root.items = kept
            root._revision++
        }
        root._rescheduleTimer()
    }

    function _findIndex(id) {
        var key = String(id || "")
        var list = root.items || []
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].id === key)
                return i
        }
        return -1
    }

    function _computeDeadline(entry, now) {
        if (entry.finished)
            return now + root.retireMs
        if (entry.persistent)
            return 0
        var ttl = Number(entry.ttlMs || 0)
        if (!isNaN(ttl) && ttl > 0)
            return now + Math.max(1000, Math.min(3600000, Math.round(ttl)))
        return 0
    }

    function registerActionHandler(id, fn) {
        var key = _clampStr(id, 80)
        if (!key) return
        if (typeof fn === "function")
            _actionHandlers[key] = fn
        else
            delete _actionHandlers[key]
    }

    function unregisterActionHandler(id) {
        var key = String(id || "")
        if (key && _actionHandlers[key])
            delete _actionHandlers[key]
    }

    function start(payload) {
        if (!payload || typeof payload !== "object")
            return null
        var now = Date.now()
        var id = _clampStr(payload.id, 80)
        if (!id)
            id = "act-" + now + "-" + Math.floor(Math.random() * 10000)

        var list = (root.items || []).slice()
        var idx = _findIndex(id)
        var prev = idx >= 0 ? list[idx] : null

        var entry = {
            id: id,
            title: payload.title !== undefined ? _clampStr(payload.title, 120) : (prev ? prev.title : "Activity"),
            detail: payload.detail !== undefined ? _clampStr(payload.detail, 200) : (prev ? prev.detail : ""),
            progress: payload.progress !== undefined ? _clampProgress(payload.progress) : (prev ? prev.progress : -1),
            glyph: payload.glyph !== undefined ? _clampStr(payload.glyph, 12) : (prev ? prev.glyph : "󰐌"),
            tint: payload.tint !== undefined ? _clampStr(payload.tint, 32) : (prev ? prev.tint : ""),
            startedAt: prev ? prev.startedAt : now,
            updatedAt: now,
            ttlMs: payload.ttlMs !== undefined ? Math.max(0, Number(payload.ttlMs) || 0) : (prev ? prev.ttlMs : 0),
            persistent: payload.persistent !== undefined ? (payload.persistent === true) : (prev ? prev.persistent : false),
            finished: payload.finished === true,
            failed: payload.failed === true,
            source: payload.source !== undefined ? _clampStr(payload.source, 32) : (prev ? prev.source : "ipc"),
            notificationId: payload.notificationId !== undefined ? Number(payload.notificationId) : (prev ? prev.notificationId : 0),
            actions: payload.actions !== undefined ? _sanitizeActions(payload.actions) : (prev ? prev.actions : []),
            _deadline: 0
        }
        entry._deadline = _computeDeadline(entry, now)

        if (typeof payload.onAction === "function")
            _actionHandlers[id] = payload.onAction

        if (idx >= 0) {
            list[idx] = entry
        } else {
            // Limit to maxItems (5): evict oldest finished first, else oldest non-persistent, else oldest
            while (list.length >= root.maxItems) {
                var evictIdx = -1
                for (var i = 0; i < list.length; ++i) {
                    if (list[i].finished) { evictIdx = i; break }
                }
                if (evictIdx < 0) {
                    for (var j = 0; j < list.length; ++j) {
                        if (!list[j].persistent) { evictIdx = j; break }
                    }
                }
                if (evictIdx < 0) evictIdx = 0
                var removed = list.splice(evictIdx, 1)[0]
                if (removed && removed.id && _actionHandlers[removed.id])
                    delete _actionHandlers[removed.id]
            }
            list.push(entry)
        }

        root.items = list
        root._revision++
        root._rescheduleTimer()
        return entry
    }

    function update(id, patch) {
        var idx = _findIndex(id)
        if (idx < 0 || !patch || typeof patch !== "object")
            return null
        var now = Date.now()
        var list = (root.items || []).slice()
        var prev = list[idx]
        var next = {
            id: prev.id,
            title: patch.title !== undefined ? _clampStr(patch.title, 120) : prev.title,
            detail: patch.detail !== undefined ? _clampStr(patch.detail, 200) : prev.detail,
            progress: patch.progress !== undefined ? _clampProgress(patch.progress) : prev.progress,
            glyph: patch.glyph !== undefined ? _clampStr(patch.glyph, 12) : prev.glyph,
            tint: patch.tint !== undefined ? _clampStr(patch.tint, 32) : prev.tint,
            startedAt: prev.startedAt,
            updatedAt: now,
            ttlMs: patch.ttlMs !== undefined ? Math.max(0, Number(patch.ttlMs) || 0) : prev.ttlMs,
            persistent: patch.persistent !== undefined ? (patch.persistent === true) : prev.persistent,
            finished: patch.finished !== undefined ? (patch.finished === true) : prev.finished,
            failed: patch.failed !== undefined ? (patch.failed === true) : prev.failed,
            source: patch.source !== undefined ? _clampStr(patch.source, 32) : prev.source,
            notificationId: patch.notificationId !== undefined ? Number(patch.notificationId) : prev.notificationId,
            actions: patch.actions !== undefined ? _sanitizeActions(patch.actions) : prev.actions,
            _deadline: 0
        }
        next._deadline = _computeDeadline(next, now)
        if (typeof patch.onAction === "function")
            _actionHandlers[prev.id] = patch.onAction

        list[idx] = next
        root.items = list
        root._revision++
        root._rescheduleTimer()
        return next
    }

    function finish(id, opts) {
        var idx = _findIndex(id)
        if (idx < 0)
            return null
        var o = (opts && typeof opts === "object") ? opts : ({})
        var isFailed = o.failed === true
        var patch = {
            finished: true,
            failed: isFailed,
            persistent: false,
            progress: o.progress !== undefined ? _clampProgress(o.progress) : (isFailed ? -1 : 1.0),
            actions: o.actions !== undefined ? _sanitizeActions(o.actions) : []
        }
        if (o.title !== undefined) patch.title = o.title
        if (o.detail !== undefined) patch.detail = o.detail
        if (o.glyph !== undefined) patch.glyph = o.glyph
        else patch.glyph = isFailed ? "󰅙" : "󰄬"
        if (o.tint !== undefined) patch.tint = o.tint
        return root.update(id, patch)
    }

    function dismiss(id) {
        var idx = _findIndex(id)
        if (idx < 0)
            return false
        var list = (root.items || []).slice()
        var removed = list.splice(idx, 1)[0]
        if (removed && removed.id && _actionHandlers[removed.id])
            delete _actionHandlers[removed.id]
        root.items = list
        root._revision++
        root._rescheduleTimer()
        return true
    }

    function clearFinished() {
        var list = root.items || []
        var kept = []
        var removedCount = 0
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].finished) {
                removedCount++
                if (list[i].id && _actionHandlers[list[i].id])
                    delete _actionHandlers[list[i].id]
            } else {
                kept.push(list[i])
            }
        }
        if (removedCount > 0) {
            root.items = kept
            root._revision++
            root._rescheduleTimer()
        }
        return removedCount
    }

    function clearAll() {
        var count = (root.items || []).length
        _actionHandlers = ({})
        root.items = []
        root._revision++
        _deadlineTimer.stop()
        return count
    }

    function invokeAction(id, actionId) {
        var key = String(id || "")
        var act = String(actionId || "")
        if (!key || !act) return false
        var handler = _actionHandlers[key]
        if (typeof handler === "function") {
            try { handler(act, key) } catch (e) { console.warn("LiveActivityService action error:", e) }
        }
        root.actionInvoked(key, act)
        return true
    }

    function snapshot() {
        var list = root.items || []
        var out = []
        for (var i = 0; i < list.length; ++i) {
            var it = list[i]
            if (!it) continue
            out.push({
                id: it.id,
                title: it.title,
                detail: it.detail,
                progress: it.progress,
                glyph: it.glyph,
                tint: it.tint,
                startedAt: it.startedAt,
                ttlMs: it.ttlMs,
                persistent: it.persistent,
                finished: it.finished,
                failed: it.failed,
                source: it.source,
                notificationId: it.notificationId,
                actions: it.actions
            })
        }
        return out
    }
}
