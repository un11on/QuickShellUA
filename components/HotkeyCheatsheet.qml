import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "."

// ============================================================================
// HotkeyCheatsheet — interactive searchable keybind overlay (Super+F1).
// Loaded strictly via IdleLazyLoader (`loaded: false` when closed, 0% idle CPU).
// Parses active Hyprland config (hyprland.lua / hyprland.conf) via mtime-cached
// `scripts/parse_keybinds.py` strictly on open.
// ============================================================================
ShellOverlayWindow {
    id: root

    overlayOpen: root.shown && !root.closing
    exclusiveFocus: true
    focusTarget: searchField
    onRequestClose: root.close()

    property bool shown: false
    property bool closing: false
    property bool loading: false
    property string query: ""
    property string configMode: ""
    property string configFile: ""
    property int totalBinds: 0
    property var rawCategories: []
    property string _buf: ""

    readonly property var filteredCategories: {
        var q = String(root.query || "").trim().toLowerCase()
        var src = root.rawCategories || []
        if (q === "")
            return src
        var out = []
        for (var i = 0; i < src.length; ++i) {
            var cat = src[i]
            if (!cat || !Array.isArray(cat.items)) continue
            var matched = []
            for (var j = 0; j < cat.items.length; ++j) {
                var it = cat.items[j]
                if (!it) continue
                var hay = (String(it.combo || "") + " " + String(it.desc || "") + " " + String(it.cmd || "")).toLowerCase()
                if (hay.indexOf(q) >= 0)
                    matched.push(it)
            }
            if (matched.length > 0)
                out.push({ id: cat.id, items: matched })
        }
        return out
    }

    readonly property int visibleCount: {
        var c = 0
        var cats = root.filteredCategories || []
        for (var i = 0; i < cats.length; ++i)
            c += cats[i].items ? cats[i].items.length : 0
        return c
    }

    function categoryTitle(id) {
        if (id === "quickshell")  return "QuickShellUA"
        if (id === "windows")     return I18n.t("cheatsheet.cat_windows")
        if (id === "workspaces")  return I18n.t("cheatsheet.cat_workspaces")
        if (id === "media")       return I18n.t("cheatsheet.cat_media")
        if (id === "screenshots") return I18n.t("cheatsheet.cat_screenshots")
        return I18n.t("cheatsheet.cat_other")
    }

    function categoryIcon(id) {
        if (id === "quickshell")  return "✦"
        if (id === "windows")     return "󰖲"
        if (id === "workspaces")  return "󰍹"
        if (id === "media")       return "󰕾"
        if (id === "screenshots") return "󰄀"
        return "󰌌"
    }

    function _resolveScreen() {
        var focused = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name || "") : ""
        if (focused !== "") {
            for (var i = 0; i < Quickshell.screens.length; ++i) {
                if (Quickshell.screens[i] && Quickshell.screens[i].name === focused)
                    return Quickshell.screens[i]
            }
        }
        return PanelController.panelScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
    }

    function loadKeybinds() {
        if (parserProc.running) return
        root.loading = true
        root._buf = ""
        parserProc.running = true
    }

    function open() {
        closeTimer.stop()
        var scr = root._resolveScreen()
        if (scr) root.screen = scr
        root.query = ""
        root.closing = false
        root.shown = true
        root.loadKeybinds()
        Qt.callLater(function() {
            if (root.shown && !root.closing)
                searchField.forceActiveFocus()
        })
    }

    function close() {
        if (!root.shown || root.closing)
            return
        root.closing = true
        closeTimer.restart()
    }

    function toggle() {
        if (root.shown && !root.closing) root.close()
        else root.open()
    }

    Timer {
        id: closeTimer
        interval: Theme.animEnabled ? 130 : 1
        repeat: false
        onTriggered: {
            root.shown = false
            root.closing = false
        }
    }

    Process {
        id: parserProc
        command: ["python3", Quickshell.shellDir + "/scripts/parse_keybinds.py"]
        stdout: SplitParser {
            onRead: function(line) { root._buf += line + "\n" }
        }
        onExited: function(code) {
            root.loading = false
            if (code === 0 && root._buf.trim().length > 0) {
                try {
                    var parsed = JSON.parse(root._buf)
                    if (parsed && parsed.ok) {
                        root.configMode = String(parsed.mode || "")
                        root.configFile = String(parsed.configFile || "")
                        root.totalBinds = Number(parsed.total || 0)
                        root.rawCategories = Array.isArray(parsed.categories) ? parsed.categories : []
                    }
                } catch (e) {
                    console.warn("HotkeyCheatsheet: JSON parse error:", e)
                }
            }
            root._buf = ""
        }
    }

    visible: root.shown
    color: "transparent"
    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.namespace: "qsua-cheatsheet"

    // Click outside card closes overlay
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    Rectangle {
        id: card
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.horizontalCenterOffset: Math.round((PanelController.barClearanceLeft - PanelController.barClearanceRight) / 2)
        anchors.verticalCenterOffset: Math.round((PanelController.barClearanceTop - PanelController.barClearanceBottom) / 2)
        width: DisplayScaleService.clampPopupWidth(root.screen, 860)
        height: DisplayScaleService.clampPopupHeight(root.screen, 620)
        radius: Theme.radiusXl
        color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b,
            Config.themeOpacity >= 0.999 ? 0.97 : Math.max(0.86, Config.themeOpacity))
        border.width: Theme.hairline
        border.color: Theme.softBorder
        clip: true

        opacity: (root.shown && !root.closing) ? 1.0 : 0.0
        scale: (root.shown && !root.closing) ? 1.0 : 0.95
        Behavior on opacity {
            enabled: Theme.animEnabled
            NumberAnimation { duration: 120; easing.type: Theme.easingStandard }
        }
        Behavior on scale {
            enabled: Theme.animEnabled
            NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
        }

        // Eat clicks inside card
        MouseArea { anchors.fill: parent }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            // ---- Header ----
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    text: "󰌌"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 18
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Text {
                        text: I18n.t("cheatsheet.title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: root.configFile !== ""
                            ? I18n.t("cheatsheet.subtitle_with_file", { count: root.visibleCount, file: root.configFile })
                            : I18n.t("cheatsheet.subtitle_count", { count: root.visibleCount })
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                    }
                }

                // Instant Search Field
                TextField {
                    id: searchField
                    Layout.preferredWidth: Math.min(280, Math.max(180, card.width * 0.34))
                    Layout.preferredHeight: 34
                    leftPadding: 10
                    rightPadding: 10
                    text: root.query
                    onTextChanged: root.query = text
                    color: Theme.text
                    placeholderTextColor: Theme.textMuted
                    placeholderText: I18n.t("cheatsheet.search_placeholder")
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    selectByMouse: true
                    background: Rectangle {
                        radius: Theme.radiusSm
                        color: Theme.glassCard
                        border.width: Theme.hairline
                        border.color: searchField.activeFocus ? Theme.accent : Theme.softBorder
                    }
                    Keys.onEscapePressed: {
                        if (searchField.text.length > 0)
                            searchField.text = ""
                        else
                            root.close()
                    }
                }

                // Close button
                Rectangle {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    radius: 8
                    color: closeMa.containsMouse ? Theme.glassBgHover : "transparent"
                    border.width: Theme.hairline
                    border.color: closeMa.containsMouse ? Theme.softBorder : "transparent"
                    Text { anchors.centerIn: parent; text: "✕"; color: Theme.textSub; font.pixelSize: 12 }
                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.close()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.hairline
                color: Theme.softBorder
            }

            // ---- 2-Column Category Grid ----
            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: catGrid.implicitHeight + 8
                boundsBehavior: Flickable.StopAtBounds

                GridLayout {
                    id: catGrid
                    width: parent.width
                    columns: card.width >= 640 ? 2 : 1
                    columnSpacing: 12
                    rowSpacing: 12

                    Repeater {
                        model: root.filteredCategories

                        delegate: Rectangle {
                            id: catCard
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignTop
                            implicitHeight: catCol.implicitHeight + 20
                            radius: Theme.radiusMd
                            color: Theme.glassCard
                            border.width: Theme.hairline
                            border.color: Theme.softBorder

                            ColumnLayout {
                                id: catCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 10
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Text {
                                        text: root.categoryIcon(catCard.modelData.id)
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 13
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.categoryTitle(catCard.modelData.id)
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        text: String(catCard.modelData.items.length)
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Theme.hairline
                                    color: Theme.softBorder
                                    opacity: 0.7
                                }

                                Repeater {
                                    model: catCard.modelData.items

                                    delegate: RowLayout {
                                        id: bindRow
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 8

                                        // Compact keycap badges
                                        Row {
                                            spacing: 3
                                            Layout.alignment: Qt.AlignVCenter

                                            Repeater {
                                                model: bindRow.modelData.keys || []
                                                delegate: Row {
                                                    required property var modelData
                                                    required property int index
                                                    spacing: 3
                                                    Text {
                                                        visible: index > 0
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "+"
                                                        color: Theme.textMuted
                                                        font.family: Theme.fontMono
                                                        font.pixelSize: 9
                                                    }
                                                    Rectangle {
                                                        implicitHeight: 20
                                                        implicitWidth: Math.max(20, capTxt.implicitWidth + 10)
                                                        radius: 5
                                                        color: Theme.bgSurface
                                                        border.width: Theme.hairline
                                                        border.color: Theme.softBorder
                                                        Text {
                                                            id: capTxt
                                                            anchors.centerIn: parent
                                                            text: String(modelData)
                                                            color: Theme.accent
                                                            font.family: Theme.fontMono
                                                            font.pixelSize: 10
                                                            font.bold: true
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            Layout.alignment: Qt.AlignVCenter
                                            text: String(bindRow.modelData.desc || "")
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 11
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignRight
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: !root.loading && root.visibleCount === 0
                    text: I18n.t("cheatsheet.empty")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                }
            }

            // ---- Footer hint ----
            RowLayout {
                Layout.fillWidth: true
                Text {
                    text: I18n.t("cheatsheet.footer_hint")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    Layout.fillWidth: true
                }
                Text {
                    text: "Esc · Super + F1"
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }
        }
    }
}
