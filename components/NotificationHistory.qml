import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import "." // Theme, Config, GradientBg
import "NotificationAppearance.js" as NotificationAppearance

// ============================================================================
// NotificationHistory — компактне вікно історії сповіщень (Notification Center 2.0).
//
// Відкривається кнопкою-колокольчиком у TopBar; ЄДИНА система отримання та
// зберігання живе в DashboardMenu (NotificationServer + trackedNotifications).
// Тут лише відображення: дані знімаються у ListModel, тому делегати не
// тримають посилань на живі QObject (безпечно при dismiss/оновленні).
//
// Нове: групування за застосунками, часові роздільники, розгортання довгого
// тексту, дії сповіщень, колапс груп, плавні появи/видалення, компактніші
// картки в тій самій геометрії вікна, розміри Compact/Normal/Large.
// ============================================================================
PopupWindow {
    id: history

    // DashboardMenu: notifModel, notifTimes, notifTimeText(), clearNotifications(),
    // unreadCount, dismissNotificationById(), invokeNotificationAction().
    property var dashboard: NotificationService

    readonly property string sizeKey: NotificationAppearance.normalizeSize(Config.notificationsSize)
    readonly property var m: NotificationAppearance.metrics(history.sizeKey)
    readonly property int listWidth: DisplayScaleService.clampPopupWidth(screen, m.historyWidth)
    // Максимум списка збережено як в оригіналі: ~3 великі картки + запас,
    // але нові компактні картки вміщують більше сповіщень.
    readonly property int maxListHeight: 410
    readonly property int count: dashboard && dashboard.notifModel
        ? dashboard.notifModel.values.length : 0
    // Діагностика геометрії списку
    readonly property real listHeight: histList.height
    readonly property real listContentHeight: histList.contentHeight

    // Не виходити за межі екрана й не перекривати панель (top/bottom/left/right).
    readonly property int screenCap: DisplayScaleService.clampPopupHeight(screen, 560)
    readonly property int listCap: Math.max(160,
        Math.min(maxListHeight, screenCap - headerRow.implicitHeight - 46))

    implicitWidth: listWidth
    implicitHeight: DisplayScaleService.clampPopupHeight(screen, contentCol.implicitHeight + 24)

    // ---------- Пряме керування видимістю (як у DashboardMenu) ----------
    visible: false
    grabFocus: !Config.screenshotMode
    color: "transparent"

    // ---------- Стан групування / розгортання ----------
    property ListModel histModel: ListModel {
        id: histModel
        dynamicRoles: true
    }
    property var expandedNotifs: ({}) // notifId -> true
    property var collapsedGroups: ({}) // groupKey -> true
    property bool _syncQueued: false

    function openHistory() {
        if (history.visible)
            return
        if (history.dashboard)
            history.syncModel()
        // Початковий зсув залежить від напрямку відкриття popup (PanelController).
        var dir = PanelController.popupDirection
        if (dir === "down") { histTranslate.y = -history.implicitHeight; histTranslate.x = 0 }
        else if (dir === "up") { histTranslate.y = history.implicitHeight; histTranslate.x = 0 }
        else if (dir === "right") { histTranslate.x = -history.implicitWidth; histTranslate.y = 0 }
        else { histTranslate.x = history.implicitWidth; histTranslate.y = 0 }
        panel.opacity = 0.4
        panel.scale = 0.96
        history.visible = true
        // Відкриття історії = усе прочитано
        if (dashboard)
            dashboard.unreadCount = 0
        openAnim.restart()
    }

    function closeHistory() {
        openAnim.stop()
        history.visible = false
        histTranslate.y = 0
        histTranslate.x = 12
        panel.opacity = 0
        panel.scale = 0.96
    }

    // ---------- Хелпери даних ----------
    function notificationTimestamp(id) {
        if (dashboard && typeof dashboard.notificationTimestamp === "function")
            return Number(dashboard.notificationTimestamp(id)) || 0
        if (dashboard && dashboard.notifTimes) {
            var t = dashboard.notifTimes[id]
            return t ? Number(t) : 0
        }
        return 0
    }

    function timeText(ts) {
        if (!ts || ts <= 0)
            return ""
        return Qt.formatDateTime(new Date(ts), "hh:mm")
    }

    function actionsJsonFor(n) {
        var out = []
        try {
            var src = n.actions
            if (src && typeof src.length === "number") {
                for (var i = 0; i < src.length; ++i) {
                    var a = src[i]
                    if (!a)
                        continue
                    var id = String(a.identifier || "")
                    var label = String(a.text || "").trim()
                    if (label.length === 0) {
                        if (id === "default")
                            label = I18n.t("audiocontrolpopup.open")
                        else if (id.length > 0)
                            label = id
                        else
                            continue
                    }
                    out.push({ identifier: id, text: label })
                }
            }
        } catch (e) {
            out = []
        }
        return JSON.stringify(out)
    }

    function makeEntry(kind, key, values) {
        return {
            kind: kind,
            key: key,
            label: values && values.label !== undefined ? String(values.label) : "",
            groupKey: values && values.groupKey !== undefined ? String(values.groupKey) : "",
            appName: values && values.appName !== undefined ? String(values.appName) : "",
            appIcon: values && values.appIcon !== undefined ? String(values.appIcon) : "",
            desktopEntry: values && values.desktopEntry !== undefined ? String(values.desktopEntry) : "",
            groupCount: values && values.groupCount !== undefined ? Number(values.groupCount) : 0,
            collapsed: values && values.collapsed === true,
            notifId: values && values.notifId !== undefined ? Number(values.notifId) : 0,
            summary: values && values.summary !== undefined ? String(values.summary) : "",
            body: values && values.body !== undefined ? String(values.body) : "",
            timeText: values && values.timeText !== undefined ? String(values.timeText) : "",
            actionsJson: values && values.actionsJson !== undefined ? String(values.actionsJson) : "[]",
            urgency: values && values.urgency !== undefined ? Number(values.urgency) : 0
        }
    }

    function buildEntries() {
        var entries = []
        if (!dashboard || !dashboard.notifModel)
            return entries
        var vals = dashboard.notifModel.values
        if (!vals)
            return entries

        var list = []
        for (var i = 0; i < vals.length; ++i) {
            if (vals[i])
                list.push(vals[i])
        }
        // Найновіші — зверху; без мітки часу — в кінці за id.
        list.sort(function(a, b) {
            var ta = history.notificationTimestamp(a.id)
            var tb = history.notificationTimestamp(b.id)
            if (ta !== tb) {
                if (ta <= 0) return 1
                if (tb <= 0) return -1
                return tb - ta
            }
            return Number(b.id || 0) - Number(a.id || 0)
        })

        var nowDate = new Date()
        var startToday = new Date(nowDate.getFullYear(), nowDate.getMonth(),
                                 nowDate.getDate()).getTime()
        var startYesterday = startToday - 86400000
        var MONTHS = [I18n.t("notificationhistory.january"), I18n.t("notificationhistory.february"), I18n.t("notificationhistory.march"), I18n.t("notificationhistory.april"), I18n.t("notificationhistory.may"), I18n.t("notificationhistory.june"),
                      I18n.t("notificationhistory.july"), I18n.t("notificationhistory.august"), I18n.t("notificationhistory.september"), I18n.t("notificationhistory.october"), I18n.t("notificationhistory.november"), I18n.t("notificationhistory.december")]

        function dayInfo(ts) {
            if (!ts || ts <= 0)
                return { key: "unknown", label: I18n.t("notificationhistory.earlier") }
            var d = new Date(ts)
            var start = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()
            if (start === startToday)
                return { key: "d" + start, label: I18n.t("notificationhistory.today") }
            if (start === startYesterday)
                return { key: "d" + start, label: I18n.t("notificationhistory.yesterday") }
            return {
                key: "d" + start,
                label: d.getDate() + " " + MONTHS[d.getMonth()] + " " + d.getFullYear()
            }
        }

        var buckets = []
        var bucketMap = {}
        for (i = 0; i < list.length; ++i) {
            var n = list[i]
            var ts = history.notificationTimestamp(n.id)
            var di = dayInfo(ts)
            var bucket = bucketMap[di.key]
            if (!bucket) {
                bucket = { key: di.key, label: di.label, apps: [], appMap: {} }
                bucketMap[di.key] = bucket
                buckets.push(bucket)
            }
            var appKey = String(n.desktopEntry || n.appName || "unknown").toLowerCase()
            var gk = di.key + "|" + appKey
            var group = bucket.appMap[gk]
            if (!group) {
                group = {
                    key: gk,
                    appName: String(n.appName || n.desktopEntry || I18n.t("notificationhistory.untitled")),
                    appIcon: String(n.appIcon || ""),
                    desktopEntry: String(n.desktopEntry || ""),
                    notifications: [],
                    latestTs: ts
                }
                bucket.appMap[gk] = group
                bucket.apps.push(group)
            }
            group.notifications.push({ n: n, ts: ts })
        }

        for (var b = 0; b < buckets.length; ++b) {
            var bk = buckets[b]
            entries.push(history.makeEntry("time", "time|" + bk.key, {
                label: bk.label
            }))
            for (var g = 0; g < bk.apps.length; ++g) {
                var grp = bk.apps[g]
                var isCollapsed = history.collapsedGroups[grp.key] === true
                entries.push(history.makeEntry("app", "app|" + grp.key, {
                    groupKey: grp.key,
                    appName: grp.appName,
                    appIcon: grp.appIcon,
                    desktopEntry: grp.desktopEntry,
                    groupCount: grp.notifications.length,
                    collapsed: isCollapsed,
                    timeText: history.timeText(grp.latestTs)
                }))
                if (isCollapsed)
                    continue
                for (var k = 0; k < grp.notifications.length; ++k) {
                    var item = grp.notifications[k]
                    var notif = item.n
                    entries.push(history.makeEntry("notif", "notif|" + Number(notif.id), {
                        groupKey: grp.key,
                        notifId: Number(notif.id),
                        summary: String(notif.summary || ""),
                        body: String(notif.body || ""),
                        timeText: history.timeText(item.ts),
                        actionsJson: history.actionsJsonFor(notif),
                        urgency: Number(notif.urgency || 0)
                    }))
                }
            }
        }
        return entries
    }

    // Очищення стану розгортання/згортання від видалених уведомлень і груп.
    function pruneStaleState(entries) {
        var activeIds = {}
        var activeGroups = {}
        for (var i = 0; i < entries.length; ++i) {
            var e = entries[i]
            if (e.kind === "notif")
                activeIds[String(e.notifId)] = true
            else if (e.kind === "app" && Number(e.groupCount) > 0)
                activeGroups[String(e.groupKey)] = true
        }
        var expChanged = false
        var expCopy = {}
        for (var k in history.expandedNotifs) {
            if (!history.expandedNotifs.hasOwnProperty(k))
                continue
            if (activeIds[k])
                expCopy[k] = true
            else
                expChanged = true
        }
        if (expChanged)
            history.expandedNotifs = expCopy
        var colChanged = false
        var colCopy = {}
        for (var g in history.collapsedGroups) {
            if (!history.collapsedGroups.hasOwnProperty(g))
                continue
            if (activeGroups[g])
                colCopy[g] = true
            else
                colChanged = true
        }
        if (colChanged)
            history.collapsedGroups = colCopy
    }

    // Інкрементальна синхронізація ListModel: спільний префікс/суфікс
    // зберігаються, змінюється лише середина → працюють add/remove анімації.
    function syncModel() {
        history._syncQueued = false
        if (!dashboard || !dashboard.notifModel) {
            if (histModel.count > 0)
                histModel.clear()
            if (Object.keys(history.expandedNotifs).length > 0)
                history.expandedNotifs = {}
            if (Object.keys(history.collapsedGroups).length > 0)
                history.collapsedGroups = {}
            return
        }
        var entries = history.buildEntries()
        history.pruneStaleState(entries)
        var oldKeys = []
        for (var i = 0; i < histModel.count; ++i)
            oldKeys.push(String(histModel.get(i).key || ""))
        var newKeys = []
        for (i = 0; i < entries.length; ++i)
            newKeys.push(String(entries[i].key || ""))

        var prefix = 0
        while (prefix < oldKeys.length && prefix < newKeys.length
               && oldKeys[prefix] === newKeys[prefix])
            ++prefix
        var suffix = 0
        while (suffix < oldKeys.length - prefix
               && suffix < newKeys.length - prefix
               && oldKeys[oldKeys.length - 1 - suffix] === newKeys[newKeys.length - 1 - suffix])
            ++suffix

        var oldMid = oldKeys.length - prefix - suffix
        var newMid = newKeys.length - prefix - suffix
        for (var r = 0; r < oldMid; ++r)
            histModel.remove(prefix)
        for (var a = 0; a < newMid; ++a)
            histModel.insert(prefix + a, entries[prefix + a])

        if (histModel.count !== entries.length) {
            histModel.clear()
            for (var z = 0; z < entries.length; ++z)
                histModel.append(entries[z])
            return
        }

        var roles = ["kind", "key", "label", "groupKey", "appName", "appIcon",
                     "desktopEntry", "groupCount", "collapsed", "notifId",
                     "summary", "body", "timeText", "actionsJson", "urgency"]
        for (i = 0; i < entries.length; ++i) {
            var row = histModel.get(i)
            var e = entries[i]
            for (var ri = 0; ri < roles.length; ++ri) {
                var role = roles[ri]
                if (row[role] !== e[role])
                    histModel.setProperty(i, role, e[role])
            }
        }
    }

    function scheduleSync() {
        if (history._syncQueued)
            return
        history._syncQueued = true
        Qt.callLater(function() { history.syncModel() })
    }

    function toggleExpanded(id) {
        var copy = {}
        for (var k in history.expandedNotifs) {
            if (history.expandedNotifs.hasOwnProperty(k))
                copy[k] = history.expandedNotifs[k]
        }
        if (copy[id])
            delete copy[id]
        else
            copy[id] = true
        history.expandedNotifs = copy
    }

    function toggleGroup(groupKey) {
        var copy = {}
        for (var k in history.collapsedGroups) {
            if (history.collapsedGroups.hasOwnProperty(k))
                copy[k] = history.collapsedGroups[k]
        }
        if (copy[groupKey])
            delete copy[groupKey]
        else
            copy[groupKey] = true
        history.collapsedGroups = copy
        history.scheduleSync()
    }

    function dismissItem(id) {
        if (!dashboard)
            return
        if (typeof dashboard.dismissNotificationById === "function") {
            dashboard.dismissNotificationById(id)
            return
        }
        var vals = dashboard.notifModel ? dashboard.notifModel.values : []
        for (var i = 0; i < vals.length; ++i) {
            if (vals[i] && Number(vals[i].id) === Number(id)) {
                vals[i].dismiss()
                return
            }
        }
    }

    function invokeItemAction(id, identifier) {
        if (dashboard && typeof dashboard.invokeNotificationAction === "function")
            return dashboard.invokeNotificationAction(id, identifier)
        return false
    }

    function iconSource(name) {
        var n = String(name || "").trim()
        if (n.length === 0)
            return ""
        if (n.charAt(0) === "/")
            return "file://" + n
        if (n.indexOf("file://") === 0 || n.indexOf("qrc:") === 0
                || n.indexOf("image://") === 0)
            return n
        var p = Quickshell.iconPath(n, true)
        if (!p)
            return ""
        return p.charAt(0) === "/" ? "file://" + p : p
    }

    // ---------- Реактивне оновлення моделі ----------
    Connections {
        target: I18n
        function onLanguageChanged() { history.scheduleSync() }
    }
    Connections {
        target: history.dashboard
        function onNotifRevisionChanged() { history.scheduleSync() }
    }
    Connections {
        target: history.dashboard ? history.dashboard.notifModel : null
        function onValuesChanged() { history.scheduleSync() }
        function onObjectInsertedPost() { history.scheduleSync() }
        function onObjectRemovedPost() { history.scheduleSync() }
    }
    Component.onCompleted: history.scheduleSync()
    onVisibleChanged: if (history.visible) history.scheduleSync()

    Shortcut {
        sequence: "Escape"
        enabled: history.visible
        onActivated: history.closeHistory()
    }

    // Поява: виїжджає у бік popupDirection + легкі opacity/scale; жодних станів не змінює.
    ParallelAnimation {
        id: openAnim
        NumberAnimation { target: histTranslate; property: "x"; to: 0; duration: Theme.animNormal; easing.type: Theme.easingStandard }
        NumberAnimation { target: histTranslate; property: "y"; to: 0; duration: Theme.animNormal; easing.type: Theme.easingStandard }
        NumberAnimation { target: panel; property: "opacity"; to: 1; duration: Theme.animNormal; easing.type: Theme.easingStandard }
        NumberAnimation { target: panel; property: "scale"; to: 1; duration: Theme.animNormal; easing.type: Theme.easingSpring; easing.overshoot: 1.05 }
    }

    Rectangle {
        id: panel
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg ? "transparent" : Theme.glassPopupSolid
        border.color: Theme.glassBorder
        border.width: 1

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.glassPopupSolid
            radius: Theme.radiusXl
            clip: true
        }

        ThemeEffectOverlay {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, Theme.radiusXl - 1)
            maxParticles: 16
            showWinterBaubles: true
            baublesPlacement: "right"
            baublesRightInset: 88
            visible: history.visible
            suspended: !history.visible
        }

        opacity: 0
        scale: 0.96
        transformOrigin: PanelController.barEdge === "bottom" ? Item.Bottom
            : (PanelController.barEdge === "left" ? Item.Left
                : (PanelController.barEdge === "right" ? Item.Right : Item.Top))
        transform: Translate {
            id: histTranslate
            x: 12
        }

        MouseArea { anchors.fill: parent; onClicked: {} }

        ColumnLayout {
            id: contentCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 8

            // ----- Заголовок -----
            RowLayout {
                id: headerRow
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    implicitWidth: 26
                    implicitHeight: 26
                    radius: Theme.radiusSm
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.32)
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        text: "󰂚"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                    }
                }

                Text {
                    text: I18n.t("notificationhistory.notification_history")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    font.bold: true
                    elide: Text.ElideRight
                }

                Rectangle {
                    visible: history.count > 0
                    implicitWidth: histCountText.implicitWidth + 12
                    implicitHeight: 16
                    radius: Theme.radiusRound
                    color: Theme.accent

                    Text {
                        id: histCountText
                        anchors.centerIn: parent
                        text: history.count
                        color: Theme.textDark
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                    }
                }

                Item { Layout.fillWidth: true }

                // Очищення історії
                Rectangle {
                    visible: history.count > 0
                    implicitWidth: clearRow.implicitWidth + 16
                    implicitHeight: 26
                    radius: Theme.radiusSm
                    color: histClearMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : "transparent"
                    border.color: histClearMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                        : "transparent"
                    border.width: 1

                    RowLayout {
                        id: clearRow
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            text: "󰎟"
                            color: histClearMa.containsMouse ? Theme.accentHover : Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }
                        Text {
                            text: I18n.t("aisidebar.clear")
                            color: histClearMa.containsMouse ? Theme.accentHover : Theme.accent
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.bold: true
                        }
                    }

                    MouseArea {
                        id: histClearMa
                        anchors.fill: parent
                        anchors.margins: -2
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (history.dashboard) history.dashboard.clearNotifications()
                    }
                }

                Rectangle {
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: Theme.radiusRound
                    color: histCloseMa.containsMouse
                           ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.2)
                           : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: histCloseMa.containsMouse ? Theme.accentRed : Theme.textMuted
                        font.pixelSize: 11
                        font.bold: true
                    }

                    MouseArea {
                        id: histCloseMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: history.closeHistory()
                    }
                }
            }

            // Тонкий роздільник між заголовком і вмістом
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.glassBorder
                opacity: 0.55
            }

            // ----- Список / порожній стан -----
            Item {
                id: listArea
                Layout.fillWidth: true
                clip: true
                height: history.listCap

                Column {
                    id: emptyHist
                    anchors.centerIn: parent
                    spacing: 8
                    visible: history.count === 0

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 44
                        height: 44
                        radius: Theme.radiusRound
                        color: Theme.glassCard
                        border.color: Theme.glassBorder
                        border.width: 1

                        Text {
                            anchors.centerIn: parent
                            text: "󰂛"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 20
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: I18n.t("notificationhistory.no_notifications")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: I18n.t("notificationhistory.new_messages_will_appear_here")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        opacity: 0.8
                    }
                }

                ListView {
                    id: histList
                    anchors.fill: parent
                    height: history.listCap
                    clip: true
                    spacing: history.sizeKey === "compact" ? 4
                        : (history.sizeKey === "large" ? 8 : 6)
                    model: histModel
                    verticalLayoutDirection: ListView.TopToBottom
                    boundsBehavior: Flickable.StopAtBounds

                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle {
                            implicitWidth: 4
                            radius: 2
                            color: Theme.accent
                            opacity: 0.45
                        }
                    }

                    // Мінімальна тривалість 1 мс: при вимкнених анімаціях
                    // (Theme.animFast/Normal == 0) ListView-переходи з нульовою
                    // тривалістю не завершували remove і залишали «мертві»
                    // делегати (порожні групи / старі картки) поверх моделі.
                    add: Transition {
                        ParallelAnimation {
                            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Math.max(1, Theme.animNormal); easing.type: Theme.easingStandard }
                            NumberAnimation { property: "scale"; from: 0.97; to: 1; duration: Math.max(1, Theme.animNormal); easing.type: Theme.easingStandard }
                        }
                    }
                    addDisplaced: Transition {
                        NumberAnimation { properties: "x,y"; duration: Math.max(1, Theme.animNormal); easing.type: Theme.easingStandard }
                    }
                    remove: Transition {
                        NumberAnimation { property: "opacity"; to: 0; duration: Math.max(1, Theme.animFast); easing.type: Theme.easingStandard }
                    }
                    removeDisplaced: Transition {
                        NumberAnimation { properties: "x,y"; duration: Math.max(1, Theme.animNormal); easing.type: Theme.easingStandard }
                    }

                    delegate: Item {
                        id: entry
                        width: ListView.view.width

                        readonly property string kind: String(model.kind || "")
                        readonly property string label: String(model.label || "")
                        readonly property string groupKey: String(model.groupKey || "")
                        readonly property string appName: String(model.appName || "")
                        readonly property string appIcon: String(model.appIcon || "")
                        readonly property string desktopEntry: String(model.desktopEntry || "")
                        readonly property int groupCount: Number(model.groupCount || 0)
                        readonly property bool collapsed: model.collapsed === true
                        readonly property int notifId: Number(model.notifId || 0)
                        readonly property string summary: String(model.summary || "")
                        readonly property string body: String(model.body || "")
                        readonly property string timeText: String(model.timeText || "")
                        readonly property string actionsJson: String(model.actionsJson || "[]")
                        readonly property int urgency: Number(model.urgency || 0)

                        readonly property bool isExpanded: history.expandedNotifs[entry.notifId] === true
                        readonly property var actions: {
                            try {
                                var a = JSON.parse(entry.actionsJson)
                                return Array.isArray(a) ? a : []
                            } catch (e) {
                                return []
                            }
                        }
                        readonly property bool hasLongText: histSummary.truncated
                            || histBodyCollapsed.truncated
                        readonly property bool hasToggle: entry.isExpanded
                            || entry.hasLongText || entry.actions.length > 0

                        height: entry.kind === "time" ? timeHeader.height
                            : (entry.kind === "app" && appHeader.visible ? appHeader.height
                            : (entry.kind === "notif" ? cardBox.height : 0))

                        // ---- Часовий роздільник ----
                        Item {
                            id: timeHeader
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            visible: entry.kind === "time"
                            height: timeHeaderRow.implicitHeight + 4

                            RowLayout {
                                id: timeHeaderRow
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Rectangle {
                                    Layout.preferredWidth: 4
                                    Layout.preferredHeight: 4
                                    radius: 2
                                    color: Theme.accent
                                }
                                Text {
                                    text: entry.label
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: Math.max(8, Math.round(history.m.histHeaderFont - 1))
                                    font.bold: true
                                    font.letterSpacing: 0.6
                                    textFormat: Text.PlainText
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 1
                                    color: Theme.glassBorder
                                    opacity: 0.5
                                }
                            }
                        }

                        // ---- Заголовок групи застосунку ----
                        Item {
                            id: appHeader
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            visible: entry.kind === "app" && entry.groupCount > 0
                            height: appHeaderRow.implicitHeight + 8

                            Rectangle {
                                anchors.fill: parent
                                anchors.topMargin: 1
                                anchors.bottomMargin: 1
                                radius: Theme.radiusSm
                                color: appHeadMa.containsMouse ? Theme.glassCard : "transparent"
                                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            }

                            RowLayout {
                                id: appHeaderRow
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 2
                                anchors.rightMargin: 4
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: history.m.histIconBox
                                    Layout.preferredHeight: history.m.histIconBox
                                    radius: Theme.radiusSm
                                    color: Theme.bgSurface
                                    border.color: Theme.glassBorder
                                    border.width: 1

                                    IconImage {
                                        anchors.centerIn: parent
                                        width: history.m.histIconSize
                                        height: history.m.histIconSize
                                        implicitSize: history.m.histIconSize
                                        visible: history.iconSource(entry.appIcon || entry.desktopEntry).length > 0
                                        source: history.iconSource(entry.appIcon || entry.desktopEntry)
                                        asynchronous: true
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        visible: history.iconSource(entry.appIcon || entry.desktopEntry).length === 0
                                        text: entry.appName.length > 0
                                              ? entry.appName.charAt(0).toUpperCase() : "󰂚"
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: Math.round(history.m.histIconSize * 0.82)
                                        font.bold: true
                                    }
                                }

                                Text {
                                    Layout.maximumWidth: Math.max(120, appHeader.width * 0.5)
                                    text: entry.appName.length > 0 ? entry.appName : I18n.t("notificationhistory.untitled")
                                    color: Theme.accent
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Math.round(history.m.histHeaderFont)
                                    font.bold: true
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }

                                Rectangle {
                                    Layout.preferredWidth: Math.max(18, countLbl.implicitWidth + 10)
                                    Layout.preferredHeight: 16
                                    radius: Theme.radiusRound
                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.32)
                                    border.width: 1

                                    Text {
                                        id: countLbl
                                        anchors.centerIn: parent
                                        text: entry.groupCount
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: Math.max(8, Math.round(history.m.histTimeFont))
                                        font.bold: true
                                    }
                                }

                                Text {
                                    visible: text.length > 0
                                    text: entry.timeText
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: Math.round(history.m.histTimeFont)
                                    textFormat: Text.PlainText
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: entry.collapsed ? "▸" : "▾"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                            }

                            MouseArea {
                                id: appHeadMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: history.toggleGroup(entry.groupKey)
                            }
                        }

                        // ---- Картка сповіщення ----
                        Rectangle {
                            id: cardBox
                            objectName: "historyCard"
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: history.m.histIndent
                            anchors.top: parent.top
                            visible: entry.kind === "notif"
                            // Мінімальна висота гарантує, що кнопка закриття
                            // повністю видима навіть у порожній/короткій картці.
                            height: visible
                                ? Math.max(cardContent.implicitHeight + history.m.histPadY * 2,
                                           history.m.histPadY * 2 + 22)
                                : 0
                            radius: Math.min(Theme.radiusMd, history.m.radius)
                            color: cardMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                            border.color: entry.urgency === 2
                                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.55)
                                : (cardMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
                            border.width: 1
                            clip: true

                            GradientBg {
                                anchors.fill: parent
                                enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
                                intensity: Theme.cfgGradientIntensity
                                target: "surf"
                                solidColor: cardMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                                radius: cardBox.radius
                                clip: true
                            }

                            Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                            MouseArea {
                                id: cardMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: entry.hasToggle ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: if (entry.hasToggle) history.toggleExpanded(entry.notifId)
                            }

                            ColumnLayout {
                                id: cardContent
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.leftMargin: history.m.histPadX
                                anchors.rightMargin: history.m.histPadX + 22
                                anchors.topMargin: history.m.histPadY
                                spacing: history.m.gapInner

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        id: histSummary
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        visible: text.length > 0
                                        text: entry.summary
                                        color: Theme.text
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Math.round(history.m.histTitleFont)
                                        font.bold: true
                                        wrapMode: Text.WrapAnywhere
                                        maximumLineCount: entry.isExpanded ? 6 : 1
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                    }

                                    Text {
                                        visible: text.length > 0
                                        text: entry.timeText
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: Math.round(history.m.histTimeFont)
                                        textFormat: Text.PlainText
                                    }
                                }

                                Text {
                                    id: histBodyCollapsed
                                    Layout.fillWidth: true
                                    visible: !entry.isExpanded && text.length > 0
                                    text: entry.body
                                    color: Theme.textSub
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: Math.round(history.m.histBodyFont)
                                    wrapMode: Text.WrapAnywhere
                                    maximumLineCount: history.m.histBodyLines
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: entry.isExpanded && text.length > 0
                                    text: entry.body
                                    color: Theme.textSub
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: Math.round(history.m.histBodyFont)
                                    wrapMode: Text.WrapAnywhere
                                    textFormat: Text.PlainText
                                }

                                Flow {
                                    id: histActionsFlow
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: visible ? implicitHeight : 0
                                    visible: entry.isExpanded && entry.actions.length > 0
                                    spacing: 6

                                    Repeater {
                                        model: entry.actions

                                        delegate: Rectangle {
                                            id: histActionBtn
                                            required property var modelData

                                            implicitWidth: histActionText.implicitWidth + 16
                                            width: Math.min(implicitWidth,
                                                            Math.max(72, histActionsFlow.width))
                                            implicitHeight: Math.max(22, history.m.actionHeight - 3)
                                            radius: Theme.radiusSm
                                            color: histActionMa.containsMouse
                                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.34)
                                            border.width: 1

                                            Text {
                                                id: histActionText
                                                anchors.centerIn: parent
                                                width: Math.max(20, histActionBtn.width - 16)
                                                horizontalAlignment: Text.AlignHCenter
                                                text: histActionBtn.modelData.text
                                                color: Theme.accent
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Math.max(9, Math.round(history.m.actionFont))
                                                font.bold: true
                                                elide: Text.ElideRight
                                                textFormat: Text.PlainText
                                            }

                                            MouseArea {
                                                id: histActionMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: history.invokeItemAction(
                                                    entry.notifId, histActionBtn.modelData.identifier)
                                            }
                                        }
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: visible ? toggleRow.implicitHeight : 0
                                    visible: entry.hasToggle

                                    RowLayout {
                                        id: toggleRow
                                        anchors.left: parent.left
                                        spacing: 4

                                        Text {
                                            text: entry.isExpanded ? I18n.t("notificationhistory.collapse")
                                                : (entry.hasLongText ? I18n.t("notificationhistory.show_all") : I18n.t("notificationhistory.actions"))
                                            color: Theme.accent
                                            font.pixelSize: Math.max(9, Math.round(history.m.actionFont))
                                            font.bold: true
                                            font.family: Theme.fontMono
                                        }
                                        Text {
                                            text: entry.isExpanded ? "󰅃" : "󰅀"
                                            color: Theme.accent
                                            font.family: Theme.fontMono
                                            font.pixelSize: Math.max(9, Math.round(history.m.actionFont))
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: history.toggleExpanded(entry.notifId)
                                    }
                                }
                            }

                            // Індивідуальне видалення
                            Rectangle {
                                objectName: "historyCloseButton"
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: history.m.histPadY
                                anchors.rightMargin: 4
                                width: 22
                                height: 22
                                radius: Theme.radiusRound
                                color: histDismissMa.containsMouse
                                       ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.22)
                                       : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "✕"
                                    color: histDismissMa.containsMouse ? Theme.accentRed : Theme.textMuted
                                    font.pixelSize: 9
                                    font.bold: true
                                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                }

                                MouseArea {
                                    id: histDismissMa
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: history.dismissItem(entry.notifId)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
