pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Notifications

// Single background notification owner. UI windows may be destroyed/recreated
// freely; the server, DND state, bounded history and timestamps stay here.
QtObject {
    id: root
    readonly property int maxHistory: 200
    readonly property bool dnd: Config.notificationsDnd
    readonly property bool sharingSuppressed: Config.notificationsPrivacyAutoDnd
        && !Config.videoShowcaseMode
        && !!(HyprService.sharing && HyprService.sharing.active)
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
            root.setTimestamp(n.id, Date.now())
            root.notifRevision++
            root.unreadCount++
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

    property Connections modelConnections: Connections {
        target: notifServer.trackedNotifications
        function onObjectRemovedPost() { Qt.callLater(root.pruneNotifTimes) }
    }

    Component.onCompleted: Qt.callLater(root.pruneNotifTimes)
}
