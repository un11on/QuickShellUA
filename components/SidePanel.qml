import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "."

// ============================================================================
// SidePanel — compact slide-out panel (Super+S):
//   1. intelligence (Intelligence)
//   2. weather      (Погода)
//   3. notes        (Прості нотатки — plain text)
//   4. timer        (Таймер і секундомір)
//   5. qr           (Генератор QR)
//
// Відкривається поверх вікон (`WlrLayer.Overlay`, `ExclusionMode.Ignore`),
// НЕ зсуває тайлінг Hyprland. Закриття по Esc або кліку поза панеллю.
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
    readonly property bool opened: shown && !closing
    readonly property int animDur: Math.max(1, Theme.animDurFor("window", 200))

    readonly property int mainWidth: 360

    property string activeTab: (Config.settings && Config.settings.SidePanel && Config.settings.SidePanel.lastTab)
        ? String(Config.settings.SidePanel.lastTab) : "intelligence"
    property string pendingQrMode: ""

    readonly property var tabsModel: [
        { id: "intelligence", icon: "✦",  label: I18n.t("sidepanel.tabs.intelligence") },
        { id: "weather",      icon: "󰖕",  label: I18n.t("sidepanel.tabs.weather") },
        { id: "notes",        icon: "󰈙",  label: I18n.t("sidepanel.tabs.notes") },
        { id: "timer",        icon: "󰔛",  label: I18n.t("sidepanel.tabs.timer") },
        { id: "qr",           icon: "󰐲",  label: I18n.t("sidepanel.tabs.qr") }
    ]

    visible: shown
    implicitWidth: DisplayScaleService.clampPopupWidth(root.screen, root.mainWidth + 14)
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
        top: Math.max(10, PanelController.barClearanceTop)
        bottom: Math.max(10, PanelController.barClearanceBottom)
        left: Math.max(10, PanelController.barClearanceLeft)
        right: Math.max(10, PanelController.barClearanceRight)
    }

    WlrLayershell.namespace: "quickshell-sidebar"

    FocusGrabAdapter {
        id: focusGrab
        windows: [root]
        screen: root.screen
        active: root.opened && !root.pinned && !Config.screenshotMode
        onCleared: {
            if (root.opened && !root.pinned && !Config.screenshotMode)
                root.close()
        }
    }

    function selectTab(tabId) {
        const raw = String(tabId || "").trim().toLowerCase()
        let id = raw
        if (raw.indexOf("qr:") === 0) {
            id = "qr"
            const sub = raw.slice(3).trim()
            if (sub === "qr" || sub === "codec" || sub === "gen" || sub === "regex" || sub === "net")
                root.pendingQrMode = sub
        }
        let valid = false
        for (let i = 0; i < root.tabsModel.length; ++i) {
            if (root.tabsModel[i].id === id) {
                valid = true
                break
            }
        }
        if (!valid)
            return
        root.activeTab = id
        if (id === "qr" && root.pendingQrMode !== "" && qrTabLoader.item) {
            qrTabLoader.item.activeMode = root.pendingQrMode
            root.pendingQrMode = ""
        }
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
                    showWinterBaubles: true
                    baublesPlacement: "right"
                    baublesRightInset: 76
                    suspended: !root.opened
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    // ---------------- Compact tab bar + pin + close ----------------
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 34
                            radius: Theme.radiusRound
                            color: Theme.glassCard
                            border.color: Theme.softBorder
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 3
                                spacing: 3

                                Repeater {
                                    model: root.tabsModel
                                    delegate: Rectangle {
                                        id: tabPill
                                        required property var modelData
                                        readonly property bool active: root.activeTab === modelData.id

                                        Layout.fillWidth: active
                                        Layout.preferredWidth: active ? -1 : 30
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
                                            spacing: 4

                                            Text {
                                                text: tabPill.modelData.icon
                                                color: tabPill.active ? Theme.accent : Theme.textSub
                                                font.family: Theme.fontMono
                                                font.pixelSize: 13
                                            }

                                            Text {
                                                visible: tabPill.active
                                                text: tabPill.modelData.label
                                                color: Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: 11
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
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: 14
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
                                font.pixelSize: 12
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
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: 14
                            color: closeMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                            border.color: closeMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                color: closeMa.containsMouse ? Theme.text : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 12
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
                            anchors.fill: parent
                            active: root.shown && root.activeTab === "notes"
                            visible: active
                            source: Qt.resolvedUrl("sidebar/NotesTab.qml")
                        }

                        Loader {
                            anchors.fill: parent
                            active: root.shown && root.activeTab === "timer"
                            visible: active
                            source: Qt.resolvedUrl("sidebar/TimerTab.qml")
                        }

                        Loader {
                            id: qrTabLoader
                            anchors.fill: parent
                            active: root.shown && root.activeTab === "qr"
                            visible: active
                            source: Qt.resolvedUrl("sidebar/QrTab.qml")
                            onLoaded: {
                                if (root.pendingQrMode !== "" && item) {
                                    item.activeMode = root.pendingQrMode
                                    root.pendingQrMode = ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
