import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

Item {
    id: root
    property bool iconsVisible: true
    property bool isVertical: false
    property int maxSlotWidth: 40
    property int windowsRevision: 0

    // ============================================================
    // ІКОНКИ ЗАСТОСУНКІВ
    // ============================================================
    // Єдиний механізм: Wayland appId / WM_CLASS -> нормалізація ->
    // desktop entry (Icon=) -> стандартний пошук через тему Quickshell.
    // Результати кешуються, щоб не робити повторних пошуків на кожному
    // оновленні верхньої панелі; жодних зовнішніх процесів не запускаємо.
    property int desktopEntriesRevision: 0
    property var _appIconCache: ({})

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            root._appIconCache = ({})
            root.desktopEntriesRevision++
        }
    }

    function _cleanString(value) {
        return String(value === undefined || value === null ? "" : value).trim()
    }

    function _stripDesktopSuffix(value) {
        var s = _cleanString(value)
        if (s.length > 8 && s.slice(-8).toLowerCase() === ".desktop")
            return s.slice(0, -8)
        return s
    }

    function _normalizeId(value) {
        var s = _stripDesktopSuffix(value).toLowerCase()
        s = s.replace(/[^a-z0-9]+/g, "-")
        return s.replace(/^-+|-+$/g, "")
    }

    function _stripCommonSuffixes(value) {
        var s = String(value || "")
        var prev = ""
        while (s !== prev) {
            prev = s
            s = s.replace(/-(desktop|bin|stable|beta|nightly|dev|developer|git|native|wayland|browser|client|esr|appimage)$/i, "")
        }
        return s
    }

    function _addUnique(list, value) {
        var s = _cleanString(value)
        if (s === "")
            return
        for (var i = 0; i < list.length; ++i) {
            if (list[i] === s)
                return
        }
        list.push(s)
    }

    function _isGenericTail(token) {
        return ["app", "application", "bin", "browser", "client", "desktop",
                "launcher", "native", "stable", "wayland"].indexOf(
                    String(token || "").toLowerCase()) !== -1
    }

    function _reverseDnsTail(value) {
        var clean = _stripDesktopSuffix(value).toLowerCase()
        if (clean.indexOf(".") === -1)
            return ""
        var parts = clean.split(".")
        for (var i = parts.length - 1; i >= 0; --i) {
            var part = parts[i].replace(/_/g, "-")
            if (part.length >= 2 && !_isGenericTail(part))
                return part
        }
        return ""
    }

    function _appIdVariants(value) {
        var out = []
        var raw = _cleanString(value)
        if (raw === "")
            return out

        var noExt = _stripDesktopSuffix(raw)
        var lower = raw.toLowerCase()
        var lowerNoExt = noExt.toLowerCase()
        var normalized = _normalizeId(raw)
        var normalizedNoExt = _normalizeId(noExt)

        _addUnique(out, raw)
        _addUnique(out, noExt)
        _addUnique(out, lower)
        _addUnique(out, lowerNoExt)
        _addUnique(out, normalized)
        _addUnique(out, normalizedNoExt)
        _addUnique(out, _stripCommonSuffixes(normalizedNoExt))
        _addUnique(out, _stripCommonSuffixes(lowerNoExt))

        // Reverse-DNS ідентифікатори: org.example.App -> app.
        var tail = _reverseDnsTail(raw)
        if (tail !== "") {
            _addUnique(out, tail)
            _addUnique(out, _normalizeId(tail))
            _addUnique(out, _stripCommonSuffixes(_normalizeId(tail)))
        }
        return out
    }

    function _toplevelIdentifiers(toplevel) {
        var out = []
        if (!toplevel)
            return out
        try {
            if (toplevel.wayland && toplevel.wayland.appId !== undefined)
                _addUnique(out, toplevel.wayland.appId)
        } catch (e1) {}
        try {
            if (toplevel.appId !== undefined)
                _addUnique(out, toplevel.appId)
        } catch (e2) {}
        try {
            var ipc = toplevel.lastIpcObject
            if (ipc) {
                _addUnique(out, ipc["class"])
                _addUnique(out, ipc.initialClass)
            }
        } catch (e3) {}
        return out
    }

    function _iconNameVariants(value) {
        var out = []
        var raw = _cleanString(value)
        if (raw === "")
            return out
        _addUnique(out, raw)
        _addUnique(out, raw.toLowerCase())

        var noExt = raw
        var dot = noExt.lastIndexOf(".")
        if (dot > 0 && dot > noExt.lastIndexOf("/")) {
            var ext = noExt.slice(dot + 1).toLowerCase()
            if (ext === "png" || ext === "svg" || ext === "svgz"
                    || ext === "xpm" || ext === "ico") {
                noExt = noExt.slice(0, dot)
                _addUnique(out, noExt)
                _addUnique(out, noExt.toLowerCase())
            }
        }

        var normalized = _normalizeId(noExt)
        _addUnique(out, normalized)
        _addUnique(out, _stripCommonSuffixes(normalized))
        _addUnique(out, _stripCommonSuffixes(noExt))
        _addUnique(out, _stripCommonSuffixes(noExt.toLowerCase()))

        var tail = _reverseDnsTail(noExt)
        if (tail !== "") {
            _addUnique(out, tail)
            _addUnique(out, _normalizeId(tail))
            _addUnique(out, _stripCommonSuffixes(_normalizeId(tail)))
        }
        return out
    }

    function _resolveIconName(value) {
        var raw = _cleanString(value)
        if (raw === "")
            return ""

        if (raw.indexOf("file://") === 0) {
            var local = raw.slice(7)
            try { local = decodeURIComponent(local) } catch (e) {}
            if (local !== "") {
                var filePath = Quickshell.iconPath(local, true)
                if (filePath)
                    return filePath
            }
            return ""
        }
        if (raw.charAt(0) === "/") {
            var absPath = Quickshell.iconPath(raw, true)
            return absPath || ""
        }

        var variants = _iconNameVariants(raw)
        for (var i = 0; i < variants.length; ++i) {
            var path = Quickshell.iconPath(variants[i], true)
            if (path)
                return path
        }
        return ""
    }

    function _scanDesktopEntries(identifiers) {
        var apps = null
        try {
            apps = DesktopEntries.applications ? DesktopEntries.applications.values : null
        } catch (e1) {
            apps = null
        }
        if (!apps || apps.length === 0)
            return null

        var wanted = ({})
        for (var i = 0; i < identifiers.length; ++i) {
            var variants = _appIdVariants(identifiers[i])
            for (var j = 0; j < variants.length; ++j) {
                var key = _normalizeId(variants[j])
                if (key !== "") {
                    wanted[key] = true
                    var base = _stripCommonSuffixes(key)
                    if (base !== "")
                        wanted[base] = true
                }
            }
        }

        var best = null
        var bestScore = 0
        for (var a = 0; a < apps.length; ++a) {
            var entry = apps[a]
            if (!entry)
                continue
            var idKey = _normalizeId(entry.id)
            var classKey = _normalizeId(entry.startupClass)
            var nameKey = _normalizeId(entry.name)
            var execKey = ""
            try {
                if (entry.command && entry.command.length > 0) {
                    var exe = String(entry.command[0] || "")
                    var slash = exe.lastIndexOf("/")
                    if (slash !== -1)
                        exe = exe.slice(slash + 1)
                    execKey = _stripCommonSuffixes(_normalizeId(exe))
                }
            } catch (e2) {}

            var score = 0
            if (idKey !== "" && wanted[idKey])
                score = 100
            else if (classKey !== "" && wanted[classKey])
                score = 90
            else if (nameKey !== "" && wanted[nameKey])
                score = 80
            else if (idKey !== "" && wanted[_stripCommonSuffixes(idKey)])
                score = 75
            else if (execKey !== "" && wanted[execKey])
                score = 70
            else if (classKey !== "" && wanted[_stripCommonSuffixes(classKey)])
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

    function _findDesktopEntry(identifiers) {
        var fallbackEntry = null
        for (var i = 0; i < identifiers.length; ++i) {
            var variants = _appIdVariants(identifiers[i])
            for (var j = 0; j < variants.length; ++j) {
                var v = variants[j]
                var entry = null
                try { entry = DesktopEntries.byId(v) } catch (e1) {}
                if (!entry) {
                    try { entry = DesktopEntries.heuristicLookup(v) } catch (e2) {}
                }
                if (!entry)
                    continue
                if (_cleanString(entry.icon) !== "")
                    return entry
                if (!fallbackEntry)
                    fallbackEntry = entry
            }
        }
        if (fallbackEntry)
            return fallbackEntry
        return _scanDesktopEntries(identifiers)
    }

    function _entryBestIcon(entry) {
        if (!entry)
            return ""
        var iconSource = _resolveIconName(entry.icon)
        if (iconSource !== "")
            return iconSource

        var candidates = []
        _addUnique(candidates, entry.id)
        _addUnique(candidates, entry.startupClass)
        _addUnique(candidates, entry.name)
        for (var i = 0; i < candidates.length; ++i) {
            var source = _resolveIconName(candidates[i])
            if (source !== "")
                return source
        }
        return ""
    }

    function _resolveNeutralSystemIcon(cache) {
        if (cache && cache.hasOwnProperty("__neutral__"))
            return cache["__neutral__"]
        var names = ["application-x-executable", "application-default-icon",
                     "application", "system-run", "applications-other"]
        var source = ""
        for (var i = 0; i < names.length; ++i) {
            var path = Quickshell.iconPath(names[i], true)
            if (path) {
                source = path
                break
            }
        }
        if (cache)
            cache["__neutral__"] = source
        return source
    }

    function _resolveAppIconByIdentifiers(identifiers) {
        var ids = []
        if (identifiers !== undefined && identifiers !== null) {
            if (typeof identifiers === "object" && identifiers.length !== undefined) {
                for (var i = 0; i < identifiers.length; ++i)
                    _addUnique(ids, identifiers[i])
            } else {
                _addUnique(ids, identifiers)
            }
        }

        var cache = root._appIconCache ? root._appIconCache : ({})
        var cacheKey = ids.join("|")
        if (cache.hasOwnProperty(cacheKey))
            return cache[cacheKey]

        var source = ""
        var entry = _findDesktopEntry(ids)
        if (entry)
            source = _entryBestIcon(entry)

        if (source === "") {
            for (var j = 0; j < ids.length && source === ""; ++j)
                source = _resolveIconName(ids[j])
        }
        if (source === "")
            source = _resolveNeutralSystemIcon(cache)

        cache[cacheKey] = source
        return source
    }

    function resolveToplevelIcon(toplevel) {
        return _resolveAppIconByIdentifiers(_toplevelIdentifiers(toplevel))
    }

    function resolveAppIcon(appId, wmClass) {
        var ids = []
        if (appId !== undefined && appId !== null) {
            if (typeof appId === "object" && appId.length !== undefined) {
                for (var i = 0; i < appId.length; ++i)
                    _addUnique(ids, appId[i])
            } else {
                _addUnique(ids, appId)
            }
        }
        _addUnique(ids, wmClass)
        return _resolveAppIconByIdentifiers(ids)
    }

    // Стиль індикатора з Config.Panel.workspaceStyle. Невідоме/відсутнє
    // значення (старі settings.json) безпечно трактується як Smart.
    readonly property string workspaceStyle: {
        var s = String(Config.panelWorkspaceStyle || "")
        return ["smart", "dots", "segments", "blocks", "bars"].indexOf(s) >= 0
            ? s : "smart"
    }

    readonly property int workspaceSpacing: {
        switch (workspaceStyle) {
            case "dots":     return 5
            case "segments": return 6
            case "blocks":   return 5
            case "bars":     return 6
            default:         return 7
        }
    }

    // Унікальний ключ ідентичності столу (C-02/C-03). Звичайні столи мають
    // числовий id, а special/іменовані у Quickshell 0.3.2 / Hyprland 0.57+
    // отримують id = -1 — тому .id як ідентичність не використовуємо:
    //   id >= 0 → String(id); інакше реальна назва столу (запасна варіанта —
    // його унікальна адреса). Два різні столи ніколи не отримають однакові
    // ключі, а "-1" ніколи не стає ни ключем чи текстом на екрані. Той сама
    // функція є в WorkspaceOverview.qml та WorkspaceOverviewWidget.qml —
    // тримати синхронними.
    function workspaceKey(ws) {
        if (!ws)
            return "unknown"
        var raw = (ws.id !== undefined && ws.id !== null) ? ws.id : NaN
        var rawId = Number(raw)
        if (!isNaN(rawId) && rawId >= 0)
            return String(rawId)
        var n = String(ws.name !== undefined ? ws.name : "")
        if (n !== "")
            return n
        var a = String(ws.address !== undefined ? ws.address : "")
        return a !== "" ? a : "unknown"
    }

    implicitWidth: root.isVertical
        ? (layoutLoader.item ? layoutLoader.item.implicitWidth : 0)
        : ((layoutLoader.item ? layoutLoader.item.implicitWidth : 0) + 20)
    implicitHeight: root.isVertical
        ? ((layoutLoader.item ? layoutLoader.item.implicitHeight : 0) + 4)
        : ((layoutLoader.item ? layoutLoader.item.implicitHeight : 0) + 16)

    // Версія списку вікон — оновлюється при IPC-подіях
    Timer {
        id: hyprRefreshDebounce
        interval: 60
        repeat: false
        onTriggered: {
            CompositorService.refreshNativeToplevels();
            CompositorService.refreshNativeWorkspaces();
            root.windowsRevision++;
        }
    }

    Connections {
        target: CompositorService

        function onClientsUpdated() { hyprRefreshDebounce.restart(); }
        function onWorkspacesUpdated() { hyprRefreshDebounce.restart(); }
        function onActiveWindowUpdated() { hyprRefreshDebounce.restart(); }
    }

    // Separate RowLayout / ColumnLayout avoids Qt6 GridLayout stale implicitWidth
    // when toggling horizontal <-> vertical bar orientation dynamically.
    Loader {
        id: layoutLoader
        anchors.fill: parent
        anchors.leftMargin: root.isVertical ? 0 : 10
        anchors.topMargin: root.isVertical ? 2 : 8
        anchors.rightMargin: root.isVertical ? 0 : 10
        anchors.bottomMargin: root.isVertical ? 2 : 8
        sourceComponent: root.isVertical ? verticalWsLayoutComp : horizontalWsLayoutComp
    }

    Component {
        id: horizontalWsLayoutComp
        RowLayout {
            spacing: root.workspaceSpacing
            Repeater {
                model: CompositorService.nativeWorkspaces || CompositorService.workspaces
                delegate: wsDelegateComp
            }
        }
    }

    Component {
        id: verticalWsLayoutComp
        ColumnLayout {
            spacing: 4
            Repeater {
                model: CompositorService.nativeWorkspaces || CompositorService.workspaces
                delegate: wsDelegateComp
            }
        }
    }

    Component {
        id: wsDelegateComp

        Rectangle {
            id: wsRect

                required property var modelData

                readonly property string style: root.workspaceStyle
                readonly property bool isOccupied: workspaceWindows.length > 0
                readonly property color occupiedColor: mouseArea.containsMouse
                    ? Theme.text : Theme.textSub
                readonly property color idleColor: mouseArea.containsMouse
                    ? Theme.glassBorderHover : Theme.glassBorder

                property var workspaceWindows: {
                    root.windowsRevision;

                    // C-03: фільтрація за тим самим ключем ідентичності, що й
                    // в іншому місцях. Порівняння лише .id зводить усі
                    // special/іменовані столи (id=-1) в одну купу та змішує їхні вікна.
                    var myKey = root.workspaceKey(modelData);
                    var vals = (CompositorService.nativeToplevels && CompositorService.nativeToplevels.values)
                        ? CompositorService.nativeToplevels.values : [];
                    return vals.filter(
                        w => w.workspace
                            && root.workspaceKey(w.workspace) === myKey
                    );
                }

                // C-02/C-03: визначення активного за ключем ідентичності. При
                // порівнянні .id усі special/іменовані столи (id=-1) одночасно
                // виглядають сфокусованими.
                property bool isFocused:
                    CompositorService.focusedWorkspaceObj
                    && root.workspaceKey(CompositorService.focusedWorkspaceObj)
                        === root.workspaceKey(modelData)

                readonly property int vBtnSize: Math.max(28, Math.min(34, root.maxSlotWidth))
                readonly property string primaryIconSource: {
                    if (!root.isVertical || !root.iconsVisible || workspaceWindows.length === 0)
                        return ""
                    root.windowsRevision
                    root.desktopEntriesRevision
                    return root.resolveToplevelIcon(workspaceWindows[0])
                }

                Layout.alignment: root.isVertical ? Qt.AlignHCenter : Qt.AlignVCenter

                implicitWidth: {
                    if (root.isVertical) {
                        if (style === "dots")     return 16
                        if (style === "segments") return 14
                        if (style === "blocks")   return 15
                        if (style === "bars")     return 22
                        return vBtnSize
                    }
                    if (style === "dots")     return 16
                    if (style === "segments") return isFocused ? 26 : (isOccupied ? 20 : 16)
                    if (style === "blocks")   return 15
                    if (style === "bars")     return 12
                    return smartRow.implicitWidth + (isFocused ? 26 : 18)
                }

                implicitHeight: {
                    if (root.isVertical) {
                        if (style === "dots")     return 16
                        if (style === "segments") return isFocused ? 26 : (isOccupied ? 20 : 16)
                        if (style === "blocks")   return 15
                        if (style === "bars")     return 12
                        return (isOccupied && root.iconsVisible) ? Math.min(38, vBtnSize + 4) : Math.min(32, vBtnSize)
                    }
                    return 32
                }
                radius: style === "smart" ? Math.min(Theme.radiusMd, Math.min(width, height) / 2) : 0
                clip: style === "smart"

                // Smart: матове скло для неактивних, акцент для активного.
                // Інші стилі малюють лише компактний індикатор.
                color: style !== "smart"
                    ? "transparent"
                    : (isFocused
                        ? Theme.accent
                        : (isOccupied
                            ? (mouseArea.containsMouse ? Theme.glassCardActive : Theme.glassCard)
                            : (mouseArea.containsMouse ? Theme.glassBgHover : "transparent")))

                border.color: style !== "smart"
                    ? "transparent"
                    : (isFocused
                        ? Theme.accentHover
                        : (isOccupied
                            ? (mouseArea.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
                            : (mouseArea.containsMouse ? Theme.glassBorderHover : "transparent")))
                border.width: style === "smart" ? 1 : 0

                scale: mouseArea.pressed ? 0.93 : (mouseArea.containsMouse ? 1.04 : 1.0)

                Behavior on implicitWidth {
                    NumberAnimation {
                        duration: Theme.animNormal
                        easing.type: Theme.easingSpring
                        easing.overshoot: Theme.easingOvershoot
                    }
                }

                Behavior on scale {
                    NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring; easing.overshoot: 1.1 }
                }

                Behavior on color {
                    ColorAnimation { duration: Theme.animFast }
                }

                Behavior on border.color {
                    ColorAnimation { duration: Theme.animFast }
                }

                // ---------- Smart Workspaces (Horizontal) ----------
                RowLayout {
                    id: smartRow

                    visible: wsRect.style === "smart" && !root.isVertical
                    anchors.centerIn: parent
                    spacing: 7

                    Text {
                        // C-02: показуємо ідентичність столу (ключ): у звичайних —
                        // номер, в іменованих/special — назву. "-1" ніколи не
                        // з'являється на екрані.
                        text: root.workspaceKey(wsRect.modelData)
                        color: wsRect.isFocused
                            ? Theme.textDark
                            : Theme.text

                        font.family: Theme.fontMono
                        font.pixelSize: 13
                        font.bold: true

                        verticalAlignment: Text.AlignVCenter

                        Behavior on color {
                            ColorAnimation { duration: Theme.animFast }
                        }
                    }

                    Repeater {
                        model: root.isVertical ? [] : wsRect.workspaceWindows

                        delegate: Item {
                            id: appIcon

                            required property var modelData

                            readonly property string iconSource: {
                                root.windowsRevision
                                root.desktopEntriesRevision
                                return root.resolveToplevelIcon(modelData)
                            }
                            readonly property bool showFallback: root.iconsVisible
                                && (iconSource === "" || iconImage.status === Image.Error)

                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 22
                            Layout.minimumWidth: 22
                            Layout.maximumWidth: 22

                            // Super+X: скрывать только иконки; номера остаются
                            visible: root.iconsVisible

                            scale: 0.1
                            opacity: 0

                            Component.onCompleted: animIn.start()

                            Image {
                                id: iconImage
                                anchors.fill: parent
                                source: appIcon.iconSource
                                sourceSize.width: 24
                                sourceSize.height: 24
                                asynchronous: true
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                mipmap: true
                                cache: true
                                visible: source !== "" && status !== Image.Error
                            }

                            // Нейтральний fallback: не показуємо порожнє або
                            // зламане зображення, якщо іконку не знайдено.
                            Text {
                                anchors.centerIn: parent
                                visible: appIcon.showFallback
                                text: "󰀻"
                                color: wsRect.isFocused ? Theme.textDark : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 15
                            }

                            ParallelAnimation {
                                id: animIn

                                NumberAnimation {
                                    target: appIcon
                                    property: "scale"
                                    to: 1
                                    duration: 320
                                    easing.type: Theme.easingSpring
                                    easing.overshoot: 1.4
                                }

                                NumberAnimation {
                                    target: appIcon
                                    property: "opacity"
                                    to: 1
                                    duration: 220
                                }
                            }
                        }
                    }
                }

                // ---------- Smart Workspaces (Vertical compact button) ----------
                ColumnLayout {
                    id: smartCol
                    visible: wsRect.style === "smart" && root.isVertical
                    anchors.centerIn: parent
                    spacing: 1

                    Text {
                        text: root.workspaceKey(wsRect.modelData)
                        color: wsRect.isFocused ? Theme.textDark : Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.bold: true
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignHCenter
                        Layout.alignment: Qt.AlignHCenter
                        Layout.maximumWidth: wsRect.vBtnSize - 4

                        Behavior on color {
                            ColorAnimation { duration: Theme.animFast }
                        }
                    }

                    // Single compact mini icon or occupancy dot below workspace number
                    Item {
                        visible: wsRect.isOccupied
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: root.iconsVisible && wsRect.primaryIconSource !== "" ? 12 : 4
                        Layout.preferredHeight: root.iconsVisible && wsRect.primaryIconSource !== "" ? 12 : 4

                        Image {
                            id: miniIconImg
                            anchors.fill: parent
                            visible: root.iconsVisible && source !== "" && status !== Image.Error
                            source: wsRect.primaryIconSource
                            sourceSize.width: 16
                            sourceSize.height: 16
                            asynchronous: true
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                            cache: true
                        }

                        Rectangle {
                            anchors.centerIn: parent
                            visible: !miniIconImg.visible
                            width: 4
                            height: 4
                            radius: 2
                            color: wsRect.isFocused ? Theme.textDark : Theme.accent
                        }
                    }
                }

                // ---------- Minimal Dots ----------
                Rectangle {
                    visible: wsRect.style === "dots"
                    anchors.centerIn: parent
                    width: wsRect.isFocused ? 10 : (wsRect.isOccupied ? 7 : 6)
                    height: width
                    radius: width / 2
                    color: wsRect.isFocused
                        ? Theme.accent
                        : (wsRect.isOccupied ? wsRect.occupiedColor : wsRect.idleColor)
                    border.width: wsRect.isFocused ? 1 : 0
                    border.color: Theme.accentHover

                    Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on height { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                // ---------- Segments ----------
                Rectangle {
                    visible: wsRect.style === "segments"
                    anchors.centerIn: parent
                    width: root.isVertical
                        ? (wsRect.isFocused ? 7 : 5)
                        : (wsRect.isFocused ? 22 : (wsRect.isOccupied ? 16 : 12))
                    height: root.isVertical
                        ? (wsRect.isFocused ? 22 : (wsRect.isOccupied ? 16 : 12))
                        : (wsRect.isFocused ? 7 : 5)
                    radius: Math.min(width, height) / 2
                    color: wsRect.isFocused
                        ? Theme.accent
                        : (wsRect.isOccupied ? wsRect.occupiedColor : wsRect.idleColor)

                    Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on height { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                // ---------- Blocks ----------
                Rectangle {
                    visible: wsRect.style === "blocks"
                    anchors.centerIn: parent
                    width: wsRect.isFocused ? 12 : (wsRect.isOccupied ? 9 : 8)
                    height: width
                    radius: 2
                    color: wsRect.isFocused
                        ? Theme.accent
                        : (wsRect.isOccupied ? wsRect.occupiedColor : wsRect.idleColor)
                    border.width: wsRect.isFocused ? 1 : 0
                    border.color: Theme.accentHover

                    Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on height { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                // ---------- Bars ----------
                Rectangle {
                    visible: wsRect.style === "bars"
                    anchors.centerIn: parent
                    width: root.isVertical
                        ? (wsRect.isFocused ? 18 : (wsRect.isOccupied ? 13 : 8))
                        : (wsRect.isFocused ? 5 : 4)
                    height: root.isVertical
                        ? (wsRect.isFocused ? 5 : 4)
                        : (wsRect.isFocused ? 18 : (wsRect.isOccupied ? 13 : 8))
                    radius: 2
                    color: wsRect.isFocused
                        ? Theme.accent
                        : (wsRect.isOccupied ? wsRect.occupiedColor : wsRect.idleColor)

                    Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on height { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                MouseArea {
                    id: mouseArea

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor

                    onClicked: wsRect.modelData.activate()
                }
        }
    }
}
