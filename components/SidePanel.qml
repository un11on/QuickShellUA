import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import "."

// ============================================================================
// SidePanel — висувна бічна панель QuickShellUA:
//   1. intelligence (Intelligence)
//   2. weather      (Погода)
//   3. notes        (Нотатки — міні-Word)
//   4. timer        (Таймер і секундомір)
//
// Відкривається поверх вікон (`WlrLayer.Overlay`, `ExclusionMode.Ignore`),
// НЕ зсуває тайлінг Hyprland. Підтримує кнопку «Закріпити» (pin), закриття
// по Esc або кліку поза панеллю. Усі токени суворо з `Theme.*`.
// ============================================================================
ShellOverlayWindow {
    id: root

    overlayOpen: root.opened
    exclusiveFocus: false
    focusTarget: keyScope
    onRequestClose: root.close()

    property bool shown: false
    property bool closing: false
    property bool pinned: false
    property bool templatesOpen: false
    readonly property bool opened: shown && !closing
    readonly property int animDur: Math.max(1, Theme.animDurFor("window", 200))

    readonly property int mainWidth: 454
    readonly property int drawerWidth: 292
    readonly property int drawerGap: 10
    readonly property bool showTemplatesDrawer: root.opened && root.activeTab === "notes" && root.templatesOpen

    property string activeTab: (Config.settings && Config.settings.SidePanel && Config.settings.SidePanel.lastTab)
        ? String(Config.settings.SidePanel.lastTab) : "intelligence"

    readonly property var tabsModel: [
        { id: "intelligence", icon: "✦",  label: I18n.t("sidepanel.tabs.intelligence") },
        { id: "weather",      icon: "󰖕",  label: I18n.t("sidepanel.tabs.weather") },
        { id: "notes",        icon: "󰈙",  label: I18n.t("sidepanel.tabs.notes") },
        { id: "timer",        icon: "󰔛",  label: I18n.t("sidepanel.tabs.timer") }
    ]

    visible: shown
    implicitWidth: root.showTemplatesDrawer
        ? (root.mainWidth + root.drawerWidth + root.drawerGap + 14)
        : (root.mainWidth + 14)
    color: "transparent"

    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : Quickshell.screens[0]

    anchors {
        top: true
        bottom: true
        right: true
    }

    margins {
        top: PanelController.isHorizontal ? (Config.panelHeight + Config.panelMarginTop + 10) : 10
        bottom: 10
        right: 10
    }

    WlrLayershell.namespace: "quickshell-sidebar"

    HyprlandFocusGrab {
        id: focusGrab
        windows: [root]
        active: root.opened && !root.pinned && !Config.screenshotMode
        onCleared: {
            if (root.opened && !root.pinned && !Config.screenshotMode)
                root.close()
        }
    }

    function selectTab(tabId) {
        var id = String(tabId || "").trim().toLowerCase()
        var valid = false
        for (var i = 0; i < root.tabsModel.length; ++i) {
            if (root.tabsModel[i].id === id) {
                valid = true
                break
            }
        }
        if (!valid)
            return
        if (id !== "notes")
            root.templatesOpen = false
        root.activeTab = id
        Config.setProp("SidePanel.lastTab", id)
    }

    function open(tabId) {
        if (tabId !== undefined && String(tabId).trim() !== "")
            root.selectTab(tabId)
        closeTimer.stop()
        root.closing = false
        root.shown = true
        Qt.callLater(function() {
            if (root.opened)
                keyScope.forceActiveFocus()
        })
    }

    function close() {
        if (!root.shown || root.closing)
            return
        root.templatesOpen = false
        NotesService.flushSave()
        root.closing = true
        closeTimer.restart()
    }

    function toggle() {
        if (root.opened)
            root.close()
        else
            root.open("")
    }

    Timer {
        id: closeTimer
        interval: root.animDur
        repeat: false
        onTriggered: {
            root.shown = false
            root.closing = false
        }
    }

    FocusScope {
        id: keyScope
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            root.close()
            event.accepted = true
        }

        // Outer padding for soft drop shadow without clipping
        Item {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.topMargin: 4
            anchors.bottomMargin: 6

            opacity: root.opened ? 1.0 : 0.0
            transform: Translate {
                x: root.opened ? 0 : 52
                Behavior on x {
                    NumberAnimation { duration: root.animDur; easing.type: Easing.OutCubic }
                }
            }
            Behavior on opacity {
                NumberAnimation { duration: root.animDur; easing.type: Easing.OutCubic }
            }

            // Left-docked Markdown Templates Drawer (slides out left of panelCard without resizing editor)
            Item {
                id: drawerHost
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.right: panelCard.left
                anchors.rightMargin: root.drawerGap
                width: root.showTemplatesDrawer ? root.drawerWidth : 0
                visible: width > 1
                opacity: root.showTemplatesDrawer ? 1.0 : 0.0
                clip: true

                Behavior on width {
                    enabled: Theme.animEnabled
                    NumberAnimation { duration: Theme.animDurFor("panel", 180); easing.type: Theme.easingStandard }
                }
                Behavior on opacity {
                    enabled: Theme.animEnabled
                    NumberAnimation { duration: Theme.animDurFor("panel", 160); easing.type: Theme.easingStandard }
                }

                Loader {
                    id: templatesDrawerLoader
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    width: root.drawerWidth
                    active: root.shown && root.activeTab === "notes" && (root.templatesOpen || drawerHost.width > 1)
                    source: Qt.resolvedUrl("sidebar/MarkdownTemplatesDrawer.qml")

                    onLoaded: {
                        if (!item) return
                        item.closeRequested.connect(function() {
                            root.templatesOpen = false
                        })
                        item.insertBlock.connect(function(snippet) {
                            if (notesLoader.item && notesLoader.item.insertSnippetAtCursor)
                                notesLoader.item.insertSnippetAtCursor(snippet)
                        })
                        item.applyDocument.connect(function(title, body, asNewNote) {
                            if (notesLoader.item && notesLoader.item.applyDocumentTemplate)
                                notesLoader.item.applyDocumentTemplate(title, body, asNewNote)
                        })
                    }
                }
            }

            // Soft ambient drop shadow behind the floating panel
            MultiEffect {
                anchors.fill: panelCard
                source: panelCard
                shadowEnabled: true
                shadowColor: Qt.rgba(0, 0, 0, 0.42)
                shadowBlur: 0.75
                shadowHorizontalOffset: -3
                shadowVerticalOffset: 4
            }

            Rectangle {
                id: panelCard
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                width: root.mainWidth
                radius: Theme.radiusLg
                color: Theme.glassPopupSolid
                border.color: root.pinned ? Theme.accent : Theme.glassBorderFocus
                border.width: 1
                clip: true

                // Subtle theme-tinted top highlight
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: Theme.topHighlight
                }

                // Winter Atmosphere / Theme effects overlay (auto-pauses when SidePanel is closed)
                ThemeEffectOverlay {
                    radius: Theme.radiusLg
                    showParticles: false
                    showBorder: false
                    suspended: !root.isOpen
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 12

                    // ---------------- Top Segmented Tab Bar + Pin + Close ----------------
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        // Segmented pill strip (4 tabs)
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 40
                            radius: Theme.radiusRound
                            color: Theme.glassCard
                            border.color: Theme.softBorder
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 4
                                spacing: 4

                                Repeater {
                                    model: root.tabsModel
                                    delegate: Rectangle {
                                        id: tabPill
                                        required property var modelData
                                        readonly property bool active: root.activeTab === modelData.id

                                        Layout.fillWidth: active
                                        Layout.preferredWidth: active ? -1 : 36
                                        Layout.fillHeight: true
                                        radius: Theme.radiusRound
                                        color: active
                                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                            : (tabMa.containsMouse ? Theme.glassCardHover : "transparent")
                                        border.color: active ? Theme.accent : "transparent"
                                        border.width: 1

                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                                        RowLayout {
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Text {
                                                text: tabPill.modelData.icon
                                                color: tabPill.active ? Theme.accent : Theme.textSub
                                                font.family: Theme.fontMono
                                                font.pixelSize: 14
                                            }

                                            Text {
                                                visible: tabPill.active
                                                text: tabPill.modelData.label
                                                color: Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: 12
                                                font.bold: true
                                                elide: Text.ElideRight
                                            }
                                        }

                                        MouseArea {
                                            id: tabMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.selectTab(tabPill.modelData.id)
                                        }

                                        ToolTip.visible: tabMa.containsMouse && !tabPill.active
                                        ToolTip.delay: 420
                                        ToolTip.text: tabPill.modelData.label
                                    }
                                }
                            }
                        }

                        // Pin button (keep open while clicking other windows)
                        Rectangle {
                            implicitWidth: 34
                            implicitHeight: 34
                            radius: 17
                            color: root.pinned
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : (pinMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                            border.color: root.pinned ? Theme.accent : Theme.softBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "󰐃"
                                color: root.pinned ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                            }

                            MouseArea {
                                id: pinMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.pinned = !root.pinned
                            }

                            ToolTip.visible: pinMa.containsMouse
                            ToolTip.delay: 420
                            ToolTip.text: root.pinned ? I18n.t("sidepanel.unpin") : I18n.t("sidepanel.pin")
                        }

                        // Close button
                        Rectangle {
                            implicitWidth: 34
                            implicitHeight: 34
                            radius: 17
                            color: closeMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                            border.color: closeMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                color: closeMa.containsMouse ? Theme.text : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                            }

                            MouseArea {
                                id: closeMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.close()
                            }
                        }
                    }

                    // ---------------- Active Tab Content (Lazy-loaded) ----------------
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Loader {
                            anchors.fill: parent
                            active: root.shown && root.activeTab === "intelligence"
                            visible: active
                            source: Qt.resolvedUrl("sidebar/IntelligenceTab.qml")
                        }

                        Loader {
                            anchors.fill: parent
                            active: root.shown && root.activeTab === "weather"
                            visible: active
                            source: Qt.resolvedUrl("sidebar/WeatherTab.qml")
                        }

                        Loader {
                            id: notesLoader
                            anchors.fill: parent
                            active: root.shown && root.activeTab === "notes"
                            visible: active
                            source: Qt.resolvedUrl("sidebar/NotesTab.qml")
                            onLoaded: {
                                if (!item) return
                                item.templatesOpen = Qt.binding(function() { return root.templatesOpen })
                                item.toggleTemplatesRequested.connect(function() {
                                    root.templatesOpen = !root.templatesOpen
                                })
                            }
                        }

                        Loader {
                            anchors.fill: parent
                            active: root.shown && root.activeTab === "timer"
                            visible: active
                            source: Qt.resolvedUrl("sidebar/TimerTab.qml")
                        }
                    }
                }
            }
        }
    }
}
