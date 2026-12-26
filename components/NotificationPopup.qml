import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "." // Theme, Config, NotificationToastCard
import "NotificationAppearance.js" as NotificationAppearance

// ============================================================================
// Спливаючі тости нових сповіщень (Notification Center 2.0).
//
// Джерело даних — ЄДИНИЙ NotificationServer у DashboardMenu (trackedNotifications).
// Цей компонент лише ВІДОБРАЖАЄ тости зі знімків і не є другою системою
// сповіщень. Викликається з DashboardMenu: push(n) — лише коли DND вимкнено.
//
// Можливості:
//  • 4 візуальні пресети (NotificationToastCard) на Theme-токенах;
//  • 4 кути екрана + відступ від країв (Config.Notifications.position/margin);
//  • індивідуальні розміри Compact / Normal / Large;
//  • тривалість, проміжок і максимум одночасних тостів із Config;
//  • іконка/зображення/дії сповіщення, розгортання довгого тексту;
//  • урахування геометрії панелі QuickShellUA (top/bottom/left/right).
// ============================================================================
PanelWindow {
    id: toastWindow

    // DashboardMenu: для виклику дій живої Notification (без збереження
    // посилань на QObject у делегатах — безпечно після dismiss).
    property var dashboard: NotificationService

    Component.onCompleted: NotificationService.registerToastHost(toastWindow)
    Component.onDestruction: NotificationService.unregisterToastHost(toastWindow)

    // Знімки тостів у порядку відображення (ListModel дає інкрементальні
    // вставки/видалення без повного regenerate усіх делегатів).
    property ListModel toastList: ListModel {
        id: toastModel
        dynamicRoles: true
    }
    property int seqCounter: 0

    // ---------- Налаштування з Config ----------
    readonly property string corner: NotificationAppearance.normalizePosition(Config.notificationsPosition)
    readonly property bool atTop: corner.indexOf("top") === 0
    readonly property bool atLeft: corner.indexOf("left") >= 0
    readonly property int edgeMargin: NotificationAppearance.clampMargin(Config.notificationsMargin)
    readonly property int gap: NotificationAppearance.clampGap(Config.notificationsGap)
    readonly property var m: NotificationAppearance.metrics(Config.notificationsSize)

    // ---------- Геометрія панелі QuickShellUA ----------
    // exclusionMode: Ignore → координати layer-shell відраховуються від краю
    // всього екрана; панель враховується явно, щоб тост не перекривав її.
    readonly property string panelPos: PanelController.panelPosition
    readonly property int panelInsetTop: panelPos === "top"
        ? (PanelController.panelThickness + Config.panelMarginTop) : 0
    readonly property int panelInsetBottom: panelPos === "bottom"
        ? (PanelController.panelThickness + Config.panelMarginTop) : 0
    readonly property int panelInsetLeft: panelPos === "left"
        ? (PanelController.panelWindowWidth + Config.panelMarginLeft) : 0
    readonly property int panelInsetRight: panelPos === "right"
        ? (PanelController.panelWindowWidth + Config.panelMarginRight) : 0

    visible: toastModel.count > 0
    color: "transparent"

    // Тост живе на тому самому моніторі, що й панель; без жорстко
    // зашитого імені виходу — перший доступний екран як безпечний fallback.
    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    anchors {
        top: toastWindow.atTop
        bottom: !toastWindow.atTop
        left: toastWindow.atLeft
        right: !toastWindow.atLeft
    }

    margins {
        top: toastWindow.atTop ? toastWindow.edgeMargin + toastWindow.panelInsetTop : 0
        bottom: !toastWindow.atTop ? toastWindow.edgeMargin + toastWindow.panelInsetBottom : 0
        left: toastWindow.atLeft ? toastWindow.edgeMargin + toastWindow.panelInsetLeft : 0
        right: !toastWindow.atLeft ? toastWindow.edgeMargin + toastWindow.panelInsetRight : 0
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-notifications"
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Разумні обмеження ширини (екран, панель, відступ) і висоти стосу.
    readonly property int maxAvailableWidth: {
        var sw = (toastWindow.screen && toastWindow.screen.width > 0)
            ? toastWindow.screen.width : 1920
        return Math.max(220, sw - panelInsetLeft - panelInsetRight - edgeMargin * 2 - 8)
    }
    readonly property int toastWidth: Math.min(m.width, maxAvailableWidth)

    readonly property int effectiveMaxVisible: {
        var base = NotificationAppearance.clampMaxVisible(Config.notificationsMaxVisible)
        var sh = (toastWindow.screen && toastWindow.screen.height > 0)
            ? toastWindow.screen.height : 1080
        var avail = Math.max(160, sh - edgeMargin * 2
                             - panelInsetTop - panelInsetBottom)
        var cap = Math.max(1, Math.floor(avail / (m.minToastHeight + gap)))
        return Math.max(1, Math.min(base, cap))
    }

    readonly property int maxExpandedBodyHeight: {
        return Math.max(72, Math.min(m.maxExpandedBody,
            Math.round(availableHeight * 0.28)))
    }

    readonly property int maxImageHeight: {
        return Math.max(48, Math.min(m.imageMaxH,
            Math.round(availableHeight * 0.16)))
    }

    // Висота, доступна для стосу тостів (екран мінус відступи та панель).
    readonly property int availableHeight: {
        var sh = (toastWindow.screen && toastWindow.screen.height > 0)
            ? toastWindow.screen.height : 1080
        return Math.max(160, sh - edgeMargin * 2
                        - panelInsetTop - panelInsetBottom)
    }

    implicitWidth: toastWidth
    implicitHeight: toastsCol.implicitHeight

    onAtTopChanged: rebuildOrder()
    onEffectiveMaxVisibleChanged: trimToMax()
    onAvailableHeightChanged: scheduleFit()
    onGapChanged: scheduleFit()

    // Якщо реальна висота стосу (з урахуванням довгих карток, зображень,
    // дій та розгортання) перевищує доступну висоту екрана — прибираємо
    // найстаріші тости, доки стос не поміститься. Це краще за обрізання
    // картки або вихід вікна за межі монітора.
    property bool _fitQueued: false
    function stackHeight() {
        var total = 0
        var n = 0
        var kids = toastsCol.children
        for (var i = 0; i < kids.length; ++i) {
            var ch = kids[i]
            if (!ch || ch.height === undefined || ch.height <= 0
                    || ch.visible === false)
                continue
            total += ch.height
            n++
        }
        return n > 0 ? total + (n - 1) * gap : 0
    }
    function scheduleFit() {
        if (_fitQueued)
            return
        _fitQueued = true
        Qt.callLater(function() { toastWindow.fitToAvailableHeight() })
    }
    function fitToAvailableHeight() {
        _fitQueued = false
        if (toastModel.count > 1 && stackHeight() > availableHeight) {
            removeOldest()
            scheduleFit()
        }
    }

    // ---------- Знімок живого Notification ----------
    // Звичайний JS-об'єкт: Notification може бути видалений з історії, поки
    // тост ще показано; посилання на знищений QObject у делегаті = SEGV.
    function snapshot(n) {
        var actions = []
        try {
            var src = n.actions
            if (src && typeof src.length === "number") {
                for (var i = 0; i < src.length; ++i) {
                    var a = src[i]
                    if (a && a.identifier !== undefined) {
                        actions.push({
                            identifier: String(a.identifier),
                            text: String(a.text || "")
                        })
                    }
                }
            }
        } catch (e) {
            actions = []
        }
        var img = ""
        try {
            img = n.image ? String(n.image) : ""
            if (img.length === 0 && n.hints) {
                var h = n.hints
                var cand = h["image-path"] !== undefined ? h["image-path"]
                    : (h["image_path"] !== undefined ? h["image_path"] : "")
                if (typeof cand === "string")
                    img = cand
            }
        } catch (e2) {
            img = ""
        }
        return {
            toastId: Number(n.id),
            appName: String(n.appName || ""),
            summary: String(n.summary || ""),
            body: String(n.body || ""),
            appIcon: String(n.appIcon || ""),
            desktopEntry: String(n.desktopEntry || ""),
            image: img,
            urgency: Number(n.urgency || 0),
            actionsJson: JSON.stringify(actions),
            expireTimeout: Number(n.expireTimeout || 0),
            timeText: Qt.formatDateTime(new Date(), "hh:mm")
        }
    }

    function _copyRec(r) {
        return {
            toastId: Number(r.toastId),
            seq: Number(r.seq),
            appName: String(r.appName || ""),
            summary: String(r.summary || ""),
            body: String(r.body || ""),
            appIcon: String(r.appIcon || ""),
            desktopEntry: String(r.desktopEntry || ""),
            image: String(r.image || ""),
            urgency: Number(r.urgency || 0),
            actionsJson: String(r.actionsJson || "[]"),
            expireTimeout: Number(r.expireTimeout || 0),
            timeText: String(r.timeText || "")
        }
    }

    function push(n) {
        if (!n)
            return
        var id = Number(n.id)
        // Оновлення вже показаного тоста (застосунок замінив сповіщення з
        // тим самим id): оновлюємо вміст на місці, а не ігноруємо зміну.
        var existing = -1
        for (var e = 0; e < toastModel.count; ++e) {
            if (Number(toastModel.get(e).toastId) === id) {
                existing = e
                break
            }
        }
        if (existing >= 0) {
            var upd = snapshot(n)
            var keys = ["appName", "summary", "body", "appIcon", "desktopEntry",
                        "image", "urgency", "actionsJson", "expireTimeout", "timeText"]
            for (var u = 0; u < keys.length; ++u)
                toastModel.setProperty(existing, keys[u], upd[keys[u]])
            return
        }
        var max = effectiveMaxVisible
        while (toastModel.count >= max && toastModel.count > 0)
            removeOldest()
        var rec = snapshot(n)
        rec.seq = ++seqCounter
        if (atTop)
            toastModel.insert(0, rec)
        else
            toastModel.append(rec)
    }

    function removeOldest() {
        if (toastModel.count <= 0)
            return
        toastModel.remove(atTop ? toastModel.count - 1 : 0)
    }

    function trimToMax() {
        var max = effectiveMaxVisible
        var guard = 0
        while (toastModel.count > max && guard++ < 64)
            removeOldest()
    }

    function rebuildOrder() {
        if (toastModel.count <= 1)
            return
        var recs = []
        for (var i = 0; i < toastModel.count; ++i)
            recs.push(_copyRec(toastModel.get(i)))
        recs.sort(function(a, b) {
            return toastWindow.atTop ? (b.seq - a.seq) : (a.seq - b.seq)
        })
        toastModel.clear()
        for (var k = 0; k < recs.length; ++k)
            toastModel.append(recs[k])
    }

    function removeToast(id) {
        // Реентерабельність: мутація моделі з обробника делегата відкладається.
        Qt.callLater(function() {
            var tid = Number(id)
            for (var i = 0; i < toastModel.count; ++i) {
                if (Number(toastModel.get(i).toastId) === tid) {
                    toastModel.remove(i)
                    return
                }
            }
        })
    }

    function clearAll() {
        toastModel.clear()
    }

    function effectiveTimeout(expireTimeout) {
        var fm = NotificationAppearance.clampDuration(Config.notificationsDuration)
        var exp = Number(expireTimeout || 0)
        if (!isNaN(exp) && exp > 0)
            return Math.max(1000, Math.min(exp, fm))
        return fm
    }

    function invokeAction(id, identifier) {
        if (dashboard && typeof dashboard.invokeNotificationAction === "function")
            return dashboard.invokeNotificationAction(id, identifier)
        return false
    }

    // Список тостів.
    // Вікно саме позиціонується layer-shell-якорями та margins; всередині
    // contentItem Column завжди починається в (0,0) і має ширину toastWidth.
    // Динамічні anchors тут не використовуються: перемикання лівого/правого
    // якоря в Qt Quick ламало width-binding і зсувало картки за межі вікна.
    // Порядок у Column залежить від кута: для верхніх кутів новий тост
    // з'являється зверху (insert(0)), для нижніх — знизу (append).
    Column {
        id: toastsCol
        x: 0
        y: 0
        width: toastWindow.toastWidth
        spacing: toastWindow.gap

        // Реальна висота стосу змінюється при появі/розгортанні/зміні
        // розміру картки — після перерахунку перевіряємо, чи влазить він.
        onImplicitHeightChanged: toastWindow.scheduleFit()

        Repeater {
            model: toastModel

            delegate: Item {
                id: toastItem

                width: toastWindow.toastWidth
                height: toastCard.height
                property bool closing: false

                // Поява: м'яке зникнення/масштаб у стилі панелі.
                opacity: 0
                scale: 0.96
                transformOrigin: Item.Center
                Behavior on opacity {
                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                }
                Behavior on scale {
                    NumberAnimation {
                        duration: Theme.animNormal
                        easing.type: Theme.easingStandard
                    }
                }
                Component.onCompleted: {
                    toastItem.opacity = 1
                    toastItem.scale = 1
                }

                readonly property var parsedActions: {
                    try {
                        var a = JSON.parse(String(model.actionsJson || "[]"))
                        return Array.isArray(a) ? a : []
                    } catch (e) {
                        return []
                    }
                }

                readonly property var infoData: ({
                    appName: String(model.appName || ""),
                    summary: String(model.summary || ""),
                    body: String(model.body || ""),
                    appIcon: String(model.appIcon || ""),
                    desktopEntry: String(model.desktopEntry || ""),
                    image: String(model.image || ""),
                    urgency: Number(model.urgency || 0),
                    timeText: String(model.timeText || ""),
                    actions: parsedActions
                })

                function startClose() {
                    if (closing)
                        return
                    closing = true
                    toastItem.opacity = 0
                    toastItem.scale = 0.96
                    closeTimer.restart()
                }

                NotificationToastCard {
                    id: toastCard
                    width: parent.width
                    info: toastItem.infoData
                    maxExpandedBodyHeight: toastWindow.maxExpandedBodyHeight
                    maxImageHeight: toastWindow.maxImageHeight

                    onActionInvoked: function(identifier) {
                        toastWindow.invokeAction(model.toastId, identifier)
                        toastItem.startClose()
                    }
                    onDefaultActionRequested: {
                        toastWindow.invokeAction(model.toastId, "default")
                        toastItem.startClose()
                    }
                    onDismissRequested: toastItem.startClose()
                }

                // Автозакриття: таймер існує лише поки тост видимий і не
                // розгорнутий/наведений; зупиняється разом із делегатом.
                Timer {
                    id: autoTimer
                    interval: toastWindow.effectiveTimeout(model.expireTimeout)
                    running: !toastItem.closing && !toastCard.expanded
                        && !toastCard.hovered
                    repeat: false
                    onTriggered: toastItem.startClose()
                }

                // Коротка анімація виходу перед видаленням із моделі.
                Timer {
                    id: closeTimer
                    interval: Math.max(1, Theme.animFast)
                    repeat: false
                    onTriggered: toastWindow.removeToast(model.toastId)
                }
            }
        }
    }
}
