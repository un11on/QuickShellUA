import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// ============================================================================
// SwitcherWindow — Native MRU Alt+Tab live window switcher with single
// ScreencopyView for the highlighted window (0% idle CPU, unloaded via IdleLazyLoader).
// ============================================================================
PanelWindow {
    id: root

    property bool isOpen: false
    property var items: []
    property int selectedIndex: 0
    property var mruOrder: []

    readonly property var currentItem: (selectedIndex >= 0 && selectedIndex < items.length)
        ? items[selectedIndex] : null

    signal switcherClosed()

    visible: isOpen
    color: "transparent"
    exclusiveZone: 0
    WlrLayershell.namespace: "qsua-switcher"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    implicitWidth: Math.min(780, Math.max(520, (screen ? screen.width * 0.56 : 700)))
    implicitHeight: Math.min(440, card.implicitHeight + 24)

    function _buildItems() {
        var list = []
        var toplevels = CompositorService.nativeToplevels && CompositorService.nativeToplevels.values
            ? CompositorService.nativeToplevels.values : []
        var orderMap = ({})
        for (var m = 0; m < mruOrder.length; ++m)
            orderMap[String(mruOrder[m])] = m

        for (var i = 0; i < toplevels.length; ++i) {
            var tl = toplevels[i]
            if (!tl || !tl.address) continue
            var addr = String(tl.address)
            var title = String(tl.title || "")
            var cls = (tl.lastIpcObject && tl.lastIpcObject.class) ? String(tl.lastIpcObject.class) : ""
            var wsId = (tl.workspace && tl.workspace.id !== undefined) ? Number(tl.workspace.id) : 0
            if (title === "" && cls === "") continue
            list.push({
                address: addr,
                title: title || cls,
                appClass: cls || "window",
                workspaceId: wsId,
                toplevel: tl,
                wayland: tl.wayland || null,
                rank: orderMap[addr] !== undefined ? orderMap[addr] : (1000 + i)
            })
        }

        list.sort(function(a, b) { return a.rank - b.rank })
        root.items = list
    }

    function stepNext(externalMru) {
        if (Array.isArray(externalMru))
            root.mruOrder = externalMru
        if (!root.isOpen) {
            root._buildItems()
            if (root.items.length === 0)
                return
            root.selectedIndex = root.items.length > 1 ? 1 : 0
            root.isOpen = true
            keySink.forceActiveFocus()
        } else if (root.items.length > 0) {
            root.selectedIndex = (root.selectedIndex + 1) % root.items.length
        }
    }

    function stepPrev(externalMru) {
        if (Array.isArray(externalMru))
            root.mruOrder = externalMru
        if (!root.isOpen) {
            root._buildItems()
            if (root.items.length === 0)
                return
            root.selectedIndex = root.items.length - 1
            root.isOpen = true
            keySink.forceActiveFocus()
        } else if (root.items.length > 0) {
            root.selectedIndex = (root.selectedIndex - 1 + root.items.length) % root.items.length
        }
    }

    function commit() {
        if (!root.isOpen)
            return
        var target = root.currentItem
        root.isOpen = false
        root.switcherClosed()
        if (!target)
            return
        if (target.toplevel && typeof target.toplevel.activate === "function") {
            target.toplevel.activate()
        } else if (target.address) {
            CompositorService.focusWindow(target.address)
        }
    }

    function cancel() {
        if (!root.isOpen)
            return
        root.isOpen = false
        root.switcherClosed()
    }

    FocusGrabAdapter {
        active: root.isOpen
        windows: [root]
        screen: root.screen
        onCleared: root.cancel()
    }

    Item {
        id: keySink
        anchors.fill: parent
        focus: true

        Keys.onPressed: function(ev) {
            if (ev.key === Qt.Key_Escape) {
                root.cancel()
                ev.accepted = true
            } else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) {
                root.commit()
                ev.accepted = true
            } else if (ev.key === Qt.Key_Tab || ev.key === Qt.Key_Down || ev.key === Qt.Key_Right) {
                if (ev.modifiers & Qt.ShiftModifier)
                    root.stepPrev()
                else
                    root.stepNext()
                ev.accepted = true
            } else if (ev.key === Qt.Key_Backtab || ev.key === Qt.Key_Up || ev.key === Qt.Key_Left) {
                root.stepPrev()
                ev.accepted = true
            }
        }

        Keys.onReleased: function(ev) {
            if (ev.key === Qt.Key_Alt || ev.key === Qt.Key_Meta) {
                root.commit()
                ev.accepted = true
            }
        }
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: parent.width - 16
        implicitHeight: Math.min(410, mainRow.implicitHeight + 36)
        radius: Theme.radiusLg
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.glassBorder

        ColumnLayout {
            id: mainRow
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 16
            }
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "󰖯"
                    font.family: Theme.fontMono
                    font.pixelSize: 15
                    color: Theme.accent
                }
                Text {
                    text: I18n.t("switcher.title")
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                    font.bold: true
                    color: Theme.text
                    Layout.fillWidth: true
                }
                Text {
                    text: (root.selectedIndex + 1) + " / " + root.items.length
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    color: Theme.textMuted
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 300
                spacing: 14

                // Left: MRU window list
                ListView {
                    id: winList
                    Layout.fillWidth: true
                    Layout.preferredWidth: 280
                    Layout.fillHeight: true
                    clip: true
                    spacing: 4
                    model: root.items
                    currentIndex: root.selectedIndex

                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool sel: index === root.selectedIndex
                        width: winList.width
                        height: 46
                        radius: Theme.radiusMd
                        color: sel ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22) : "transparent"
                        border.width: sel ? 1 : 0
                        border.color: sel ? Theme.accent : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.title
                                    color: sel ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.bold: sel
                                    elide: Text.ElideRight
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.appClass
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                visible: modelData.workspaceId > 0
                                height: 20
                                implicitWidth: wsBadge.implicitWidth + 10
                                radius: 6
                                color: Theme.glassCard
                                border.width: 1
                                border.color: Theme.softBorder
                                Text {
                                    id: wsBadge
                                    anchors.centerIn: parent
                                    text: "WS " + modelData.workspaceId
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: root.selectedIndex = index
                            onClicked: {
                                root.selectedIndex = index
                                root.commit()
                            }
                        }
                    }
                }

                // Right: Single live ScreencopyView for highlighted window ONLY
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 340
                    Layout.fillHeight: true
                    radius: Theme.radiusMd
                    color: Theme.bgCrust
                    border.width: 1
                    border.color: Theme.softBorder
                    clip: true

                    ScreencopyView {
                        id: previewView
                        anchors.fill: parent
                        anchors.margins: 6
                        live: root.isOpen
                        captureSource: root.isOpen && root.currentItem ? root.currentItem.wayland : null
                        visible: captureSource !== null
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !previewView.visible
                        text: root.currentItem ? root.currentItem.appClass : ""
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 14
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                text: I18n.t("switcher.hint")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }
}
