import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "SettingsSearch.js" as SettingsSearch

// ============================================================================
// SettingsSidebar — дерево категорій із розкривними підпунктами, вертикальною
// направляючою (tree-rail), трансформованою шапкою пошуку (Ctrl+F / 🔍) та
// тихими мікро-індикаторами (акцентна точка теми + DND).
// ============================================================================
Rectangle {
    id: sidebar

    signal pageRequested(string pageName)
    signal settingSelected(string pageId, string settingId, string subTab)
    signal navItemActivated(string pageId, string subItemId, string settingId, string subTab)

    property string currentPage: "monitors"

    // Пошуковий режим у шапці (за замовчуванням згорнутий у іконку 🔍)
    property bool searchMode: false
    property string searchQuery: ""
    property var searchResults: []
    property int selectedResultIndex: 0
    readonly property bool hasSearchQuery: searchMode && searchQuery.trim().length > 0

    // Розкриті групи дерева
    property var expandedGroups: ({
        "system": false,
        "appearance_group": false,
        "panel_group": false,
        "devices_group": true,
        "media_group": false
    })

    readonly property int animMs: Theme.animEnabled ? 160 : 0

    Layout.preferredWidth: 232
    Layout.fillHeight: true
    radius: Theme.radiusLg
    color: Theme.glassCard
    border.color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.85)
    border.width: 1

    // Дерево навігації (кожен підпункт веде на реальну сторінку/вкладку/якір)
    readonly property var navModel: {
        var _lang = I18n.language
        return [
            {
                type: "group",
                id: "system",
                icon: "󰐰",
                label: I18n.t("settingssidebar.system"),
                children: [
                    { id: "monitoring.overview",  pageId: "monitoring", subTab: "overview",  settingId: "", label: I18n.t("settingssidebar.overview") },
                    { id: "monitoring.packages",  pageId: "monitoring", subTab: "packages",  settingId: "", label: I18n.t("settings.systemmonitorpage.packages") },
                    { id: "monitoring.processes", pageId: "monitoring", subTab: "processes", settingId: "", label: I18n.t("settings.systemmonitorpage.processes") },
                    { id: "monitoring.storage",   pageId: "monitoring", subTab: "storage",   settingId: "", label: I18n.t("settings.systemmonitorpage.disks") },
                    { id: "monitoring.cpu",       pageId: "monitoring", subTab: "cpu",       settingId: "", label: I18n.t("settings.overviewpage.processor") },
                    { id: "monitoring.gpu",       pageId: "monitoring", subTab: "gpu",       settingId: "", label: I18n.t("settings.overviewpage.graphics") },
                    { id: "monitoring.network",   pageId: "monitoring", subTab: "network",   settingId: "", label: I18n.t("settings.systemmonitorpage.network") },
                    { id: "monitoring.battery",   pageId: "monitoring", subTab: "battery",   settingId: "", label: I18n.t("settings.systemmonitorpage.battery") }
                ]
            },
            { type: "separator" },
            {
                type: "group",
                id: "appearance_group",
                icon: "󰏘",
                label: I18n.t("settingssidebar.appearance"),
                accentDot: true,
                children: [
                    { id: "appearance.themes",  pageId: "appearance", subTab: "themes",  settingId: "", label: I18n.t("settingssidebar.sub_themes_palette") },
                    { id: "appearance.effects", pageId: "appearance", subTab: "effects", settingId: "", label: I18n.t("settingssidebar.sub_effects_style") },
                    { id: "wallpaper",          pageId: "wallpaper",  subTab: "",        settingId: "", label: I18n.t("settingssidebar.wallpapers") },
                    { id: "cursor",             pageId: "cursor",     subTab: "",        settingId: "", label: I18n.t("settingssidebar.cursor") },
                    { id: "animations",         pageId: "animations", subTab: "",        settingId: "", label: I18n.t("settingssidebar.animations") }
                ]
            },
            {
                type: "group",
                id: "panel_group",
                icon: "󰠳",
                label: I18n.t("settingssidebar.group_panel_space"),
                children: [
                    { id: "panel.layout",      pageId: "panel",   subTab: "", settingId: "panel.style",       label: I18n.t("settingssidebar.sub_panel_layout") },
                    { id: "panel.constructor", pageId: "panel",   subTab: "", settingId: "panel.constructor", label: I18n.t("settingssidebar.sub_panel_builder") },
                    { id: "widgets",           pageId: "widgets", subTab: "", settingId: "",                  label: I18n.t("settingssidebar.widgets") }
                ]
            },
            { type: "separator" },
            {
                type: "group",
                id: "devices_group",
                icon: "󰍹",
                label: I18n.t("settingssidebar.group_devices"),
                children: [
                    { id: "monitors", pageId: "monitors", subTab: "", settingId: "", label: I18n.t("settingssidebar.displays") },
                    { id: "keyboard", pageId: "keyboard", subTab: "", settingId: "", label: I18n.t("bluetoothmenu.keyboard") }
                ]
            },
            {
                type: "group",
                id: "media_group",
                icon: "󰎆",
                label: I18n.t("settingssidebar.media_player"),
                children: [
                    { id: "media.topbar",     pageId: "media", subTab: "", settingId: "media.topbar",     label: I18n.t("settingssidebar.sub_media_player") },
                    { id: "media.lyrics",     pageId: "media", subTab: "", settingId: "media.lyrics",     label: I18n.t("settingssidebar.sub_media_lyrics") },
                    { id: "media.visualizer", pageId: "media", subTab: "", settingId: "media.visualizer", label: I18n.t("settingssidebar.sub_media_visualizer") }
                ]
            },
            {
                type: "leaf",
                id: "notifications",
                pageId: "notifications",
                icon: "󰂚",
                label: I18n.t("notificationtoastcard.notifications"),
                dndBadge: true
            },
            { type: "separator" },
            {
                type: "leaf",
                id: "language",
                pageId: "language",
                icon: "󰗊",
                label: I18n.t("common.language")
            },
            {
                type: "leaf",
                id: "about",
                pageId: "about",
                icon: "󰋗",
                label: I18n.t("settingssidebar.about")
            }
        ]
    }

    // Активні хлібні крихти (для правої панелі ControlCenter)
    readonly property var breadcrumb: {
        var page = sidebar.currentPage
        var sub = SurfaceRouter.activeSubItem
        var model = sidebar.navModel
        for (var i = 0; i < model.length; ++i) {
            var node = model[i]
            if (node.type === "group" && node.children) {
                var fallbackChild = null
                for (var c = 0; c < node.children.length; ++c) {
                    var ch = node.children[c]
                    if (sub !== "" && ch.id === sub && ch.pageId === page)
                        return { group: node.label, leaf: ch.label }
                    if (ch.pageId === page && !fallbackChild)
                        fallbackChild = ch
                }
                if (fallbackChild)
                    return { group: node.label, leaf: fallbackChild.label }
            } else if (node.type === "leaf" && node.pageId === page) {
                return { group: "", leaf: node.label }
            }
        }
        return { group: "", leaf: "" }
    }

    function isGroupExpanded(groupId) {
        return !!sidebar.expandedGroups[groupId]
    }

    function setGroupExpanded(groupId, val) {
        var next = ({})
        for (var k in sidebar.expandedGroups)
            next[k] = sidebar.expandedGroups[k]
        next[groupId] = !!val
        sidebar.expandedGroups = next
    }

    function toggleGroup(groupId) {
        sidebar.setGroupExpanded(groupId, !sidebar.isGroupExpanded(groupId))
    }

    function isChildActive(child) {
        if (!child || child.pageId !== sidebar.currentPage)
            return false
        var sub = SurfaceRouter.activeSubItem
        if (sub !== "")
            return child.id === sub
        // Дефолтний перший підпункт сторінки, якщо sub ще не встановлено
        if (child.pageId === "monitoring") return child.id === "monitoring.overview"
        if (child.pageId === "appearance") return child.id === "appearance.themes"
        if (child.pageId === "panel") return child.id === "panel.layout"
        if (child.pageId === "media") return child.id === "media.topbar"
        return true
    }

    function isGroupActive(node) {
        if (!node || !node.children)
            return false
        for (var i = 0; i < node.children.length; ++i) {
            if (node.children[i].pageId === sidebar.currentPage)
                return true
        }
        return false
    }

    // Автоматично розкриваємо батьківську групу при переході ззовні
    function syncExpandedToActive() {
        var page = sidebar.currentPage
        var model = sidebar.navModel
        for (var i = 0; i < model.length; ++i) {
            var node = model[i]
            if (node.type === "group" && node.children) {
                for (var c = 0; c < node.children.length; ++c) {
                    if (node.children[c].pageId === page) {
                        if (!sidebar.isGroupExpanded(node.id))
                            sidebar.setGroupExpanded(node.id, true)
                        Qt.callLater(sidebar.ensureCurrentVisible)
                        return
                    }
                }
            }
        }
        Qt.callLater(sidebar.ensureCurrentVisible)
    }

    function ensureCurrentVisible() {
        for (var i = 0; i < treeRepeater.count; ++i) {
            var item = treeRepeater.itemAt(i)
            if (!item || !item.isActiveBranch)
                continue
            var maxY = Math.max(0, navFlick.contentHeight - navFlick.height)
            if (item.y < navFlick.contentY)
                navFlick.contentY = item.y
            else if (item.y + item.height > navFlick.contentY + navFlick.height)
                navFlick.contentY = Math.min(item.y + item.height - navFlick.height, maxY)
            return
        }
    }

    // Пошук у трансформованій шапці
    function focusSearch() {
        sidebar.searchMode = true
        Qt.callLater(function() {
            searchInput.forceActiveFocus()
            searchInput.selectAll()
        })
    }

    function clearSearch() {
        searchInput.text = ""
        sidebar.searchQuery = ""
        sidebar.searchResults = []
        sidebar.selectedResultIndex = 0
        sidebar.searchMode = false
    }

    function _runSearch() {
        var q = sidebar.searchQuery.trim()
        if (q.length === 0) {
            sidebar.searchResults = []
            sidebar.selectedResultIndex = 0
            return
        }
        sidebar.searchResults = SettingsSearch.searchSettings(q, I18n.language, 16, String(Theme.accent))
        sidebar.selectedResultIndex = sidebar.searchResults.length > 0 ? 0 : -1
    }

    function _activateResult(idx) {
        if (idx < 0 || idx >= sidebar.searchResults.length)
            return
        var hit = sidebar.searchResults[idx]
        if (!hit)
            return
        sidebar.settingSelected(hit.pageId, hit.id, hit.subTab || "")
        sidebar.clearSearch()
    }

    onCurrentPageChanged: sidebar.syncExpandedToActive()
    Component.onCompleted: sidebar.syncExpandedToActive()

    Connections {
        target: I18n
        function onLanguageChanged() {
            if (sidebar.hasSearchQuery)
                sidebar._runSearch()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 11
        spacing: 8

        // --- Трансформована шапка: «Налаштування» + кнопка 🔍 <-> поле пошуку ---
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 34

            // Звичайний стан: заголовок + компактна кнопка 🔍
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 6
                anchors.rightMargin: 2
                spacing: 8
                visible: !sidebar.searchMode

                Text {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    text: I18n.t("dashboardmenu.settings")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Rectangle {
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    radius: 8
                    color: searchBtnMa.containsMouse
                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.09)
                        : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                    border.width: 1
                    border.color: searchBtnMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder

                    Behavior on color { ColorAnimation { duration: sidebar.animMs } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰍉"
                        color: searchBtnMa.containsMouse ? Theme.accent : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 14
                    }

                    MouseArea {
                        id: searchBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: sidebar.focusSearch()
                    }
                }
            }

            // Пошуковий стан: розкрите поле fuzzy-пошуку
            Rectangle {
                anchors.fill: parent
                visible: sidebar.searchMode
                radius: Theme.radiusSm
                color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.72)
                border.width: 1
                border.color: searchInput.activeFocus
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.65)
                    : Theme.glassBorder

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 6
                    spacing: 6

                    Text {
                        text: "󰍉"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                        Layout.alignment: Qt.AlignVCenter
                    }

                    TextInput {
                        id: searchInput
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        color: Theme.text
                        selectionColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                        selectedTextColor: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        clip: true
                        onTextChanged: {
                            sidebar.searchQuery = text
                            sidebar._runSearch()
                        }
                        Keys.onPressed: function(event) {
                            if (event.key === Qt.Key_Down) {
                                if (sidebar.searchResults.length > 0)
                                    sidebar.selectedResultIndex = (sidebar.selectedResultIndex + 1) % sidebar.searchResults.length
                                event.accepted = true
                            } else if (event.key === Qt.Key_Up) {
                                if (sidebar.searchResults.length > 0)
                                    sidebar.selectedResultIndex = (sidebar.selectedResultIndex - 1 + sidebar.searchResults.length) % sidebar.searchResults.length
                                event.accepted = true
                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                if (sidebar.searchResults.length > 0)
                                    sidebar._activateResult(Math.max(0, sidebar.selectedResultIndex))
                                event.accepted = true
                            } else if (event.key === Qt.Key_Escape) {
                                sidebar.clearSearch()
                                event.accepted = true
                            }
                        }

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: I18n.t("settingsSearch.placeholder")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            elide: Text.ElideRight
                            visible: searchInput.text.length === 0
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 20
                        Layout.preferredHeight: 20
                        radius: 10
                        color: clearMa.containsMouse
                            ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.14)
                            : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: Theme.textMuted
                            font.pixelSize: 10
                        }
                        MouseArea {
                            id: clearMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sidebar.clearSearch()
                        }
                    }
                }
            }
        }

        // --- Результати миттєвого fuzzy-пошуку ---
        Item {
            visible: sidebar.hasSearchQuery
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0

            Text {
                visible: sidebar.searchResults.length === 0
                anchors.top: parent.top
                anchors.topMargin: 22
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.t("settingsSearch.no_results")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: 12
            }

            Flickable {
                visible: sidebar.searchResults.length > 0
                anchors.fill: parent
                clip: true
                contentWidth: width
                contentHeight: searchResultsCol.height
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                    interactive: true
                    contentItem: Rectangle {
                        implicitWidth: 4
                        radius: 2
                        color: Theme.textMuted
                        opacity: 0.4
                    }
                }

                Column {
                    id: searchResultsCol
                    width: parent.width
                    spacing: 3

                    Repeater {
                        model: sidebar.searchResults

                        delegate: Rectangle {
                            id: resItem
                            required property var modelData
                            required property int index
                            readonly property bool selected: sidebar.selectedResultIndex === index

                            width: searchResultsCol.width
                            height: 44
                            radius: Theme.radiusSm
                            color: selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                : (resMa.containsMouse
                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06)
                                    : "transparent")

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 8

                                Text {
                                    Layout.preferredWidth: 16
                                    Layout.alignment: Qt.AlignVCenter
                                    text: resItem.modelData.icon || "󰒓"
                                    color: resItem.selected ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 14
                                    horizontalAlignment: Text.AlignHCenter
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    spacing: 2

                                    Text {
                                        Layout.fillWidth: true
                                        text: resItem.modelData.highlightedTitle || resItem.modelData.title
                                        textFormat: Text.StyledText
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        elide: Text.ElideRight
                                    }

                                    Rectangle {
                                        Layout.preferredHeight: 15
                                        Layout.preferredWidth: Math.min(badgeTxt.implicitWidth + 10, 155)
                                        radius: 4
                                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)

                                        Text {
                                            id: badgeTxt
                                            anchors.centerIn: parent
                                            width: Math.min(implicitWidth, 145)
                                            text: resItem.modelData.pageLabel || ""
                                            color: Theme.accent
                                            font.family: Theme.fontUi
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: resMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: sidebar.selectedResultIndex = resItem.index
                                onClicked: sidebar._activateResult(resItem.index)
                            }
                        }
                    }
                }
            }
        }

        // --- Дерево категорій із підпунктами та вертикальною направляючою ---
        Flickable {
            id: navFlick
            visible: !sidebar.hasSearchQuery
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            clip: true
            contentWidth: width
            contentHeight: treeColumn.height + 6
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick

            ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
                interactive: true
                contentItem: Rectangle {
                    implicitWidth: 4
                    radius: 2
                    color: Theme.textMuted
                    opacity: 0.35
                }
            }

            Column {
                id: treeColumn
                width: navFlick.width
                spacing: 2

                Repeater {
                    id: treeRepeater
                    model: sidebar.navModel

                    delegate: Item {
                        id: treeNode
                        required property var modelData
                        readonly property string nodeType: String(modelData.type || "leaf")
                        readonly property bool expanded: nodeType === "group" && sidebar.isGroupExpanded(modelData.id)
                        readonly property bool isActiveBranch: nodeType === "group"
                            ? sidebar.isGroupActive(modelData)
                            : (nodeType === "leaf" && sidebar.currentPage === modelData.pageId)

                        width: treeColumn.width
                        height: nodeType === "separator"
                            ? 11
                            : (nodeType === "leaf" ? 32 : (32 + childrenClip.height))

                        // --- Тонкий розділювач між логічними блоками ---
                        Rectangle {
                            visible: treeNode.nodeType === "separator"
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            height: 1
                            color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.7)
                        }

                        // --- Одиночний пункт (leaf) ---
                        Rectangle {
                            visible: treeNode.nodeType === "leaf"
                            width: parent.width
                            height: 32
                            radius: Theme.radiusSm
                            color: treeNode.isActiveBranch
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                : (leafMa.containsMouse
                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.055)
                                    : "transparent")

                            Behavior on color { ColorAnimation { duration: sidebar.animMs } }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.leftMargin: 2
                                anchors.verticalCenter: parent.verticalCenter
                                width: 3
                                height: treeNode.isActiveBranch ? 14 : 0
                                radius: 2
                                color: Theme.accent
                                opacity: treeNode.isActiveBranch ? 1 : 0
                                Behavior on height { NumberAnimation { duration: sidebar.animMs; easing.type: Easing.OutCubic } }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 8
                                spacing: 9

                                Text {
                                    Layout.preferredWidth: 16
                                    text: treeNode.modelData.icon || ""
                                    color: treeNode.isActiveBranch ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 15
                                    horizontalAlignment: Text.AlignHCenter
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: treeNode.modelData.label || ""
                                    color: treeNode.isActiveBranch ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: treeNode.isActiveBranch ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                // Тихий індикатор DND на «Сповіщення»
                                Text {
                                    visible: !!treeNode.modelData.dndBadge && NotificationService.dnd
                                    text: "󰂛"
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }
                            }

                            MouseArea {
                                id: leafMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    SurfaceRouter.activeSubItem = treeNode.modelData.id
                                    sidebar.navItemActivated(treeNode.modelData.pageId, treeNode.modelData.id, "", "")
                                }
                            }
                        }

                        // --- Заголовок розкривної групи (group) ---
                        Rectangle {
                            id: groupHeader
                            visible: treeNode.nodeType === "group"
                            width: parent.width
                            height: 32
                            radius: Theme.radiusSm
                            color: grpMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.055)
                                : "transparent"

                            Behavior on color { ColorAnimation { duration: sidebar.animMs } }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 8
                                spacing: 9

                                Text {
                                    Layout.preferredWidth: 16
                                    text: treeNode.modelData.icon || ""
                                    color: treeNode.isActiveBranch ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 15
                                    horizontalAlignment: Text.AlignHCenter
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: treeNode.modelData.label || ""
                                    color: treeNode.isActiveBranch ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: treeNode.isActiveBranch ? Font.DemiBold : Font.Medium
                                    elide: Text.ElideRight
                                }

                                // Крихітна кольорова точка поточного Theme.accent на «Оформлення»
                                Rectangle {
                                    visible: !!treeNode.modelData.accentDot
                                    Layout.preferredWidth: 7
                                    Layout.preferredHeight: 7
                                    radius: 4
                                    color: Theme.accent
                                }

                                // Плавний поворот шеврона
                                Text {
                                    text: "󰅂"
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                    rotation: treeNode.expanded ? 90 : 0
                                    Behavior on rotation {
                                        NumberAnimation { duration: sidebar.animMs; easing.type: Easing.OutCubic }
                                    }
                                }
                            }

                            MouseArea {
                                id: grpMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: sidebar.toggleGroup(treeNode.modelData.id)
                            }
                        }

                        // --- Плавний акордеон підпунктів із tree-rail ---
                        Item {
                            id: childrenClip
                            visible: treeNode.nodeType === "group" && height > 0
                            y: 32
                            width: parent.width
                            height: treeNode.expanded ? (childrenCol.implicitHeight + 4) : 0
                            clip: true

                            Behavior on height {
                                NumberAnimation { duration: sidebar.animMs; easing.type: Easing.OutCubic }
                            }

                            // Вертикальна направляюча лінія (tree-rail)
                            Rectangle {
                                x: 17
                                y: 3
                                width: 2
                                height: Math.max(0, childrenCol.implicitHeight - 6)
                                radius: 1
                                color: Qt.rgba(Theme.textMuted.r, Theme.textMuted.g, Theme.textMuted.b, 0.22)
                            }

                            Column {
                                id: childrenCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.topMargin: 2
                                spacing: 1

                                Repeater {
                                    model: treeNode.nodeType === "group" ? (treeNode.modelData.children || []) : []

                                    delegate: Item {
                                        id: subRow
                                        required property var modelData
                                        readonly property bool active: sidebar.isChildActive(modelData)

                                        width: childrenCol.width
                                        height: 28

                                        // Акцентний штрих прямо поверх tree-rail напроти активного підпункту
                                        Rectangle {
                                            x: 17
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 2
                                            height: subRow.active ? 16 : 0
                                            radius: 1
                                            color: Theme.accent
                                            opacity: subRow.active ? 1 : 0
                                            Behavior on height { NumberAnimation { duration: sidebar.animMs; easing.type: Easing.OutCubic } }
                                        }

                                        // М'яка напівпрозора капсула фону
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 26
                                            anchors.right: parent.right
                                            anchors.rightMargin: 2
                                            anchors.verticalCenter: parent.verticalCenter
                                            height: 26
                                            radius: 6
                                            color: subRow.active
                                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                                : (subMa.containsMouse
                                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.055)
                                                    : "transparent")

                                            Behavior on color { ColorAnimation { duration: sidebar.animMs } }

                                            Text {
                                                anchors.left: parent.left
                                                anchors.leftMargin: 9
                                                anchors.right: parent.right
                                                anchors.rightMargin: 6
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: subRow.modelData.label || ""
                                                color: subRow.active ? Theme.text : Theme.textSub
                                                font.family: Theme.fontUi
                                                font.pixelSize: 11
                                                font.weight: subRow.active ? Font.DemiBold : Font.Normal
                                                elide: Text.ElideRight
                                            }
                                        }

                                        MouseArea {
                                            id: subMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                SurfaceRouter.activeSubItem = subRow.modelData.id
                                                sidebar.navItemActivated(
                                                    subRow.modelData.pageId,
                                                    subRow.modelData.id,
                                                    subRow.modelData.settingId || "",
                                                    subRow.modelData.subTab || "")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // --- Тихий футер із версією ---
        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: "QuickShellUA v" + AppVersion.displayVersion
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 10
            elide: Text.ElideRight
        }
    }
}
