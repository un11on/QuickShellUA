pragma Singleton
import QtQuick
import Quickshell
import "."

// ============================================================================
// DockService — строго подійний сервіс моделі та дій нижнього доку (AppDock).
//
// Бюджет продуктивності:
//   • 0.0% idle CPU/GPU: жодного фонового polling'а.
//   • Коли Config.dockEnabled === false, підписки вимкнені, CompositorService.clients
//     не опитується, жодні таймери не працюють.
//   • Групує відкриті вікна CompositorService.clients із Config.dockPinnedApps за
//     канонічним appId/class (без дублювання закріплених програм).
// ============================================================================
QtObject {
    id: root

    // Об'єднана модель елементів доку (закріплені + відкриті незакріплені)
    property var items: []
    property var pinnedItems: []
    property var runningOnlyItems: []
    property int totalWindowCount: 0
    property int activeWsClients: 0
    property bool shouldDodge: false
    property int revision: 0

    property bool _watching: false
    property bool _seedingAttempted: false
    property var _entryCache: ({})
    property var _iconCache: ({})
    property var _catalogCache: null
    property int _desktopRev: 0

    // --- Event-driven connections (strictly disabled when dock is off) ---
    property Connections _hyprConn: Connections {
        target: CompositorService
        enabled: Config.dockEnabled
        function onClientsUpdated() { root.rebuild() }
        function onActiveWindowUpdated() { root.rebuild() }
        function onWorkspacesUpdated() { root.rebuild() }
        function onMonitorsUpdated() { root.rebuild() }
        function onFullscreenUpdated() { root.rebuild() }
        function onSnapshotReceived() { root.rebuild() }
    }

    property Connections _cfgConn: Connections {
        target: Config
        function onDockEnabledChanged() { root._syncWatchState() }
        function onDockVisibilityModeChanged() {
            if (Config.dockEnabled)
                root.rebuild()
        }
        function onSettingsChanged() {
            if (Config.dockEnabled) {
                root._maybeSeedDefaultPins()
                root.rebuild()
            }
        }
    }

    property Connections _desktopConn: Connections {
        target: DesktopEntries
        enabled: Config.dockEnabled
        function onApplicationsChanged() {
            root._invalidateDesktopCache()
            root._maybeSeedDefaultPins()
            root.rebuild()
        }
    }

    function _invalidateDesktopCache() {
        root._entryCache = ({})
        root._iconCache = ({})
        root._catalogCache = null
        root._desktopRev++
    }

    function _syncWatchState() {
        if (Config.dockEnabled) {
            if (!root._watching) {
                root._watching = true
                CompositorService.retainClients()
            }
            root._maybeSeedDefaultPins()
            root.rebuild()
        } else {
            if (root._watching) {
                root._watching = false
                CompositorService.releaseClients()
            }
            root.items = []
            root.pinnedItems = []
            root.runningOnlyItems = []
            root.totalWindowCount = 0
            root.shouldDodge = false
            root.activeWsClients = 0
            root.revision++
        }
    }

    // ========================================================================
    // Нормалізація appId та пошук .desktop / іконок через нативний DesktopEntries
    // ========================================================================
    function _cleanStr(val) {
        return String(val === undefined || val === null ? "" : val).trim()
    }

    function _stripDesktopSuffix(val) {
        const s = root._cleanStr(val)
        if (s.length > 8 && s.slice(-8).toLowerCase() === ".desktop")
            return s.slice(0, -8)
        return s
    }

    function _normalizeId(val) {
        let s = root._stripDesktopSuffix(val).toLowerCase()
        s = s.replace(/[^a-z0-9]+/g, "-")
        return s.replace(/^-+|-+$/g, "")
    }

    function _stripCommonSuffixes(val) {
        let s = String(val || "")
        let prev = ""
        while (s !== prev) {
            prev = s
            s = s.replace(/-(desktop|bin|stable|beta|nightly|dev|developer|git|native|wayland|browser|client|esr|appimage|app)$/i, "")
        }
        return s
    }

    function _addUnique(list, val) {
        const s = root._cleanStr(val)
        if (s === "")
            return
        if (list.indexOf(s) === -1)
            list.push(s)
    }

    function _reverseDnsTail(val) {
        const clean = root._stripDesktopSuffix(val).toLowerCase()
        if (clean.indexOf(".") === -1)
            return ""
        const parts = clean.split(".")
        const generic = {
            app: true, application: true, bin: true, browser: true,
            client: true, desktop: true, launcher: true, native: true,
            stable: true, wayland: true
        }
        for (let i = parts.length - 1; i >= 0; --i) {
            const p = parts[i].replace(/_/g, "-")
            if (p.length >= 2 && !generic[p])
                return p
        }
        return ""
    }

    function _appIdVariants(val) {
        const out = []
        const raw = root._cleanStr(val)
        if (raw === "")
            return out
        const noExt = root._stripDesktopSuffix(raw)
        const lower = raw.toLowerCase()
        const lowerNoExt = noExt.toLowerCase()
        const norm = root._normalizeId(noExt)

        root._addUnique(out, raw)
        root._addUnique(out, noExt)
        root._addUnique(out, lower)
        root._addUnique(out, lowerNoExt)
        root._addUnique(out, norm)
        root._addUnique(out, root._stripCommonSuffixes(norm))
        root._addUnique(out, root._stripCommonSuffixes(lowerNoExt))

        const tail = root._reverseDnsTail(raw)
        if (tail !== "") {
            root._addUnique(out, tail)
            root._addUnique(out, root._normalizeId(tail))
            root._addUnique(out, root._stripCommonSuffixes(root._normalizeId(tail)))
        }
        return out
    }

    function _desktopApps() {
        try {
            return (DesktopEntries.applications && DesktopEntries.applications.values)
                ? DesktopEntries.applications.values : []
        } catch (e) {
            return []
        }
    }

    function _scanDesktopEntries(identifiers) {
        const apps = root._desktopApps()
        if (!apps || apps.length === 0)
            return null

        const wanted = ({})
        for (let i = 0; i < identifiers.length; ++i) {
            const variants = root._appIdVariants(identifiers[i])
            for (let j = 0; j < variants.length; ++j) {
                const k = root._normalizeId(variants[j])
                if (k !== "") {
                    wanted[k] = true
                    const base = root._stripCommonSuffixes(k)
                    if (base !== "")
                        wanted[base] = true
                }
            }
        }

        let best = null
        let bestScore = 0
        for (let a = 0; a < apps.length; ++a) {
            const entry = apps[a]
            if (!entry)
                continue
            const idKey = root._normalizeId(entry.id)
            const classKey = root._normalizeId(entry.startupClass)
            const nameKey = root._normalizeId(entry.name)
            let execKey = ""
            try {
                if (entry.command && entry.command.length > 0) {
                    let exe = String(entry.command[0] || "")
                    const slash = exe.lastIndexOf("/")
                    if (slash !== -1)
                        exe = exe.slice(slash + 1)
                    execKey = root._stripCommonSuffixes(root._normalizeId(exe))
                }
            } catch (e2) {}

            let score = 0
            if (idKey !== "" && wanted[idKey])
                score = 100
            else if (classKey !== "" && wanted[classKey])
                score = 92
            else if (idKey !== "" && wanted[root._stripCommonSuffixes(idKey)])
                score = 82
            else if (nameKey !== "" && wanted[nameKey])
                score = 78
            else if (execKey !== "" && wanted[execKey])
                score = 72
            else if (classKey !== "" && wanted[root._stripCommonSuffixes(classKey)])
                score = 65

            if (score > bestScore) {
                bestScore = score
                best = entry
                if (score >= 100)
                    break
            }
        }
        return best
    }

    function findDesktopEntry(identifiers) {
        const ids = []
        if (Array.isArray(identifiers)) {
            for (let i = 0; i < identifiers.length; ++i)
                root._addUnique(ids, identifiers[i])
        } else {
            root._addUnique(ids, identifiers)
        }
        if (ids.length === 0)
            return null

        const cacheKey = ids.join("\u001f").toLowerCase()
        if (root._entryCache.hasOwnProperty(cacheKey))
            return root._entryCache[cacheKey]

        let fallbackEntry = null
        for (let i = 0; i < ids.length; ++i) {
            const variants = root._appIdVariants(ids[i])
            for (let j = 0; j < variants.length; ++j) {
                const v = variants[j]
                let entry = null
                try { entry = DesktopEntries.byId(v) } catch (e1) {}
                if (!entry) {
                    try { entry = DesktopEntries.heuristicLookup(v) } catch (e2) {}
                }
                if (!entry)
                    continue
                if (root._cleanStr(entry.icon) !== "") {
                    root._entryCache[cacheKey] = entry
                    return entry
                }
                if (!fallbackEntry)
                    fallbackEntry = entry
            }
        }
        const resolved = fallbackEntry || root._scanDesktopEntries(ids)
        root._entryCache[cacheKey] = resolved
        return resolved
    }

    function resolveIconSource(iconName, fallbackIds) {
        const raw = root._cleanStr(iconName)
        const fbs = Array.isArray(fallbackIds) ? fallbackIds : (fallbackIds ? [fallbackIds] : [])
        const cacheKey = (raw + "|" + fbs.join("|")).toLowerCase()
        if (root._iconCache.hasOwnProperty(cacheKey))
            return root._iconCache[cacheKey]

        const tryNames = []
        if (raw !== "") {
            if (raw.indexOf("file://") === 0) {
                let local = raw.slice(7)
                try { local = decodeURIComponent(local) } catch (e) {}
                if (local !== "") {
                    const fp = Quickshell.iconPath(local, true)
                    if (fp) {
                        root._iconCache[cacheKey] = fp
                        return fp
                    }
                }
            } else if (raw.charAt(0) === "/") {
                const ap = Quickshell.iconPath(raw, true)
                if (ap) {
                    root._iconCache[cacheKey] = ap
                    return ap
                }
            } else {
                const variants = root._appIdVariants(raw)
                for (let v = 0; v < variants.length; ++v)
                    root._addUnique(tryNames, variants[v])
            }
        }

        for (let f = 0; f < fbs.length; ++f) {
            const variants = root._appIdVariants(fbs[f])
            for (let v = 0; v < variants.length; ++v)
                root._addUnique(tryNames, variants[v])
        }

        for (let i = 0; i < tryNames.length; ++i) {
            let p = ""
            try { p = Quickshell.iconPath(tryNames[i], true) } catch (e) { p = "" }
            if (p) {
                root._iconCache[cacheKey] = p
                return p
            }
        }

        root._iconCache[cacheKey] = ""
        return ""
    }

    function _canonicalAppKey(entry, rawId, initialClass) {
        if (entry && root._cleanStr(entry.id) !== "")
            return root._normalizeId(entry.id)
        const base = root._cleanStr(rawId) || root._cleanStr(initialClass)
        const norm = root._normalizeId(base)
        const stripped = root._stripCommonSuffixes(norm)
        return stripped !== "" ? stripped : norm
    }

    function _prettifyAppName(rawId, fallbackTitle) {
        const clean = root._stripDesktopSuffix(rawId)
        if (clean !== "") {
            const tail = root._reverseDnsTail(clean) || clean
            return tail.charAt(0).toUpperCase() + tail.slice(1)
        }
        const t = root._cleanStr(fallbackTitle)
        return t !== "" ? t : I18n.t("dock.unknown_app")
    }

    function describeApp(appId) {
        const _rev = root._desktopRev
        const cleanId = root._stripDesktopSuffix(appId)
        const entry = root.findDesktopEntry([cleanId])
        const name = (entry && root._cleanStr(entry.name) !== "")
            ? root._cleanStr(entry.name)
            : root._prettifyAppName(cleanId, "")
        const iconName = entry ? root._cleanStr(entry.icon) : ""
        const iconSource = root.resolveIconSource(iconName, [
            entry ? entry.id : "",
            entry ? entry.startupClass : "",
            cleanId
        ])
        return {
            appId: entry && root._cleanStr(entry.id) !== "" ? root._stripDesktopSuffix(entry.id) : cleanId,
            rawAppId: cleanId,
            canonicalKey: root._canonicalAppKey(entry, cleanId, ""),
            name: name,
            iconName: iconName,
            iconSource: iconSource,
            entry: entry
        }
    }

    // ========================================================================
    // Автозаповнення pinnedApps при першому запуску (універсальні категорії)
    // ========================================================================
    function _pickFirstInstalled(candidates, categoryFallbacks, alreadySeen) {
        for (let i = 0; i < candidates.length; ++i) {
            let entry = null
            try { entry = DesktopEntries.byId(candidates[i]) } catch (e1) {}
            if (!entry) {
                try { entry = DesktopEntries.heuristicLookup(candidates[i]) } catch (e2) {}
            }
            if (!entry || entry.noDisplay)
                continue
            const id = root._stripDesktopSuffix(entry.id)
            if (id === "" || id.indexOf("/") !== -1 || id.indexOf("\\") !== -1)
                continue
            const key = root._normalizeId(id)
            if (alreadySeen[key])
                continue
            alreadySeen[key] = true
            return id
        }

        if (categoryFallbacks && categoryFallbacks.length > 0) {
            const apps = root._desktopApps()
            for (let a = 0; a < apps.length; ++a) {
                const entry = apps[a]
                if (!entry || entry.noDisplay)
                    continue
                let cats = []
                try { cats = entry.categories || [] } catch (e3) { cats = [] }
                let matched = false
                for (let c = 0; c < categoryFallbacks.length; ++c) {
                    if (cats.indexOf(categoryFallbacks[c]) !== -1) {
                        matched = true
                        break
                    }
                }
                if (!matched)
                    continue
                const id = root._stripDesktopSuffix(entry.id)
                if (id === "" || id.indexOf("/") !== -1 || id.indexOf("\\") !== -1)
                    continue
                const key = root._normalizeId(id)
                if (alreadySeen[key])
                    continue
                alreadySeen[key] = true
                return id
            }
        }
        return ""
    }

    function _maybeSeedDefaultPins() {
        if (!Config.dockEnabled)
            return
        if (Config.dockPinnedInitialized)
            return
        const existing = Config.dockPinnedApps || []
        if (existing.length > 0) {
            Config.setProp("Dock.pinnedInitialized", true)
            return
        }
        const apps = root._desktopApps()
        if (!apps || apps.length === 0)
            return

        const seen = ({})
        const seeded = []
        const groups = [
            {
                candidates: [
                    "kitty", "foot", "alacritty", "org.wezfurlong.wezterm", "wezterm",
                    "com.mitchellh.ghostty", "ghostty", "org.kde.konsole", "konsole",
                    "org.gnome.Terminal", "gnome-terminal", "xfce4-terminal", "xterm"
                ],
                categories: ["TerminalEmulator"]
            },
            {
                candidates: [
                    "zen", "zen-browser", "app.zen_browser.zen",
                    "firefox", "org.mozilla.firefox", "firefox-developer-edition",
                    "chromium", "org.chromium.Chromium", "google-chrome",
                    "brave-browser", "vivaldi-stable", "librewolf", "floorp"
                ],
                categories: ["WebBrowser"]
            },
            {
                candidates: [
                    "org.kde.dolphin", "dolphin", "thunar", "org.gnome.Nautilus",
                    "nautilus", "nemo", "pcmanfm", "pcmanfm-qt", "caja"
                ],
                categories: ["FileManager"]
            },
            {
                candidates: [
                    "code", "code-oss", "codium", "vscodium", "cursor",
                    "antigravity", "dev.zed.Zed", "zed", "org.kde.kate",
                    "kate", "sublime_text", "neovide", "org.gnome.TextEditor", "mousepad"
                ],
                categories: ["IDE", "TextEditor"]
            }
        ]

        for (let g = 0; g < groups.length; ++g) {
            const picked = root._pickFirstInstalled(groups[g].candidates, groups[g].categories, seen)
            if (picked !== "")
                seeded.push(picked)
        }

        if (seeded.length > 0) {
            root._seedingAttempted = true
            Config.setDockPinnedApps(seeded)
        } else if (!root._seedingAttempted) {
            root._seedingAttempted = true
            Config.setProp("Dock.pinnedInitialized", true)
        }
    }

    // ========================================================================
    // Каталог встановлених .desktop-програм для вибору в DockPage.qml
    // ========================================================================
    function searchInstalledApps(query) {
        const _rev = root._desktopRev
        if (root._catalogCache === null) {
            const apps = root._desktopApps()
            const built = []
            const seen = ({})
            for (let i = 0; i < apps.length; ++i) {
                const e = apps[i]
                if (!e || e.noDisplay)
                    continue
                const id = root._stripDesktopSuffix(e.id)
                if (id === "" || id.indexOf("/") !== -1 || id.indexOf("\\") !== -1)
                    continue
                const low = id.toLowerCase()
                if (seen[low])
                    continue
                seen[low] = true
                const nm = root._cleanStr(e.name) || root._prettifyAppName(id, "")
                const ic = root._cleanStr(e.icon)
                built.push({
                    appId: id,
                    canonicalKey: root._normalizeId(id),
                    name: nm,
                    genericName: root._cleanStr(e.genericName),
                    comment: root._cleanStr(e.comment),
                    iconName: ic,
                    iconSource: root.resolveIconSource(ic, [id, root._cleanStr(e.startupClass)])
                })
            }
            built.sort(function(a, b) { return a.name.localeCompare(b.name) })
            root._catalogCache = built
        }

        const pinnedSet = ({})
        const pins = Config.dockPinnedApps || []
        for (let p = 0; p < pins.length; ++p) {
            const desc = root.describeApp(pins[p])
            pinnedSet[desc.canonicalKey] = true
            pinnedSet[root._normalizeId(pins[p])] = true
        }

        const needle = root._cleanStr(query).toLowerCase()
        const out = []
        for (let i = 0; i < root._catalogCache.length; ++i) {
            const item = root._catalogCache[i]
            if (needle !== "") {
                const hay = (item.name + " " + item.appId + " " + item.genericName + " " + item.comment).toLowerCase()
                if (hay.indexOf(needle) === -1)
                    continue
            }
            out.push({
                appId: item.appId,
                name: item.name,
                genericName: item.genericName,
                iconName: item.iconName,
                iconSource: item.iconSource,
                alreadyPinned: !!pinnedSet[item.canonicalKey]
            })
            if (out.length >= 60)
                break
        }
        return out
    }

    // ========================================================================
    // Побудова об'єднаної моделі елементів доку
    // ========================================================================
    function rebuild() {
        if (!Config.dockEnabled)
            return

        const activeAddr = (CompositorService.activeWindow && CompositorService.activeWindow.address)
            ? String(CompositorService.activeWindow.address) : ""

        const byKey = ({})
        const pinnedOrder = []
        const runningOrder = []

        // 1. Закріплені програми (зберігаємо порядок користувача)
        const pins = Config.dockPinnedApps || []
        for (let i = 0; i < pins.length; ++i) {
            const rawPin = root._stripDesktopSuffix(pins[i])
            if (rawPin === "")
                continue
            const desc = root.describeApp(rawPin)
            const key = desc.canonicalKey || root._normalizeId(rawPin)
            if (!key || byKey[key])
                continue
            const item = {
                appId: desc.appId || rawPin,
                pinnedId: rawPin,
                canonicalKey: key,
                name: desc.name,
                iconName: desc.iconName,
                iconSource: desc.iconSource,
                pinned: true,
                pinnedIndex: i,
                windows: [],
                windowCount: 0,
                isActive: false
            }
            byKey[key] = item
            pinnedOrder.push(item)
        }

        // 2. Відкриті вікна з CompositorService.clients (без special:* кишень та невідображених)
        const rawClients = Array.isArray(CompositorService.clients) ? CompositorService.clients : []
        let totalWins = 0
        for (let c = 0; c < rawClients.length; ++c) {
            const cl = rawClients[c]
            if (!cl || cl.mapped === false)
                continue
            const addr = root._cleanStr(cl.address)
            if (addr === "" || addr === "0x0")
                continue
            const wsName = (cl.workspace && cl.workspace.name !== undefined)
                ? String(cl.workspace.name) : ""
            if (wsName.indexOf("special:") === 0)
                continue

            const cls = root._cleanStr(cl["class"])
            const initCls = root._cleanStr(cl.initialClass)
            if (cls === "" && initCls === "")
                continue

            const entry = root.findDesktopEntry([cls, initCls])
            const key = root._canonicalAppKey(entry, cls, initCls)
            if (!key)
                continue

            const winObj = {
                address: addr,
                title: root._cleanStr(cl.title || cl.initialTitle || cls || initCls),
                className: cls || initCls,
                workspaceId: cl.workspace && cl.workspace.id !== undefined ? Number(cl.workspace.id) : 0,
                workspaceName: wsName,
                monitorId: cl.monitor !== undefined ? Number(cl.monitor) : -1,
                focusHistoryID: cl.focusHistoryID !== undefined ? Number(cl.focusHistoryID) : 999999
            }

            let bucket = byKey[key]
            if (!bucket) {
                const resolvedId = (entry && root._cleanStr(entry.id) !== "")
                    ? root._stripDesktopSuffix(entry.id)
                    : (cls || initCls)
                const resolvedName = (entry && root._cleanStr(entry.name) !== "")
                    ? root._cleanStr(entry.name)
                    : root._prettifyAppName(cls || initCls, winObj.title)
                const iconName = entry ? root._cleanStr(entry.icon) : ""
                const iconSource = root.resolveIconSource(iconName, [
                    entry ? entry.id : "",
                    entry ? entry.startupClass : "",
                    cls,
                    initCls
                ])
                bucket = {
                    appId: resolvedId,
                    pinnedId: "",
                    canonicalKey: key,
                    name: resolvedName,
                    iconName: iconName,
                    iconSource: iconSource,
                    pinned: false,
                    pinnedIndex: -1,
                    windows: [],
                    windowCount: 0,
                    isActive: false
                }
                byKey[key] = bucket
                runningOrder.push(bucket)
            }

            bucket.windows.push(winObj)
            bucket.windowCount = bucket.windows.length
            if (activeAddr !== "" && addr === activeAddr)
                bucket.isActive = true
            totalWins++
        }

        // Стабільне сортування вікон усередині кожного додатку (для циклічного перемикання)
        const allItems = pinnedOrder.concat(Config.dockShowRunningApps ? runningOrder : [])
        for (let k = 0; k < allItems.length; ++k) {
            if (allItems[k].windows.length > 1) {
                allItems[k].windows.sort(function(a, b) {
                    return a.address.localeCompare(b.address)
                })
            }
        }

        root.pinnedItems = pinnedOrder
        root.runningOnlyItems = Config.dockShowRunningApps ? runningOrder : []
        root.items = allItems
        root.totalWindowCount = totalWins
        const dodgeInfo = root._evaluateDodgeForScreen(root._defaultDodgeScreen(), 0, 0)
        root.activeWsClients = dodgeInfo.activeWsClients
        root.shouldDodge = dodgeInfo.shouldDodge
        root.revision++
    }

    // ========================================================================
    // Обчислення розумного приховування (mode === "dodge")
    // ========================================================================
    function _defaultDodgeScreen() {
        const screens = Quickshell.screens || []
        if (screens.length === 0)
            return null
        if (Config.dockMonitorMode === "primary") {
            const primName = Config.monitorsMultiMonitorMode ? String(Config.monitorsPrimary || "") : ""
            if (primName !== "") {
                for (let i = 0; i < screens.length; ++i) {
                    if (screens[i] && screens[i].name === primName)
                        return screens[i]
                }
            }
            if (PanelController.panelScreen)
                return PanelController.panelScreen
        } else {
            const focusedName = CompositorService.focusedMonitorName
            if (focusedName !== "") {
                for (let i = 0; i < screens.length; ++i) {
                    if (screens[i] && screens[i].name === focusedName)
                        return screens[i]
                }
            }
            if (PanelController.panelScreen)
                return PanelController.panelScreen
        }
        return screens[0]
    }

    function _screenNameOf(screenOrName) {
        if (!screenOrName)
            return ""
        if (typeof screenOrName === "string")
            return screenOrName
        return String(screenOrName.name || "")
    }

    function _hyprMonitorForScreen(screenOrName) {
        const targetName = root._screenNameOf(screenOrName)
        const mons = Array.isArray(CompositorService.monitors) ? CompositorService.monitors : []
        if (targetName !== "") {
            for (let i = 0; i < mons.length; ++i) {
                if (mons[i] && String(mons[i].name || "") === targetName)
                    return mons[i]
            }
        }
        if (mons.length === 1)
            return mons[0]
        return null
    }

    function _liveActiveWorkspaceIdForScreen(screenName, mon) {
        // 1. Живий CompositorService.activeWorkspace, якщо належить цьому монітору (0ms затримки)
        const aw = CompositorService.activeWorkspace
        if (aw && aw.id !== undefined) {
            const awMon = String(aw.monitor || "")
            const awMonId = aw.monitorID !== undefined ? Number(aw.monitorID) : -1
            if ((screenName !== "" && awMon === screenName)
                    || (mon && mon.id !== undefined && awMonId >= 0 && Number(mon.id) === awMonId)
                    || (Array.isArray(CompositorService.monitors) && CompositorService.monitors.length <= 1)) {
                return Number(aw.id)
            }
        }
        // 2. Реактивний nativeMonitors (для нефокусних моніторів)
        const qMons = CompositorService.nativeMonitors && CompositorService.nativeMonitors.values
            ? CompositorService.nativeMonitors.values : []
        if (screenName !== "" && qMons.length > 0) {
            for (let i = 0; i < qMons.length; ++i) {
                const qm = qMons[i]
                if (qm && String(qm.name || "") === screenName
                        && qm.activeWorkspace && qm.activeWorkspace.id !== undefined) {
                    return Number(qm.activeWorkspace.id)
                }
            }
        }
        // 3. Патчений/свіжий CompositorService.monitors
        if (mon && mon.activeWorkspace && mon.activeWorkspace.id !== undefined)
            return Number(mon.activeWorkspace.id)
        if (aw && aw.id !== undefined)
            return Number(aw.id)
        return -1
    }

    function _evaluateDodgeForScreen(screenOrName, dockWidthPx, dockHeightPx) {
        // Явна прив'язка до всіх реактивних джерел CompositorService для миттєвого перерахунку
        const _rev = root.revision
        const clients = Array.isArray(CompositorService.clients) ? CompositorService.clients : []
        const _mons = CompositorService.monitors
        const _aw = CompositorService.activeWorkspace
        const _awin = CompositorService.activeWindow
        const _fs = CompositorService.fullscreen
        void _rev; void _mons; void _aw; void _awin; void _fs

        const screenName = root._screenNameOf(screenOrName)
        const screenObj = (screenOrName && typeof screenOrName === "object") ? screenOrName : null
        const mon = root._hyprMonitorForScreen(screenOrName)
        const monId = (mon && mon.id !== undefined) ? Number(mon.id) : -1
        const activeWsId = root._liveActiveWorkspaceIdForScreen(screenName, mon)

        const specialWs = (mon && mon.specialWorkspace) ? mon.specialWorkspace : null
        const specialWsName = (specialWs && specialWs.name) ? String(specialWs.name) : ""
        const specialWsId = (specialWs && specialWs.id !== undefined) ? Number(specialWs.id) : 0
        const hasOpenSpecial = specialWsName !== "" || specialWsId < 0

        // Логічний нижній край монітора з урахуванням scale та transform (90/270°)
        const monY = (mon && mon.y !== undefined)
            ? Number(mon.y)
            : Number(screenObj ? (screenObj.y || 0) : 0)
        let monLogicalH = 0
        if (mon && Number(mon.width || 0) > 0 && Number(mon.height || 0) > 0) {
            const sc = (mon.scale !== undefined && Number(mon.scale) > 0.1) ? Number(mon.scale) : 1.0
            const rotated = (Number(mon.transform || 0) % 2) === 1
            monLogicalH = Math.round((rotated ? Number(mon.width) : Number(mon.height)) / sc)
        } else if (screenObj && Number(screenObj.height || 0) > 0) {
            monLogicalH = Number(screenObj.height)
        }
        const monBottom = monY + monLogicalH

        const estDockH = (dockHeightPx && dockHeightPx > 0)
            ? Number(dockHeightPx)
            : (Config.dockIconSize + 18)
        const bottomGap = Config.dockStyle === "attached" ? 0 : Config.dockBottomMargin
        const bottomBarOffset = (PanelController.panelPosition === "bottom" && !PanelController.autoHideEnabled)
            ? (PanelController.panelThickness + Config.panelMarginTop)
            : 0
        const dockTotalHeight = estDockH + bottomGap + bottomBarOffset
        const floatThreshold = monLogicalH > 0 ? (monBottom - dockTotalHeight - 16) : -1

        const dodgeMode = Config.dockEnabled && Config.dockVisibilityMode === "dodge"
        let activeCount = 0
        let dodge = false

        if (dodgeMode && mon && mon.focused === true && CompositorService.fullscreen)
            dodge = true

        for (let i = 0; i < clients.length; ++i) {
            const c = clients[i]
            if (!c || c.mapped === false || c.hidden === true || !c.workspace)
                continue
            if (monId >= 0 && c.monitor !== undefined && Number(c.monitor) !== monId)
                continue

            const wsId = Number(c.workspace.id)
            const wsName = String(c.workspace.name || "")
            const isSpecial = wsName.indexOf("special:") === 0 || wsId < 0
            const onActiveNormal = !isSpecial && activeWsId >= 0 && wsId === activeWsId
            const onOpenSpecial = isSpecial && hasOpenSpecial
                && ((specialWsName !== "" && wsName === specialWsName)
                    || (specialWsId < 0 && wsId === specialWsId))

            if (!onActiveNormal && !onOpenSpecial)
                continue

            activeCount++
            if (!dodgeMode || dodge)
                continue

            // 1. Повноекранне вікно
            if (Boolean(c.fullscreen) || Number(c.fullscreen || 0) > 0 || Number(c.fullscreenClient || 0) > 0) {
                dodge = true
                continue
            }

            // 2. Будь-яке тайлове вікно займає робочий стіл (незалежно від gaps_out)
            if (!c.floating) {
                dodge = true
                continue
            }

            // 3. Плаваюче вікно: перевіряємо перетин нижнього краю із зоною доку
            // (лише якщо композитор надає геометрію вікон; інакше — спрощений режим
            // ховання за наявності тайлового чи повноекранного вікна).
            if (CompositorService.hasCapability("windowGeometry")
                    && floatThreshold >= 0
                    && Array.isArray(c.at) && Array.isArray(c.size)
                    && c.at.length >= 2 && c.size.length >= 2) {
                const wy = Number(c.at[1])
                const wh = Number(c.size[1])
                if (wh > 0 && (wy + wh) >= floatThreshold)
                    dodge = true
            }
        }

        return {
            shouldDodge: dodgeMode && dodge,
            activeWsClients: activeCount
        }
    }

    function shouldDodgeForScreen(screenOrName, dockWidthPx, dockHeightPx) {
        return root._evaluateDodgeForScreen(screenOrName, dockWidthPx, dockHeightPx).shouldDodge
    }

    // ========================================================================
    // Дії елементів доку
    // ========================================================================
    function activateOrLaunch(item) {
        if (!item)
            return false
        const wins = Array.isArray(item.windows) ? item.windows : []
        if (wins.length === 0)
            return root.launchNewInstance(item)

        if (wins.length === 1) {
            return CompositorService.focusWindow(wins[0].address, function() {
                CompositorService.scheduleClientsRefresh()
            })
        }

        // Кілька вікон: циклічно перемикаємо наступне вікно додатку
        const activeAddr = (CompositorService.activeWindow && CompositorService.activeWindow.address)
            ? String(CompositorService.activeWindow.address) : ""
        let curIdx = -1
        for (let i = 0; i < wins.length; ++i) {
            if (wins[i].address === activeAddr) {
                curIdx = i
                break
            }
        }
        let nextWin = null
        if (curIdx >= 0) {
            nextWin = wins[(curIdx + 1) % wins.length]
        } else {
            // Якщо додаток зараз не у фокусі — відкриваємо останнє активне його вікно
            nextWin = wins[0]
            for (let j = 1; j < wins.length; ++j) {
                if (wins[j].focusHistoryID < nextWin.focusHistoryID)
                    nextWin = wins[j]
            }
        }
        if (!nextWin || !nextWin.address)
            return false
        return CompositorService.focusWindow(nextWin.address, function() {
            CompositorService.scheduleClientsRefresh()
        })
    }

    function launchNewInstance(item) {
        if (!item)
            return false
        const entry = root.findDesktopEntry([item.appId, item.pinnedId, item.canonicalKey, item.name])
        if (entry) {
            try {
                entry.execute()
                return true
            } catch (e) {
                console.warn("DockService: DesktopEntry.execute failed:", e)
            }
        }
        const fallbackCmd = root._cleanStr(item.appId)
        if (fallbackCmd !== "" && fallbackCmd.indexOf("/") === -1 && fallbackCmd.indexOf(";") === -1) {
            return CompositorService.exec(fallbackCmd)
        }
        return false
    }

    function isPinned(appId) {
        const targetDesc = root.describeApp(appId)
        const targetKey = targetDesc.canonicalKey || root._normalizeId(appId)
        if (!targetKey)
            return false
        const pins = Config.dockPinnedApps || []
        for (let i = 0; i < pins.length; ++i) {
            const d = root.describeApp(pins[i])
            if (d.canonicalKey === targetKey || root._normalizeId(pins[i]) === targetKey)
                return true
        }
        return false
    }

    function togglePin(appIdOrItem) {
        const rawId = (appIdOrItem && typeof appIdOrItem === "object")
            ? (appIdOrItem.pinnedId || appIdOrItem.appId || "")
            : String(appIdOrItem || "")
        const clean = root._stripDesktopSuffix(rawId)
        if (clean === "")
            return false

        const targetDesc = root.describeApp(clean)
        const targetKey = targetDesc.canonicalKey || root._normalizeId(clean)
        const pins = (Config.dockPinnedApps || []).slice()
        let foundIdx = -1
        for (let i = 0; i < pins.length; ++i) {
            const d = root.describeApp(pins[i])
            if (d.canonicalKey === targetKey || root._normalizeId(pins[i]) === targetKey) {
                foundIdx = i
                break
            }
        }
        if (foundIdx >= 0) {
            pins.splice(foundIdx, 1)
            Config.setDockPinnedApps(pins)
            return false
        }
        const preferredId = targetDesc.appId || clean
        pins.push(preferredId)
        Config.setDockPinnedApps(pins)
        return true
    }

    function pinApp(appId) {
        if (root.isPinned(appId))
            return false
        return root.togglePin(appId)
    }

    function unpinAt(index) {
        const pins = (Config.dockPinnedApps || []).slice()
        if (index < 0 || index >= pins.length)
            return false
        pins.splice(index, 1)
        Config.setDockPinnedApps(pins)
        return true
    }

    function movePinned(fromIdx, toIdx) {
        const pins = (Config.dockPinnedApps || []).slice()
        if (fromIdx < 0 || fromIdx >= pins.length || toIdx < 0 || toIdx >= pins.length || fromIdx === toIdx)
            return false
        const moved = pins.splice(fromIdx, 1)[0]
        pins.splice(toIdx, 0, moved)
        Config.setDockPinnedApps(pins)
        return true
    }

    function stashAppToScratchpad(item) {
        if (!item || !Array.isArray(item.windows) || item.windows.length === 0)
            return false
        const cmds = []
        for (let i = 0; i < item.windows.length; ++i) {
            const addr = root._cleanStr(item.windows[i].address)
            if (addr !== "")
                cmds.push("dispatch movetoworkspacesilent special:stash,address:" + addr)
        }
        if (cmds.length === 0)
            return false
        return CompositorService.batch(cmds, function() {
            ScratchpadService.scheduleRefresh()
            CompositorService.scheduleClientsRefresh()
        })
    }

    function closeAppWindows(item) {
        if (!item || !Array.isArray(item.windows) || item.windows.length === 0)
            return false
        const cmds = []
        for (let i = 0; i < item.windows.length; ++i) {
            const addr = root._cleanStr(item.windows[i].address)
            if (addr !== "")
                cmds.push("dispatch closewindow address:" + addr)
        }
        if (cmds.length === 0)
            return false
        return CompositorService.batch(cmds, function() {
            CompositorService.scheduleClientsRefresh()
        })
    }

    Component.onCompleted: {
        root._syncWatchState()
    }
}
