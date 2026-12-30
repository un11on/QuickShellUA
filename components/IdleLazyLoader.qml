import QtQuick
import Quickshell

// ============================================================================
// IdleLazyLoader — двофазний ленивий Loader з теплим кешем (40 с).
//
// Фаза 1 (wanted = true):
//   Мигтєве завантаження з sourceUrl (якщо ще не завантажено), або 0 мс
//   повторне відкриття, якщо вікно ще лежить у теплому кеші.
//
// Фаза 2 (wanted = false):
//   Вікно залишається теплим у пам'яті протягом `unloadDelay` мс (за замовч.
//   40 000 мс). Якщо за цей час його знову не відкрили (і `isItemIdle` дозволяє
//   вивантаження), викликається `aboutToUnload` / `beforeUnload`, потім
//   повне вивантаження (`active = false`, `setSource("")`), скидання `keepAlive`
//   та двоступеневий GC (`Qt.callLater(gc)` + повторний `gc()` через 600 мс).
// ============================================================================
Item {
    id: lazyRoot

    visible: false
    width: 0
    height: 0

    // Шлях до QML-компонента (відносний до shellDir або file:// URL)
    property string sourceUrl: ""
    // Зовнішній намір: чи має компонент бути відкритим зараз
    property bool wanted: false
    // Затримка перед реальним вивантаженням після закриття (мс)
    property int unloadDelay: 1500
    // true, поки компонент завантажений або утримується у теплому кеші
    property bool keepAlive: false

    // Опційні JS-хуки:
    //   isItemIdle(item) -> bool (якщо false — чекаємо завершення анімації/дії)
    //   beforeUnload(item) -> void (наприклад, ControlCenter.unloadPage())
    property var isItemIdle: null
    property var beforeUnload: null

    readonly property alias item: innerLoader.item
    readonly property alias active: innerLoader.active
    readonly property alias status: innerLoader.status
    readonly property bool loaded: innerLoader.status === Loader.Ready && innerLoader.item !== null
    readonly property bool warmCached: loaded && !wanted

    signal itemLoaded(var loadedItem)
    signal aboutToUnload(var unloadingItem)
    signal unloaded()

    function _resolveSource() {
        var s = String(lazyRoot.sourceUrl || "").trim()
        if (s === "")
            return ""
        if (s.indexOf("://") !== -1 || s.indexOf("qs:") === 0)
            return s
        if (s.charAt(0) === "/")
            return Qt.resolvedUrl("file://" + s)
        // Зберігаємо віртуальну схему Quickshell (qs:@/qs/...), щоб
        // завантажені компоненти ділили ті самі екземпляри singleton-ів, що й shell.qml.
        return Qt.resolvedUrl("../" + s)
    }

    function _ensureLoaded() {
        unloadTimer.stop()
        retryTimer.stop()
        gcTimer.stop()
        lazyRoot.keepAlive = true
        if (!innerLoader.active || innerLoader.status === Loader.Null) {
            var resolved = lazyRoot._resolveSource()
            if (resolved !== "") {
                innerLoader.setSource(resolved)
                innerLoader.active = true
            }
        }
    }

    function _scheduleUnload() {
        retryTimer.stop()
        if (!innerLoader.active && innerLoader.item === null) {
            lazyRoot.keepAlive = false
            return
        }
        unloadTimer.interval = Math.max(0, lazyRoot.unloadDelay)
        unloadTimer.restart()
    }

    function _performUnload() {
        unloadTimer.stop()
        retryTimer.stop()
        var current = innerLoader.item
        if (current !== null) {
            lazyRoot.aboutToUnload(current)
            if (typeof lazyRoot.beforeUnload === "function") {
                try {
                    lazyRoot.beforeUnload(current)
                } catch (e) {
                    console.warn("IdleLazyLoader: beforeUnload error:", e)
                }
            }
        }
        innerLoader.active = false
        innerLoader.source = ""
        lazyRoot.keepAlive = false
        Qt.callLater(gc)
        gcTimer.restart()
        lazyRoot.unloaded()
    }

    // Примусове негайне вивантаження (для діагностики або звільнення пам'яті).
    function forceUnloadNow() {
        lazyRoot.wanted = false
        unloadTimer.stop()
        retryTimer.stop()
        if (innerLoader.active || innerLoader.item !== null || lazyRoot.keepAlive)
            lazyRoot._performUnload()
    }

    // Повторно запланувати відлік теплого кешу (наприклад, після завершення анімації закриття).
    function notifyIdle() {
        if (!lazyRoot.wanted && (innerLoader.active || innerLoader.item !== null))
            lazyRoot._scheduleUnload()
    }

    onWantedChanged: {
        if (lazyRoot.wanted)
            lazyRoot._ensureLoaded()
        else
            lazyRoot._scheduleUnload()
    }

    onSourceUrlChanged: {
        if (lazyRoot.wanted && !lazyRoot.loaded)
            lazyRoot._ensureLoaded()
    }

    Component.onCompleted: {
        if (lazyRoot.wanted && !lazyRoot.loaded)
            lazyRoot._ensureLoaded()
    }

    Loader {
        id: innerLoader
        active: false
        onLoaded: {
            if (item !== null)
                lazyRoot.itemLoaded(item)
        }
        onStatusChanged: {
            if (status === Loader.Error) {
                console.warn("IdleLazyLoader: failed to load", lazyRoot.sourceUrl)
                lazyRoot.keepAlive = false
            } else if (status === Loader.Null) {
                Qt.callLater(gc)
                gcTimer.restart()
            }
        }
    }

    Timer {
        id: unloadTimer
        interval: lazyRoot.unloadDelay
        repeat: false
        onTriggered: {
            if (lazyRoot.wanted)
                return
            var it = innerLoader.item
            if (it !== null && typeof lazyRoot.isItemIdle === "function") {
                var idle = true
                try {
                    idle = !!lazyRoot.isItemIdle(it)
                } catch (e) {
                    idle = true
                }
                if (!idle) {
                    retryTimer.restart()
                    return
                }
            }
            lazyRoot._performUnload()
        }
    }

    Timer {
        id: retryTimer
        interval: 350
        repeat: false
        onTriggered: {
            if (lazyRoot.wanted)
                return
            var it = innerLoader.item
            if (it !== null && typeof lazyRoot.isItemIdle === "function") {
                var idle = true
                try {
                    idle = !!lazyRoot.isItemIdle(it)
                } catch (e) {
                    idle = true
                }
                if (!idle) {
                    retryTimer.restart()
                    return
                }
            }
            lazyRoot._performUnload()
        }
    }

    Timer {
        id: gcTimer
        interval: 600
        repeat: false
        onTriggered: {
            if (!innerLoader.active && innerLoader.item === null)
                gc()
        }
    }
}
