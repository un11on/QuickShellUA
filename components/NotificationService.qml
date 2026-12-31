pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Notifications

// Single background notification owner. UI windows may be destroyed/recreated
// freely; the server, DND state, bounded history and timestamps stay here.
QtObject {
    id: root
    readonly property int maxHistory: 50
    readonly property bool dnd: Config.notificationsDnd
    readonly property bool sharingSuppressed: Config.notificationsPrivacyAutoDnd
        && !Config.videoShowcaseMode
        && !!(CompositorService.sharing && CompositorService.sharing.active)
    property var notifTimes: ({})
    property int notifRevision: 0
    property int unreadCount: 0
    property var toastHost: null
    property var _pendingToasts: []
    readonly property var notifModel: notifServer.trackedNotifications

    signal toastRequested(var notification)

    function setTimestamp(id, ts) {
        var copy = root.notifTimes || ({})
        copy[String(id)] = ts
        root.notifTimes = copy
    }

    function timestampFor(id) {
        var t = root.notifTimes[String(id)]
        return t ? Number(t) : 0
    }

    function pruneNotifTimes() {
        var vals = notifServer.trackedNotifications.values
        var live = {}
        for (var i = 0; i < vals.length; ++i)
            if (vals[i]) live[String(vals[i].id)] = true
        var cleaned = {}
        for (var key in root.notifTimes)
            if (live[key]) cleaned[key] = root.notifTimes[key]
        root.notifTimes = cleaned
    }

    function enforceHistoryLimit() {
        var vals = notifServer.trackedNotifications.values.slice()
        while (vals.length > root.maxHistory) {
            var oldest = 0, oldestTs = Number.MAX_VALUE
            for (var i = 0; i < vals.length; ++i) {
                var t = Number(root.notifTimes[String(vals[i].id)] || 0)
                if (t < oldestTs) { oldestTs = t; oldest = i }
            }
            var doomed = vals.splice(oldest, 1)[0]
            if (doomed) { try { doomed.expire() } catch (e) {} }
        }
        root.pruneNotifTimes()
    }

    function registerToastHost(host) {
        root.toastHost = host
        var queued = root._pendingToasts
        root._pendingToasts = []
        for (var i = 0; i < queued.length; ++i) {
            if (root.toastHost && typeof root.toastHost.push === "function")
                root.toastHost.push(queued[i])
        }
    }

    function unregisterToastHost(host) {
        if (root.toastHost === host) root.toastHost = null
    }

    function setDnd(enabled) {
        Config.setProp("Notifications.dnd", enabled === true)
    }

    function toggleDnd() {
        root.setDnd(!root.dnd)
    }

    function findNotificationById(id) {
        var vals = notifServer.trackedNotifications.values
        var target = Number(id)
        for (var i = 0; i < vals.length; ++i)
            if (vals[i] && Number(vals[i].id) === target) return vals[i]
        return null
    }

    function dismissNotificationById(id) {
        var n = root.findNotificationById(id)
        if (n) { n.dismiss(); return true }
        return false
    }

    function invokeNotificationAction(id, identifier) {
        var n = root.findNotificationById(id)
        if (!n) return false
        var acts = n.actions || []
        for (var i = 0; i < acts.length; ++i) {
            var a = acts[i]
            if (a && String(a.identifier) === String(identifier)) {
                a.invoke()
                return true
            }
        }
        return false
    }

    function clearNotifications() {
        var list = notifServer.trackedNotifications.values.slice()
        for (var i = 0; i < list.length; ++i) list[i].dismiss()
        root.clearArchive()
        Qt.callLater(root.pruneNotifTimes)
    }

    function notificationTimestamp(id) { return root.timestampFor(id) }

    function notifTimeText(id) {
        var t = root.timestampFor(id)
        return t ? Qt.formatDateTime(new Date(t), "hh:mm") : ""
    }

    property NotificationServer notifServer: NotificationServer {
        id: notifServer
        keepOnReload: true
        bodySupported: true
        actionsSupported: true
        imageSupported: true
        onNotification: (n) => {
            if (!n) return
            n.tracked = true
            var ts = Date.now()
            root.setTimestamp(n.id, ts)
            root.notifRevision++
            root.unreadCount++
            root._archiveNotification(n, ts)
            root._mirrorToLiveActivity(n)
            if (!root.dnd && !root.sharingSuppressed) {
                if (root.toastHost && typeof root.toastHost.push === "function")
                    root.toastHost.push(n)
                else {
                    root._pendingToasts.push(n)
                    if (root._pendingToasts.length > 10)
                        root._pendingToasts.shift()
                }
                root.toastRequested(n)
            }
            Qt.callLater(function() {
                root.enforceHistoryLimit()
                root.pruneNotifTimes()
            })
        }
    }

    function _archiveNotification(n, ts) {
        if (!n || !DaemonService.running) return
        var urg = 1
        try {
            if (n.urgency === NotificationUrgency.Low) urg = 0
            else if (n.urgency === NotificationUrgency.Critical) urg = 2
        } catch (e) {}
        DaemonService.request("notify", "archive.append", {
            id: Number(n.id || ts),
            ts: Number(ts || Date.now()),
            appName: String(n.appName || ""),
            summary: String(n.summary || ""),
            body: String(n.body || ""),
            urgency: urg,
            category: String((n.hints && n.hints.category) ? n.hints.category : "")
        }, null)
    }

    function fetchArchivePage(offset, limit, query, cb) {
        DaemonService.request("notify", "archive.page", {
            offset: Math.max(0, Number(offset) || 0),
            limit: Math.max(1, Number(limit) || 50),
            query: String(query || "")
        }, function(ok, data, err) {
            if (typeof cb === "function")
                cb(ok, data, err)
        })
    }

    function clearArchive() {
        DaemonService.request("notify", "archive.clear", ({}), null)
    }

    function _mirrorToLiveActivity(n) {
        if (!Config.capsuleSourceNotifications || !n)
            return
        if (EffectGovernor.fullscreenActive && root.dnd)
            return
        var hints = n.hints || ({})
        var rawVal = hints["value"] !== undefined ? hints["value"] : hints["int:value"]
        var syncTag = hints["x-canonical-private-synchronous"]
            || hints["synchronous"]
            || hints["x-dunst-stack-tag"]
            || ""
        var hasProgress = rawVal !== undefined && rawVal !== null && !isNaN(Number(rawVal))
        if (!hasProgress && String(syncTag).trim() === "")
            return
        var prog = hasProgress ? Math.max(0, Math.min(1, Number(rawVal) / 100.0)) : -1
        var key = String(syncTag).trim() !== ""
            ? ("notif:" + String(syncTag).trim())
            : ("notif:" + String(n.appName || n.id))
        LiveActivityService.start({
            id: key,
            title: String(n.summary || n.appName || "Notification"),
            detail: String(n.body || ""),
            progress: prog,
            glyph: "󰂚",
            ttlMs: 12000,
            source: "notifications",
            notificationId: Number(n.id || 0)
        })
    }

    function _syncClosedNotifActivities() {
        var acts = LiveActivityService.items || []
        if (acts.length === 0) return
        var activeIds = {}
        var vals = notifServer.trackedNotifications.values
        for (var i = 0; i < vals.length; ++i) {
            if (vals[i]) activeIds[Number(vals[i].id)] = true
        }
        for (var j = 0; j < acts.length; ++j) {
            var a = acts[j]
            if (a && a.source === "notifications" && !a.finished && a.notificationId > 0 && !activeIds[a.notificationId])
                LiveActivityService.finish(a.id, { failed: false })
        }
    }

    property Connections modelConnections: Connections {
        target: notifServer.trackedNotifications
        function onObjectRemovedPost() {
            Qt.callLater(root.pruneNotifTimes)
            Qt.callLater(root._syncClosedNotifActivities)
        }
    }

    Component.onCompleted: Qt.callLater(root.pruneNotifTimes)
}
