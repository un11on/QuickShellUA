pragma Singleton
import QtQuick

// ============================================================================
// SurfaceRouter — єдиний декларативний маршрутизатор оверлеїв та поверхонь
// QuickShellUA з взаємовиключними групами (exclusive groups).
//
// Гарантує, що важкі модальні поверхні ("modal") ніколи не накладаються одна
// на одну: відкриття CommandPalette автоматично закриває ControlCenter,
// ClipboardManager, PowerOverlay тощо.
//
// Також зберігає `pendingSettingId` для миттєвого deep-link переходу до
// конкретного налаштування всередині ControlCenter (з CommandPalette або
// пошуку в бічній панелі ControlCenter).
// ============================================================================
QtObject {
    id: router

    // Декларативний реєстр поверхонь:
    //   id -> { id, aliases[], exclusiveGroup, openFn, closeFn, isOpenFn, forceUnloadFn, statusFn }
    property var _registry: ({})
    property var _aliases: ({})

    // Поточна активна (остання відкрита) поверхня
    property string activeSurface: ""

    // Deep-link стан для переходу на конкретне налаштування у ControlCenter
    property string pendingSettingId: ""
    property string pendingSubTab: ""
    property int pendingSettingSeq: 0
    // Активний підпункт дерева налаштувань (двостороння синхронізація сайдбар ↔ сторінка)
    property string activeSubItem: ""

    signal surfaceOpened(string id)
    signal surfaceClosed(string id)
    signal settingJumpRequested(string settingId, string subTab, int seq)

    // Реєстрація поверхні (викликається з shell.qml при ініціалізації)
    function register(spec) {
        if (!spec || !spec.id)
            return
        var id = String(spec.id)
        var group = String(spec.exclusiveGroup || "")
        var aliases = Array.isArray(spec.aliases) ? spec.aliases : []

        var entry = {
            id: id,
            aliases: aliases,
            exclusiveGroup: group,
            openFn: typeof spec.open === "function" ? spec.open : null,
            closeFn: typeof spec.close === "function" ? spec.close : null,
            isOpenFn: typeof spec.isOpen === "function" ? spec.isOpen : null,
            forceUnloadFn: typeof spec.forceUnload === "function" ? spec.forceUnload : null,
            statusFn: typeof spec.status === "function" ? spec.status : null
        }
        router._registry[id] = entry
        router._aliases[id.toLowerCase()] = id
        for (var i = 0; i < aliases.length; ++i) {
            var al = String(aliases[i] || "").trim().toLowerCase()
            if (al !== "")
                router._aliases[al] = id
        }
    }

    function resolveId(nameOrAlias) {
        var key = String(nameOrAlias || "").trim().toLowerCase()
        if (key === "")
            return ""
        return router._aliases[key] || ""
    }

    function isOpen(idOrAlias) {
        var id = router.resolveId(idOrAlias)
        if (id === "")
            return false
        var entry = router._registry[id]
        if (!entry || !entry.isOpenFn)
            return false
        try {
            return !!entry.isOpenFn()
        } catch (e) {
            return false
        }
    }

    function closeGroup(group, exceptId) {
        var grp = String(group || "")
        if (grp === "")
            return
        var skip = router.resolveId(exceptId) || String(exceptId || "")
        for (var id in router._registry) {
            if (id === skip)
                continue
            var entry = router._registry[id]
            if (!entry || entry.exclusiveGroup !== grp)
                continue
            if (entry.isOpenFn && entry.isOpenFn()) {
                if (entry.closeFn)
                    entry.closeFn()
                router.surfaceClosed(id)
            }
        }
    }

    function closeAll(exceptId) {
        var skip = router.resolveId(exceptId) || String(exceptId || "")
        for (var id in router._registry) {
            if (id === skip)
                continue
            var entry = router._registry[id]
            if (!entry)
                continue
            if (entry.isOpenFn && entry.isOpenFn()) {
                if (entry.closeFn)
                    entry.closeFn()
                router.surfaceClosed(id)
            }
        }
        if (skip === "" || !router.isOpen(skip))
            router.activeSurface = ""
    }

    function open(idOrAlias, params, options) {
        var id = router.resolveId(idOrAlias)
        if (id === "")
            return false
        var entry = router._registry[id]
        if (!entry || !entry.openFn)
            return false

        var preserve = !!(options && options.preserveOverlays)
        if (!preserve && entry.exclusiveGroup !== "")
            router.closeGroup(entry.exclusiveGroup, id)

        entry.openFn(params)
        if (!preserve)
            router.activeSurface = id
        router.surfaceOpened(id)
        return true
    }

    function close(idOrAlias) {
        var id = router.resolveId(idOrAlias)
        if (id === "")
            return false
        var entry = router._registry[id]
        if (!entry || !entry.closeFn)
            return false

        entry.closeFn()
        if (router.activeSurface === id)
            router.activeSurface = ""
        router.surfaceClosed(id)
        return true
    }

    function toggle(idOrAlias, params) {
        var id = router.resolveId(idOrAlias)
        if (id === "")
            return false
        if (router.isOpen(id)) {
            router.close(id)
            return false
        }
        router.open(id, params)
        return true
    }

    // Повідомлення від самої поверхні, коли вона закрилась внутрішньо (Esc / клік поза вікном)
    function notifyClosed(idOrAlias) {
        var id = router.resolveId(idOrAlias)
        if (id === "")
            return
        if (router.activeSurface === id)
            router.activeSurface = ""
        router.surfaceClosed(id)
    }

    // Зручний deep-link у конкретне налаштування ControlCenter
    function openSetting(pageId, settingId, subTab) {
        var targetPage = String(pageId || "monitors")
        var targetSetting = String(settingId || "")
        var targetSub = String(subTab || "")
        router.pendingSettingId = targetSetting
        router.pendingSubTab = targetSub
        if (targetSub !== "")
            router.activeSubItem = targetPage + "." + targetSub
        else if (targetSetting !== "")
            router.activeSubItem = targetSetting
        if (targetSetting !== "" || targetSub !== "") {
            router.pendingSettingSeq++
            router.settingJumpRequested(targetSetting, targetSub, router.pendingSettingSeq)
        }
        return router.open("controlCenter", {
            page: targetPage,
            settingId: targetSetting,
            subTab: targetSub
        })
    }

    function clearPendingSetting(expectedId) {
        if (expectedId !== undefined && expectedId !== "" && router.pendingSettingId !== expectedId)
            return
        router.pendingSettingId = ""
        router.pendingSubTab = ""
    }

    // Примусове вивантаження конкретної або всіх неактивних поверхонь (для діагностики/пам'яті)
    function forceUnload(idOrAlias) {
        if (idOrAlias === undefined || idOrAlias === null || String(idOrAlias).trim() === "" || String(idOrAlias) === "all") {
            var unloadedList = []
            for (var id in router._registry) {
                var e = router._registry[id]
                if (e && e.forceUnloadFn && (!e.isOpenFn || !e.isOpenFn())) {
                    e.forceUnloadFn()
                    unloadedList.push(id)
                }
            }
            return unloadedList
        }
        var resolved = router.resolveId(idOrAlias)
        if (resolved === "")
            return []
        var entry = router._registry[resolved]
        if (entry && entry.forceUnloadFn) {
            entry.forceUnloadFn()
            return [resolved]
        }
        return []
    }

    // Діагностичний знімок усіх зареєстрованих поверхонь
    function snapshot() {
        var out = {
            activeSurface: router.activeSurface,
            pendingSettingId: router.pendingSettingId,
            surfaces: {}
        }
        for (var id in router._registry) {
            var e = router._registry[id]
            var st = (e && e.statusFn) ? e.statusFn() : ({})
            st.group = e.exclusiveGroup
            st.open = e.isOpenFn ? !!e.isOpenFn() : false
            out.surfaces[id] = st
        }
        return out
    }
}
