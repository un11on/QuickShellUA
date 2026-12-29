import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."

// ============================================================================
// PanelConstructor — інтерактивний візуальний конструктор «Live Bar Canvas +
// Inspector» для верхньої/бічної панелі QuickShellUA.
//
// Повністю сумісний з Config.panelLayout / Config.setPanelLayout /
// Config.setLayoutModuleProp / Config.applyPanelPreset.
// ============================================================================
Rectangle {
    id: constructorRoot

    Layout.fillWidth: true
    implicitHeight: mainCol.implicitHeight + 28
    Layout.preferredHeight: implicitHeight
    radius: Theme.radiusMd
    color: Theme.glassCard
    border.color: Theme.softBorder
    border.width: 1

    readonly property var layout: Config.normalizeLayout(Config.panelLayout)
    readonly property bool isSolidBar: Config.panelBarStyle === "solid"
    readonly property bool isVerticalPanel: Config.panelPosition === "left" || Config.panelPosition === "right"
    readonly property int animMs: Theme.animEnabled ? 150 : 0

    // Вибраний модуль для панелі-інспектора
    property string selectedModuleId: ""

    readonly property var selectedInfo: {
        var sid = constructorRoot.selectedModuleId
        if (!sid)
            return null
        var cur = constructorRoot.layout
        var zones = ["left", "center", "right"]
        for (var z = 0; z < zones.length; ++z) {
            var zn = zones[z]
            var list = cur[zn] || []
            for (var i = 0; i < list.length; ++i) {
                if (list[i] && list[i].id === sid)
                    return { mod: list[i], zone: zn, index: i, count: list.length }
            }
        }
        return null
    }

    // Стан перетягування (Drag-and-Drop)
    // isDragging блокує зовнішній Flickable ще з моменту натискання на чіп,
    // а _dragging активується після порогу >6 px для ghost-прев'ю й лінії вставки.
    property bool _dragging: false
    property bool _chipPressed: false
    readonly property bool isDragging: _dragging || _chipPressed
    property string dragId: ""
    property string dragFromZone: ""
    property int dragFromIndex: -1
    property string dragTargetZone: ""
    property int dragTargetIndex: -1
    property real dragLocalX: 0
    property real dragLocalY: 0

    // Позиція вертикальної лінії-індикатора вставки в координатах constructorRoot
    property bool dropLineVisible: false
    property real dropLineX: 0
    property real dropLineY: 0
    property real dropLineH: 24

    function cancelDrag() {
        constructorRoot._dragging = false
        constructorRoot._chipPressed = false
        constructorRoot.dropLineVisible = false
        constructorRoot.dragId = ""
        constructorRoot.dragFromZone = ""
        constructorRoot.dragFromIndex = -1
        constructorRoot.dragTargetZone = ""
        constructorRoot.dragTargetIndex = -1
    }

    Component.onDestruction: constructorRoot.cancelDrag()

    // Метадані модулів (100% сумісні з існуючими ключами)
    readonly property var moduleMeta: ({
        "workspaces":     { name: I18n.t("settings.panelconstructor.workspaces"),      icon: "󰮯", desc: I18n.t("settings.panelconstructor.hyprland_workspace_switcher") },
        "activewindow":   { name: I18n.t("settings.panelconstructor.active_window"),   icon: "󰖲", desc: I18n.t("settings.panelconstructor.title_of_the_currently_active_window") },
        "clock":          { name: I18n.t("settings.panelconstructor.clock_date"),      icon: "󰥔", desc: I18n.t("settings.panelconstructor.time_calendar_and_menu_button") },
        "capsule":        { name: I18n.t("settings.panelconstructor.smart_capsule"),   icon: "󱓻", desc: I18n.t("settings.panelconstructor.smart_capsule_desc") },
        "visualizer":     { name: I18n.t("settings.panelconstructor.bar_visualizer"),  icon: "󰺢", desc: I18n.t("settings.panelconstructor.bar_visualizer_desc") },
        "scratchpad":     { name: I18n.t("settings.panelconstructor.scratchpad"),      icon: "󰀻", desc: I18n.t("settings.panelconstructor.scratchpad_desc") },
        "vpn":            { name: "VPN",                                               icon: "󰒃", desc: I18n.t("vpn.module_desc") },
        "wifi":           { name: "Wi-Fi",                                             icon: "󰤨", desc: I18n.t("settings.panelconstructor.network_status_and_list_of_access_points") },
        "bluetooth":      { name: "Bluetooth",                                         icon: "󰂯", desc: I18n.t("settings.panelconstructor.bluetooth_status_and_devices") },
        "volume":         { name: I18n.t("audiocontrolpopup.volume"),                  icon: "󰕾", desc: I18n.t("settings.panelconstructor.volume_level_and_switch") },
        "notifications":  { name: I18n.t("notificationtoastcard.notifications"),       icon: "󰂚", desc: I18n.t("settings.panelconstructor.bell_and_unread_counter") },
        "tray":           { name: I18n.t("settings.panelconstructor.system_tray"),     icon: "󱊖", desc: I18n.t("settings.panelconstructor.application_icons_sni") },
        "ai":             { name: I18n.t("settings.panelconstructor.ai_button"),       icon: "󰚩", desc: I18n.t("settings.panelconstructor.quick_ai_assistant_access") },
        "mediaplayer":    { name: I18n.t("settingssidebar.media_player"),              icon: "󰎆", desc: I18n.t("settings.panelconstructor.mpris_cover_art_track_and_controls") },
        "keyboardlayout": { name: I18n.t("settings.panelconstructor.language_layout"), icon: "󰌌", desc: I18n.t("settings.panelconstructor.current_keyboard_layout_indicator") }
    })

    function getMeta(id) {
        return moduleMeta[id] || { name: String(id || ""), icon: "󰏤", desc: "" }
    }

    function zoneLabel(zoneKey) {
        if (constructorRoot.isVerticalPanel) {
            if (zoneKey === "left") return I18n.t("settings.panelconstructor.zone_top")
            if (zoneKey === "center") return I18n.t("settings.panelconstructor.zone_center_short")
            return I18n.t("settings.panelconstructor.zone_bottom")
        }
        if (zoneKey === "left") return I18n.t("settings.panelconstructor.zone_left_short")
        if (zoneKey === "center") return I18n.t("settings.panelconstructor.zone_center_short")
        return I18n.t("settings.panelconstructor.zone_right_short")
    }

    function defaultZoneFor(id) {
        if (id === "workspaces" || id === "activewindow") return "left"
        if (id === "clock" || id === "capsule" || id === "visualizer") return "center"
        return "right"
    }

    // ================= Операції з розкладкою =================
    function moveModule(id, toZone, toIndex) {
        var cur = Config.normalizeLayout(Config.panelLayout)
        var zones = ["left", "center", "right", "disabled"]
        var targetMod = null

        for (var z = 0; z < zones.length; ++z) {
            var zn = zones[z]
            var list = cur[zn]
            for (var i = 0; i < list.length; ++i) {
                if (list[i] && list[i].id === id) {
                    targetMod = list.splice(i, 1)[0]
                    break
                }
            }
            if (targetMod) break
        }
        if (!targetMod) return

        targetMod.enabled = (toZone !== "disabled")
        if (toIndex < 0 || toIndex > cur[toZone].length)
            cur[toZone].push(targetMod)
        else
            cur[toZone].splice(toIndex, 0, targetMod)

        Config.setPanelLayout(cur)
    }

    function reorderModule(zone, fromIdx, toIdx) {
        var cur = Config.normalizeLayout(Config.panelLayout)
        if (!cur[zone] || fromIdx < 0 || fromIdx >= cur[zone].length) return
        if (toIdx < 0 || toIdx >= cur[zone].length || fromIdx === toIdx) return
        var item = cur[zone].splice(fromIdx, 1)[0]
        cur[zone].splice(toIdx, 0, item)
        Config.setPanelLayout(cur)
    }

    function updateModuleProp(id, prop, val) {
        Config.setLayoutModuleProp(id, prop, val)
    }

    function removeModule(id) {
        var cur = Config.normalizeLayout(Config.panelLayout)
        var activeZones = ["left", "center", "right"]
        var removed = null

        for (var z = 0; z < activeZones.length; ++z) {
            var list = cur[activeZones[z]]
            for (var i = list.length - 1; i >= 0; --i) {
                if (list[i] && list[i].id === id) {
                    var it = list.splice(i, 1)[0]
                    if (!removed) removed = it
                }
            }
        }

        var disabled = []
        for (var d = 0; d < cur.disabled.length; ++d) {
            var dm = cur.disabled[d]
            if (dm && dm.id === id) {
                if (!removed) removed = dm
            } else {
                disabled.push(dm)
            }
        }
        cur.disabled = disabled

        if (removed) {
            removed.enabled = false
            cur.disabled.push(removed)
        }
        if (constructorRoot.selectedModuleId === id)
            constructorRoot.selectedModuleId = ""

        Config.setPanelLayout(cur)
    }

    function addModule(id) {
        var cur = Config.normalizeLayout(Config.panelLayout)
        var targetZone = constructorRoot.defaultZoneFor(id)
        var idx = cur[targetZone] ? cur[targetZone].length : 0
        constructorRoot.moveModule(id, targetZone, idx)
        constructorRoot.selectedModuleId = id
    }

    // ================= Drag-and-Drop рушій =================
    function beginDrag(id, fromZone, fromIdx, localX, localY) {
        constructorRoot.dragId = id
        constructorRoot.dragFromZone = fromZone
        constructorRoot.dragFromIndex = fromIdx
        constructorRoot._dragging = true
        constructorRoot.updateDrag(localX, localY)
    }

    function _zoneBox(key) {
        if (key === "left") return zoneLeft
        if (key === "center") return zoneCenter
        if (key === "right") return zoneRight
        return null
    }

    function updateDrag(localX, localY) {
        constructorRoot.dragLocalX = localX
        constructorRoot.dragLocalY = localY

        var zones = ["left", "center", "right"]
        var hitZone = ""
        for (var z = 0; z < zones.length; ++z) {
            var box = constructorRoot._zoneBox(zones[z])
            if (!box) continue
            var p = constructorRoot.mapToItem(box, localX, localY)
            if (p.x >= -6 && p.x <= box.width + 6 && p.y >= -10 && p.y <= box.height + 10) {
                hitZone = zones[z]
                break
            }
        }

        if (hitZone !== "") {
            constructorRoot.dragTargetZone = hitZone
            var targetBox = constructorRoot._zoneBox(hitZone)
            var res = targetBox.computeDropPoint(localX, localY)
            constructorRoot.dragTargetIndex = res.index
            constructorRoot.dropLineVisible = res.hasIndicator
            constructorRoot.dropLineX = res.lineX
            constructorRoot.dropLineY = res.lineY
            constructorRoot.dropLineH = res.lineH
            return
        }

        // Перевірка скидання в док доступних модулів (видалення з панелі)
        if (constructorRoot.dragFromZone !== "disabled" && dockBox) {
            var dp = constructorRoot.mapToItem(dockBox, localX, localY)
            if (dp.x >= 0 && dp.x <= dockBox.width && dp.y >= 0 && dp.y <= dockBox.height) {
                constructorRoot.dragTargetZone = "disabled"
                constructorRoot.dragTargetIndex = -1
                constructorRoot.dropLineVisible = false
                return
            }
        }

        constructorRoot.dragTargetZone = ""
        constructorRoot.dragTargetIndex = -1
        constructorRoot.dropLineVisible = false
    }

    function finishDrag() {
        var wasDragging = constructorRoot._dragging
        var id = constructorRoot.dragId
        var fromZone = constructorRoot.dragFromZone
        var fromIdx = constructorRoot.dragFromIndex
        var toZone = constructorRoot.dragTargetZone
        var toIdx = constructorRoot.dragTargetIndex

        constructorRoot.cancelDrag()
        if (!wasDragging || toZone === "") return

        if (toZone === "disabled") {
            constructorRoot.removeModule(id)
            return
        }
        var adjusted = toIdx
        if (fromZone === toZone && fromIdx >= 0 && adjusted > fromIdx)
            adjusted = Math.max(0, adjusted - 1)
        if (fromZone === toZone && adjusted === fromIdx)
            return
        constructorRoot.moveModule(id, toZone, adjusted)
        constructorRoot.selectedModuleId = id
    }

    // ================= Компонент зони на Live Bar Canvas =================
    component BarCanvasZone: Rectangle {
        id: zoneRoot

        property string zoneKey: "left"
        property var modules: []
        readonly property bool isDropTarget: constructorRoot._dragging && constructorRoot.dragTargetZone === zoneKey
        readonly property bool isEmpty: !modules || modules.length === 0

        // Точний 2D hit-test для багаторядкового Flow (враховує і Y-смугу ряду, і X-середину чіпа).
        function computeDropPoint(rootX, rootY) {
            var count = chipRep.count
            if (count === 0)
                return { index: 0, hasIndicator: false, lineX: 0, lineY: 0, lineH: 24 }

            var flowPt = constructorRoot.mapToItem(chipFlow, rootX, rootY)
            var halfGap = chipFlow.spacing * 0.5
            var items = []
            for (var i = 0; i < count; ++i) {
                var ch = chipRep.itemAt(i)
                if (ch)
                    items.push({ idx: i, item: ch })
            }
            if (items.length === 0)
                return { index: 0, hasIndicator: false, lineX: 0, lineY: 0, lineH: 24 }

            // 1) Курсор вище першого ряду -> вставка на початок (індекс 0)
            var first = items[0].item
            if (flowPt.y < first.y - halfGap) {
                var startPt = chipFlow.mapToItem(constructorRoot, first.x - 3, first.y + 2)
                return {
                    index: 0,
                    hasIndicator: true,
                    lineX: startPt.x,
                    lineY: startPt.y,
                    lineH: Math.max(20, first.height - 4)
                }
            }

            // 2) Курсор нижче останнього ряду -> вставка в кінець списку
            var last = items[items.length - 1].item
            if (flowPt.y > last.y + last.height + halfGap) {
                var endPt = chipFlow.mapToItem(constructorRoot, last.x + last.width + 2, last.y + 2)
                return {
                    index: count,
                    hasIndicator: true,
                    lineX: endPt.x,
                    lineY: endPt.y,
                    lineH: Math.max(20, last.height - 4)
                }
            }

            // 3) Збираємо чіпи, у чию вертикальну смугу потрапив курсор
            var rowItems = []
            for (var r = 0; r < items.length; ++r) {
                var c = items[r].item
                if (flowPt.y >= c.y - halfGap && flowPt.y <= c.y + c.height + halfGap)
                    rowItems.push(items[r])
            }

            // Якщо курсор потрапив точно на межу між рядами — обираємо найближчий ряд по Y
            if (rowItems.length === 0) {
                var bestDist = 1e9
                var bestRowY = first.y
                for (var b = 0; b < items.length; ++b) {
                    var cy = items[b].item.y + items[b].item.height * 0.5
                    var d = Math.abs(flowPt.y - cy)
                    if (d < bestDist) {
                        bestDist = d
                        bestRowY = items[b].item.y
                    }
                }
                for (var k = 0; k < items.length; ++k) {
                    if (Math.abs(items[k].item.y - bestRowY) <= 4)
                        rowItems.push(items[k])
                }
            }

            // 4) Усередині знайденого ряду порівнюємо X із серединою кожного чіпа
            for (var m = 0; m < rowItems.length; ++m) {
                var entry = rowItems[m]
                var ci = entry.item
                if (flowPt.x < ci.x + ci.width * 0.5) {
                    var beforePt = chipFlow.mapToItem(constructorRoot, ci.x - 3, ci.y + 2)
                    return {
                        index: entry.idx,
                        hasIndicator: true,
                        lineX: beforePt.x,
                        lineY: beforePt.y,
                        lineH: Math.max(20, ci.height - 4)
                    }
                }
            }

            // Правіше всіх чіпів цього ряду -> вставка одразу після останнього чіпа в цьому ж ряду
            var rowLast = rowItems[rowItems.length - 1]
            var rlItem = rowLast.item
            var afterRowPt = chipFlow.mapToItem(constructorRoot, rlItem.x + rlItem.width + 2, rlItem.y + 2)
            return {
                index: rowLast.idx + 1,
                hasIndicator: true,
                lineX: afterRowPt.x,
                lineY: afterRowPt.y,
                lineH: Math.max(20, rlItem.height - 4)
            }
        }

        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumWidth: 110
        implicitHeight: Math.max(58, zoneCol.implicitHeight + 14)

        radius: constructorRoot.isSolidBar ? 6 : Theme.radiusSm
        color: zoneRoot.isDropTarget
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.13)
            : (constructorRoot.isSolidBar
                ? "transparent"
                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.65))
        border.width: constructorRoot.isSolidBar ? (zoneRoot.isDropTarget ? 1 : 0) : 1
        border.color: zoneRoot.isDropTarget
            ? Theme.accent
            : Qt.rgba(Theme.glassBorder.r, Theme.glassBorder.g, Theme.glassBorder.b, 0.75)

        Behavior on color { ColorAnimation { duration: constructorRoot.animMs } }
        Behavior on border.color { ColorAnimation { duration: constructorRoot.animMs } }

        ColumnLayout {
            id: zoneCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 7
            spacing: 6

            // Мікро-шапка зони
            RowLayout {
                Layout.fillWidth: true
                spacing: 5

                Text {
                    text: constructorRoot.zoneLabel(zoneRoot.zoneKey).toUpperCase()
                    color: zoneRoot.isDropTarget ? Theme.accent : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    font.letterSpacing: 0.5
                }

                Rectangle {
                    visible: !zoneRoot.isEmpty
                    width: Math.max(15, cntTxt.implicitWidth + 6)
                    height: 14
                    radius: 7
                    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)

                    Text {
                        id: cntTxt
                        anchors.centerIn: parent
                        text: String(zoneRoot.modules.length)
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                }

                Item { Layout.fillWidth: true }
            }

            // Порожня зона (акуратна підказка)
            Rectangle {
                visible: zoneRoot.isEmpty
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                radius: Theme.radiusSm
                color: zoneRoot.isDropTarget
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                    : "transparent"
                border.width: 1
                border.color: zoneRoot.isDropTarget
                    ? Theme.accent
                    : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.65)

                Text {
                    anchors.centerIn: parent
                    text: zoneRoot.isDropTarget
                        ? I18n.t("settings.panelconstructor.drop_here")
                        : I18n.t("settings.panelconstructor.zone_empty")
                    color: zoneRoot.isDropTarget ? Theme.accent : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    font.bold: zoneRoot.isDropTarget
                }
            }

            // Горизонтальний потік компактних 1-рядкових чіпів
            Flow {
                id: chipFlow
                visible: !zoneRoot.isEmpty
                Layout.fillWidth: true
                spacing: 5

                Repeater {
                    id: chipRep
                    model: zoneRoot.modules

                    delegate: Rectangle {
                        id: modChip
                        required property var modelData
                        required property int index

                        readonly property var meta: constructorRoot.getMeta(modelData.id)
                        readonly property bool selected: constructorRoot.selectedModuleId === modelData.id
                        readonly property bool beingDragged: constructorRoot._dragging && constructorRoot.dragId === modelData.id
                        readonly property bool hovered: chipMa.containsMouse || rmMa.containsMouse
                        // Суворо незмінна ширина у всіх станах (idle / hover / pressed / selected):
                        // 8 px зліва + іконка/назва + 4 px зазор + фіксований слот 18 px під × + 4 px справа
                        readonly property int fixedWidth: Math.min(chipFlow.width, Math.ceil(chipRow.implicitWidth) + 34)

                        height: 28
                        implicitWidth: fixedWidth
                        width: fixedWidth
                        radius: 14
                        opacity: beingDragged ? 0.32 : 1.0
                        color: selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : (hovered
                                ? Theme.glassCardHover
                                : Qt.rgba(Theme.glassCard.r, Theme.glassCard.g, Theme.glassCard.b, 0.92))
                        border.width: 1
                        border.color: selected
                            ? Theme.accent
                            : (hovered ? Theme.glassBorderHover : Theme.softBorder)

                        Behavior on color { ColorAnimation { duration: constructorRoot.animMs } }
                        Behavior on border.color { ColorAnimation { duration: constructorRoot.animMs } }
                        Behavior on opacity { NumberAnimation { duration: constructorRoot.animMs } }

                        RowLayout {
                            id: chipRow
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Text {
                                text: modChip.meta.icon
                                color: modChip.selected ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }

                            Text {
                                text: modChip.meta.name
                                color: modChip.selected ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                                Layout.maximumWidth: 112
                            }
                        }

                        // Перетягування та вибір по кліку (preventStealing блокує перехоплення Flickable)
                        MouseArea {
                            id: chipMa
                            anchors.fill: parent
                            hoverEnabled: true
                            preventStealing: true
                            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                            property real pressX: 0
                            property real pressY: 0
                            property bool dragged: false

                            onPressed: function(mouse) {
                                pressX = mouse.x
                                pressY = mouse.y
                                dragged = false
                                constructorRoot._chipPressed = true
                            }
                            onPositionChanged: function(mouse) {
                                if (!pressed) return
                                if (!dragged) {
                                    var dx = mouse.x - pressX
                                    var dy = mouse.y - pressY
                                    if (dx * dx + dy * dy > 36) {
                                        dragged = true
                                        var pt = modChip.mapToItem(constructorRoot, mouse.x, mouse.y)
                                        constructorRoot.beginDrag(
                                            modChip.modelData.id,
                                            zoneRoot.zoneKey,
                                            modChip.index,
                                            pt.x, pt.y)
                                    }
                                }
                                if (dragged) {
                                    var pt2 = modChip.mapToItem(constructorRoot, mouse.x, mouse.y)
                                    constructorRoot.updateDrag(pt2.x, pt2.y)
                                }
                            }
                            onReleased: {
                                if (dragged) {
                                    constructorRoot.finishDrag()
                                } else {
                                    constructorRoot._chipPressed = false
                                    constructorRoot.selectedModuleId = modChip.selected
                                        ? "" : modChip.modelData.id
                                }
                                dragged = false
                            }
                            onCanceled: {
                                constructorRoot.cancelDrag()
                                dragged = false
                            }
                        }

                        // Фіксований слот 18×18 під × (ніколи не змінює ширину чіпа; вище по z за drag MouseArea)
                        Rectangle {
                            id: rmBtn
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18
                            height: 18
                            radius: 9
                            z: 10
                            enabled: !constructorRoot._dragging
                            opacity: constructorRoot._dragging
                                ? 0.0
                                : ((modChip.hovered || modChip.selected) ? 1.0 : 0.35)
                            color: rmMa.containsMouse
                                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.22)
                                : "transparent"

                            Behavior on opacity { NumberAnimation { duration: constructorRoot.animMs } }
                            Behavior on color { ColorAnimation { duration: constructorRoot.animMs } }

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: rmMa.containsMouse ? Theme.accentRed : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                id: rmMa
                                anchors.fill: parent
                                hoverEnabled: true
                                preventStealing: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: constructorRoot.removeModule(modChip.modelData.id)
                            }
                        }
                    }
                }
            }
        }
    }

    // ================= Основний вміст конструктора =================
    ColumnLayout {
        id: mainCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 14
        spacing: 12

        // --- 1. Шапка + пілюлі пресетів в один рядок ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Text {
                text: "󰅩"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 15
            }

            Text {
                text: I18n.t("settings.panelconstructor.panel_constructor_lego")
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.bold: true
                font.letterSpacing: 0.4
            }

            Item { Layout.fillWidth: true }

            // Пілюлі готових пресетів без зайвих вкладених рамок
            Row {
                spacing: 4

                Repeater {
                    model: [
                        { key: "Minimal",      labelKey: "settings.panelconstructor.preset_minimal",      icon: "󰒲" },
                        { key: "Classic",      labelKey: "settings.panelconstructor.preset_classic",      icon: "󰕰" },
                        { key: "Cyber",        labelKey: "settings.panelconstructor.preset_cyber",        icon: "󰚩" },
                        { key: "Full Control", labelKey: "settings.panelconstructor.preset_full_control", icon: "󱐋" }
                    ]

                    delegate: Rectangle {
                        id: pBtn
                        required property var modelData
                        readonly property bool active: Config.panelPreset === modelData.key

                        height: 26
                        width: pRow.implicitWidth + 14
                        radius: 13
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                            : (pMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.45))
                        border.width: 1
                        border.color: active
                            ? Theme.accent
                            : (pMa.containsMouse ? Theme.glassBorderHover : "transparent")

                        Behavior on color { ColorAnimation { duration: constructorRoot.animMs } }
                        Behavior on border.color { ColorAnimation { duration: constructorRoot.animMs } }

                        Row {
                            id: pRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                text: pBtn.modelData.icon
                                color: pBtn.active ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Text {
                                text: I18n.t(pBtn.modelData.labelKey)
                                color: pBtn.active ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.bold: pBtn.active
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        MouseArea {
                            id: pMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.applyPanelPreset(pBtn.modelData.key)
                        }
                    }
                }
            }
        }

        // --- 2. Міні-слайдери відступів (2 колонки, без важких коробок) ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 18

            // Між блоками
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: I18n.t("settings.panelconstructor.spacing_between_blocks")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                }

                StyledSlider {
                    Layout.fillWidth: true
                    from: 0; to: 32; stepSize: 1
                    value: Config.panelBlockSpacing
                    onMoved: Config.setProp("Panel.blockSpacing", value)
                }

                Rectangle {
                    width: 42
                    height: 20
                    radius: 10
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)

                    Text {
                        anchors.centerIn: parent
                        text: Config.panelBlockSpacing + " px"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.bold: true
                    }
                }
            }

            // Всередині острівця
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: I18n.t("settings.panelconstructor.padding_inside_the_island")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                }

                StyledSlider {
                    Layout.fillWidth: true
                    from: 0; to: 24; stepSize: 1
                    value: Config.panelIslandSpacing
                    onMoved: Config.setProp("Panel.islandSpacing", value)
                }

                Rectangle {
                    width: 42
                    height: 20
                    radius: 10
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)

                    Text {
                        anchors.centerIn: parent
                        text: Config.panelIslandSpacing + " px"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.bold: true
                    }
                }
            }
        }

        // --- 3. Горизонтальний інтерактивний макет панелі (Live Bar Canvas) ---
        Rectangle {
            id: barCanvas
            Layout.fillWidth: true
            implicitHeight: zonesRow.implicitHeight + 16
            Layout.preferredHeight: implicitHeight
            radius: Theme.radiusMd
            color: constructorRoot.isSolidBar
                ? Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.78)
                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.28)
            border.width: 1
            border.color: constructorRoot.isSolidBar
                ? Theme.glassBorder
                : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.75)

            Behavior on color { ColorAnimation { duration: constructorRoot.animMs } }

            RowLayout {
                id: zonesRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 8
                spacing: constructorRoot.isSolidBar ? 0 : 8

                BarCanvasZone {
                    id: zoneLeft
                    zoneKey: "left"
                    modules: constructorRoot.layout.left
                }

                // Тонкий розділювач у режимі «Суцільна»
                Rectangle {
                    visible: constructorRoot.isSolidBar
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    Layout.topMargin: 6
                    Layout.bottomMargin: 6
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    color: Theme.softBorder
                }

                BarCanvasZone {
                    id: zoneCenter
                    zoneKey: "center"
                    modules: constructorRoot.layout.center
                }

                Rectangle {
                    visible: constructorRoot.isSolidBar
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    Layout.topMargin: 6
                    Layout.bottomMargin: 6
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    color: Theme.softBorder
                }

                BarCanvasZone {
                    id: zoneRight
                    zoneKey: "right"
                    modules: constructorRoot.layout.right
                }
            }
        }

        // --- 4. Єдина компактна панель-інспектор обраного модуля ---
        Rectangle {
            id: inspectorBox
            Layout.fillWidth: true
            readonly property bool hasSelection: constructorRoot.selectedInfo !== null
            implicitHeight: hasSelection ? (inspectorCol.implicitHeight + 20) : 34
            Layout.preferredHeight: implicitHeight
            radius: Theme.radiusSm
            color: hasSelection
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.065)
                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.30)
            border.width: 1
            border.color: hasSelection
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.6)
            clip: true

            Behavior on implicitHeight { NumberAnimation { duration: constructorRoot.animMs; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: constructorRoot.animMs } }
            Behavior on border.color { ColorAnimation { duration: constructorRoot.animMs } }

            // 1-рядкова підказка, коли нічого не вибрано
            RowLayout {
                visible: !inspectorBox.hasSelection
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 8

                Text {
                    text: "󰋼"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                }

                Text {
                    Layout.fillWidth: true
                    text: I18n.t("settings.panelconstructor.inspector_hint")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
            }

            // Інспектор активного модуля
            ColumnLayout {
                id: inspectorCol
                visible: inspectorBox.hasSelection
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 10
                spacing: 9

                readonly property var info: constructorRoot.selectedInfo
                readonly property var mod: info ? info.mod : null
                readonly property string modId: mod ? String(mod.id) : ""
                readonly property var meta: constructorRoot.getMeta(modId)
                readonly property string modZone: info ? info.zone : "left"
                readonly property int modIdx: info ? info.index : 0
                readonly property int modCount: info ? info.count : 0
                readonly property string modSize: mod && mod.size ? String(mod.size) : "normal"
                readonly property string modDisplay: mod && mod.display ? String(mod.display) : "both"
                readonly property int mediaLen: (mod && mod.maxTitleLength !== undefined)
                    ? Number(mod.maxTitleLength) : 28

                // Рядок A: назва модуля + зсув ←/→ + перемикач зони + прибрати
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: inspectorCol.meta.icon
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 15
                    }

                    Text {
                        text: inspectorCol.meta.name
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        text: inspectorCol.meta.desc
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }

                    // Швидкий зсув ← / → усередині зони
                    Row {
                        spacing: 3

                        Rectangle {
                            readonly property bool canMove: inspectorCol.modIdx > 0
                            width: 24; height: 24; radius: 6
                            opacity: canMove ? 1.0 : 0.35
                            color: leftShiftMa.containsMouse && canMove
                                ? Theme.glassCardHover
                                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                            border.width: 1
                            border.color: Theme.softBorder

                            Text {
                                anchors.centerIn: parent
                                text: "←"
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: leftShiftMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: parent.canMove ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    if (parent.canMove)
                                        constructorRoot.reorderModule(inspectorCol.modZone, inspectorCol.modIdx, inspectorCol.modIdx - 1)
                                }
                            }
                        }

                        Rectangle {
                            readonly property bool canMove: inspectorCol.modIdx < inspectorCol.modCount - 1
                            width: 24; height: 24; radius: 6
                            opacity: canMove ? 1.0 : 0.35
                            color: rightShiftMa.containsMouse && canMove
                                ? Theme.glassCardHover
                                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                            border.width: 1
                            border.color: Theme.softBorder

                            Text {
                                anchors.centerIn: parent
                                text: "→"
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: rightShiftMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: parent.canMove ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    if (parent.canMove)
                                        constructorRoot.reorderModule(inspectorCol.modZone, inspectorCol.modIdx, inspectorCol.modIdx + 1)
                                }
                            }
                        }
                    }

                    // Сегментний перемикач зони (Ліво | Центр | Право)
                    Rectangle {
                        height: 24
                        width: zoneSegRow.implicitWidth + 4
                        radius: 6
                        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.65)
                        border.width: 1
                        border.color: Theme.softBorder

                        Row {
                            id: zoneSegRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: ["left", "center", "right"]

                                delegate: Rectangle {
                                    id: zSeg
                                    required property string modelData
                                    readonly property bool active: inspectorCol.modZone === modelData

                                    height: 20
                                    width: zSegTxt.implicitWidth + 12
                                    radius: 4
                                    color: active
                                        ? Theme.accent
                                        : (zSegMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")

                                    Text {
                                        id: zSegTxt
                                        anchors.centerIn: parent
                                        text: constructorRoot.zoneLabel(zSeg.modelData)
                                        color: zSeg.active ? Theme.textDark : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        font.bold: zSeg.active
                                    }

                                    MouseArea {
                                        id: zSegMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!zSeg.active && inspectorCol.modId !== "")
                                                constructorRoot.moveModule(inspectorCol.modId, zSeg.modelData, -1)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Прибрати з панелі
                    Rectangle {
                        height: 24
                        width: rmActionRow.implicitWidth + 12
                        radius: 6
                        color: rmActionMa.containsMouse
                            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                            : "transparent"
                        border.width: 1
                        border.color: rmActionMa.containsMouse ? Theme.accentRed : Theme.softBorder

                        Row {
                            id: rmActionRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                text: "󰅖"
                                color: Theme.accentRed
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Text {
                                text: I18n.t("settings.panelconstructor.remove_from_bar")
                                color: rmActionMa.containsMouse ? Theme.accentRed : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                font.bold: true
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        MouseArea {
                            id: rmActionMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (inspectorCol.modId !== "")
                                    constructorRoot.removeModule(inspectorCol.modId)
                            }
                        }
                    }
                }

                // Рядок B: зрозумілі сегментні перемикачі Розміру та Відображення
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 14

                    // Розмір: Компакт / Норма / Широкий
                    RowLayout {
                        spacing: 6

                        Text {
                            text: I18n.t("settings.panelconstructor.size_label")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                        }

                        Rectangle {
                            height: 26
                            width: sizeSegRow.implicitWidth + 4
                            radius: 6
                            color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.65)
                            border.width: 1
                            border.color: Theme.softBorder

                            Row {
                                id: sizeSegRow
                                anchors.centerIn: parent
                                spacing: 2

                                Repeater {
                                    model: [
                                        { key: "compact",  labelKey: "settings.panelconstructor.size_compact" },
                                        { key: "normal",   labelKey: "settings.panelconstructor.size_normal" },
                                        { key: "expanded", labelKey: "settings.panelconstructor.size_expanded" }
                                    ]

                                    delegate: Rectangle {
                                        id: szSeg
                                        required property var modelData
                                        readonly property bool active: inspectorCol.modSize === modelData.key

                                        height: 22
                                        width: szTxt.implicitWidth + 14
                                        radius: 4
                                        color: active
                                            ? Theme.accent
                                            : (szMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")

                                        Text {
                                            id: szTxt
                                            anchors.centerIn: parent
                                            text: I18n.t(szSeg.modelData.labelKey)
                                            color: szSeg.active ? Theme.textDark : Theme.textSub
                                            font.family: Theme.fontUi
                                            font.pixelSize: 10
                                            font.bold: szSeg.active
                                        }

                                        MouseArea {
                                            id: szMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: constructorRoot.updateModuleProp(inspectorCol.modId, "size", szSeg.modelData.key)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Відображення: Іконка / Текст / Іконка + Текст (без зламаного гліфа ||)
                    RowLayout {
                        spacing: 6

                        Text {
                            text: I18n.t("settings.panelconstructor.display_label")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                        }

                        Rectangle {
                            height: 26
                            width: dispSegRow.implicitWidth + 4
                            radius: 6
                            color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.65)
                            border.width: 1
                            border.color: Theme.softBorder

                            Row {
                                id: dispSegRow
                                anchors.centerIn: parent
                                spacing: 2

                                Repeater {
                                    model: [
                                        { key: "icon", icon: "󰀻", labelKey: "settings.panelconstructor.display_icon" },
                                        { key: "text", icon: "󰊄", labelKey: "settings.panelconstructor.display_text" },
                                        { key: "both", icon: "󰕰", labelKey: "settings.panelconstructor.display_both" }
                                    ]

                                    delegate: Rectangle {
                                        id: dpSeg
                                        required property var modelData
                                        readonly property bool active: inspectorCol.modDisplay === modelData.key

                                        height: 22
                                        width: dpRow.implicitWidth + 14
                                        radius: 4
                                        color: active
                                            ? Theme.accent
                                            : (dpMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")

                                        Row {
                                            id: dpRow
                                            anchors.centerIn: parent
                                            spacing: 4

                                            Text {
                                                text: dpSeg.modelData.icon
                                                color: dpSeg.active ? Theme.textDark : Theme.textMuted
                                                font.family: Theme.fontMono
                                                font.pixelSize: 11
                                                anchors.verticalCenter: parent.verticalCenter
                                            }
                                            Text {
                                                text: I18n.t(dpSeg.modelData.labelKey)
                                                color: dpSeg.active ? Theme.textDark : Theme.textSub
                                                font.family: Theme.fontUi
                                                font.pixelSize: 10
                                                font.bold: dpSeg.active
                                                anchors.verticalCenter: parent.verticalCenter
                                            }
                                        }

                                        MouseArea {
                                            id: dpMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: constructorRoot.updateModuleProp(inspectorCol.modId, "display", dpSeg.modelData.key)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                // Рядок C: специфічні опції Медіаплеєра (лише коли обраний mediaplayer)
                Rectangle {
                    visible: inspectorCol.modId === "mediaplayer"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.7)
                }

                RowLayout {
                    visible: inspectorCol.modId === "mediaplayer"
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: I18n.t("settings.panelconstructor.media")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.bold: true
                    }

                    // Обкладинка
                    Rectangle {
                        readonly property bool active: inspectorCol.mod ? (inspectorCol.mod.showArt !== false) : true
                        height: 24
                        width: artTxt.implicitWidth + 18
                        radius: 12
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                            : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.5)
                        border.width: 1
                        border.color: active ? Theme.accent : Theme.softBorder

                        Text {
                            id: artTxt
                            anchors.centerIn: parent
                            text: I18n.t("settings.panelconstructor.cover_full")
                            color: parent.active ? Theme.accent : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            font.bold: parent.active
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: constructorRoot.updateModuleProp("mediaplayer", "showArt", !parent.active)
                        }
                    }

                    // Виконавець
                    Rectangle {
                        readonly property bool active: inspectorCol.mod ? (inspectorCol.mod.showArtist !== false) : true
                        height: 24
                        width: artistTxt.implicitWidth + 18
                        radius: 12
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                            : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.5)
                        border.width: 1
                        border.color: active ? Theme.accent : Theme.softBorder

                        Text {
                            id: artistTxt
                            anchors.centerIn: parent
                            text: I18n.t("settings.panelconstructor.artist_full")
                            color: parent.active ? Theme.accent : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            font.bold: parent.active
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: constructorRoot.updateModuleProp("mediaplayer", "showArtist", !parent.active)
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Довжина назви: ∞ / 16 / 24 / 32
                    Text {
                        text: I18n.t("settings.panelconstructor.title")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                    }

                    Rectangle {
                        height: 24
                        width: lenSegRow.implicitWidth + 4
                        radius: 6
                        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.65)
                        border.width: 1
                        border.color: Theme.softBorder

                        Row {
                            id: lenSegRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: [
                                    { len: 0,  label: "∞" },
                                    { len: 16, label: "16" },
                                    { len: 24, label: "24" },
                                    { len: 32, label: "32" }
                                ]

                                delegate: Rectangle {
                                    id: lenSeg
                                    required property var modelData
                                    readonly property bool active: inspectorCol.mediaLen === modelData.len

                                    height: 20
                                    width: 26
                                    radius: 4
                                    color: active
                                        ? Theme.accent
                                        : (lenMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")

                                    Text {
                                        anchors.centerIn: parent
                                        text: lenSeg.modelData.label
                                        color: lenSeg.active ? Theme.textDark : Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                        font.bold: lenSeg.active
                                    }

                                    MouseArea {
                                        id: lenMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: constructorRoot.updateModuleProp("mediaplayer", "maxTitleLength", lenSeg.modelData.len)
                                    }
                                }
                            }
                        }
                    }
                }

                // Рядок D: специфічні опції Smart Capsule (лише коли обраний capsule)
                Rectangle {
                    visible: inspectorCol.modId === "capsule"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.7)
                }

                ColumnLayout {
                    visible: inspectorCol.modId === "capsule"
                    Layout.fillWidth: true
                    spacing: 8

                    // Idle mode + Expand trigger
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: I18n.t("settings.panelconstructor.capsule_idle_mode")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }

                        Repeater {
                            model: [
                                { id: "clockMedia", key: "settings.panelconstructor.capsule_mode_clock_media" },
                                { id: "clock",      key: "settings.panelconstructor.capsule_mode_clock" },
                                { id: "media",      key: "settings.panelconstructor.capsule_mode_media" },
                                { id: "autoHide",   key: "settings.panelconstructor.capsule_mode_autohide" }
                            ]
                            delegate: Rectangle {
                                id: idleChip
                                required property var modelData
                                readonly property bool active: Config.capsuleIdleMode === modelData.id
                                height: 22
                                width: idleChipTxt.implicitWidth + 14
                                radius: 11
                                color: active ? Theme.accent : Theme.bgSurface
                                border.width: 1
                                border.color: active ? Theme.accent : Theme.softBorder
                                Text {
                                    id: idleChipTxt
                                    anchors.centerIn: parent
                                    text: I18n.t(idleChip.modelData.key)
                                    color: idleChip.active ? Theme.contrastText(Theme.accent) : Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 10
                                    font.bold: idleChip.active
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Capsule.idleMode", idleChip.modelData.id)
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: I18n.t("settings.panelconstructor.capsule_trigger")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }

                        Repeater {
                            model: [
                                { id: "click", key: "settings.panelconstructor.capsule_trigger_click" },
                                { id: "hover", key: "settings.panelconstructor.capsule_trigger_hover" }
                            ]
                            delegate: Rectangle {
                                id: trigChip
                                required property var modelData
                                readonly property bool active: Config.capsuleExpandTrigger === modelData.id
                                height: 22
                                width: trigChipTxt.implicitWidth + 14
                                radius: 11
                                color: active ? Theme.accent : Theme.bgSurface
                                border.width: 1
                                border.color: active ? Theme.accent : Theme.softBorder
                                Text {
                                    id: trigChipTxt
                                    anchors.centerIn: parent
                                    text: I18n.t(trigChip.modelData.key)
                                    color: trigChip.active ? Theme.contrastText(Theme.accent) : Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 10
                                    font.bold: trigChip.active
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Capsule.expandTrigger", trigChip.modelData.id)
                                }
                            }
                        }
                    }

                    // Weather / Fullscreen / Sources chips
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [
                                { prop: "Capsule.showWeather",          on: Config.capsuleShowWeather,         key: "settings.panelconstructor.capsule_weather" },
                                { prop: "Capsule.showWorkspace",        on: Config.capsuleShowWorkspace,       key: "settings.panelconstructor.capsule_workspace" },
                                { prop: "Capsule.showQuickControls",    on: Config.capsuleShowQuickControls,   key: "settings.panelconstructor.capsule_quick_controls" },
                                { prop: "Capsule.hideInFullscreen",     on: Config.capsuleHideInFullscreen,    key: "settings.panelconstructor.capsule_hide_fs" },
                                { prop: "Capsule.sources.notifications",on: Config.capsuleSourceNotifications, key: "settings.panelconstructor.capsule_src_notif" },
                                { prop: "Capsule.sources.packages",     on: Config.capsuleSourcePackages,      key: "settings.panelconstructor.capsule_src_pkg" },
                                { prop: "Capsule.sources.downloads",    on: Config.capsuleSourceDownloads,     key: "settings.panelconstructor.capsule_src_dl" },
                                { prop: "Capsule.sources.timers",       on: Config.capsuleSourceTimers,        key: "settings.panelconstructor.capsule_src_timer" },
                                { prop: "Capsule.sources.ai",           on: Config.capsuleSourceAi,            key: "settings.panelconstructor.capsule_src_ai" }
                            ]
                            delegate: Rectangle {
                                id: srcChip
                                required property var modelData
                                height: 22
                                width: srcChipTxt.implicitWidth + 16
                                radius: 11
                                color: modelData.on
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                    : Theme.bgSurface
                                border.width: 1
                                border.color: modelData.on ? Theme.accent : Theme.softBorder
                                Text {
                                    id: srcChipTxt
                                    anchors.centerIn: parent
                                    text: I18n.t(srcChip.modelData.key)
                                    color: srcChip.modelData.on ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 10
                                    font.bold: srcChip.modelData.on
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp(srcChip.modelData.prop, !srcChip.modelData.on)
                                }
                            }
                        }
                    }
                }

                // Рядок E: специфічні опції Audio Visualizer (лише коли обраний visualizer)
                Rectangle {
                    visible: inspectorCol.modId === "visualizer"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.7)
                }

                ColumnLayout {
                    visible: inspectorCol.modId === "visualizer"
                    Layout.fillWidth: true
                    spacing: 8

                    // Style chips: Bars / Mirror / Wave
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: I18n.t("settings.notificationspage.style")
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            Layout.preferredWidth: 74
                        }

                        Repeater {
                            model: [
                                { id: "bars",   key: "settings.mediaplayerpage.visualizer_style_bars" },
                                { id: "mirror", key: "settings.mediaplayerpage.visualizer_style_mirror" },
                                { id: "wave",   key: "settings.mediaplayerpage.visualizer_style_wave" }
                            ]
                            delegate: Rectangle {
                                id: vzChip
                                required property var modelData
                                readonly property bool active: Config.barVisualizerStyle === modelData.id
                                height: 22
                                width: vzChipTxt.implicitWidth + 16
                                radius: 11
                                color: active ? Theme.accent : Theme.bgSurface
                                border.width: 1
                                border.color: active ? Theme.accent : Theme.softBorder
                                Text {
                                    id: vzChipTxt
                                    anchors.centerIn: parent
                                    text: I18n.t(vzChip.modelData.key)
                                    color: vzChip.active ? Theme.contrastText(Theme.accent) : Theme.text
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 10
                                    font.bold: vzChip.active
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("BarVisualizer.style", vzChip.modelData.id)
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    // Width slider (60..220 px)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: I18n.t("settings.panelconstructor.visualizer_width")
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            Layout.preferredWidth: 74
                        }

                        Slider {
                            id: vzWidthSlider
                            Layout.fillWidth: true
                            from: 60
                            to: 220
                            stepSize: 5
                            value: Config.barVisualizerWidth
                            onMoved: Config.setProp("BarVisualizer.width", Math.round(value))
                        }

                        Text {
                            text: Config.barVisualizerWidth + " px"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            Layout.preferredWidth: 40
                            horizontalAlignment: Text.AlignRight
                        }
                    }

                    // Toggle chips: Hide when idle & Hide in fullscreen
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [
                                { prop: "BarVisualizer.hideWhenIdle",     on: Config.barVisualizerHideWhenIdle,     key: "settings.panelconstructor.visualizer_hide_idle" },
                                { prop: "BarVisualizer.hideInFullscreen", on: Config.barVisualizerHideInFullscreen, key: "settings.panelconstructor.capsule_hide_fs" }
                            ]
                            delegate: Rectangle {
                                id: vzTog
                                required property var modelData
                                height: 22
                                width: vzTogTxt.implicitWidth + 16
                                radius: 11
                                color: modelData.on
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                    : Theme.bgSurface
                                border.width: 1
                                border.color: modelData.on ? Theme.accent : Theme.softBorder
                                Text {
                                    id: vzTogTxt
                                    anchors.centerIn: parent
                                    text: I18n.t(vzTog.modelData.key)
                                    color: vzTog.modelData.on ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 10
                                    font.bold: vzTog.modelData.on
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp(vzTog.modelData.prop, !vzTog.modelData.on)
                                }
                            }
                        }
                    }
                }

                // Рядок F: специфічні опції Scratchpad Dock (лише коли обраний scratchpad)
                ColumnLayout {
                    visible: constructorRoot.selectedModuleId === "scratchpad"
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: Theme.softBorder
                        opacity: 0.45
                    }

                    // Стиль відображення: Іконки / Компактний + тумблер незапущених слотів
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: I18n.t("settings.panelconstructor.scratchpad_style")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            Layout.preferredWidth: 56
                        }

                        Repeater {
                            model: [
                                { id: "icons",   key: "settings.panelconstructor.scratchpad_style_icons" },
                                { id: "compact", key: "settings.panelconstructor.scratchpad_style_compact" }
                            ]
                            delegate: Rectangle {
                                id: spStyleChip
                                required property var modelData
                                readonly property bool active: Config.scratchpadStyle === modelData.id
                                height: 22
                                width: spStyleTxt.implicitWidth + 16
                                radius: 11
                                color: active ? Theme.accent : Theme.bgSurface
                                border.width: 1
                                border.color: active ? Theme.accent : Theme.softBorder
                                Text {
                                    id: spStyleTxt
                                    anchors.centerIn: parent
                                    text: I18n.t(spStyleChip.modelData.key)
                                    color: spStyleChip.active ? Theme.contrastText(Theme.accent) : Theme.text
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 10
                                    font.bold: spStyleChip.active
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Scratchpad.style", spStyleChip.modelData.id)
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            id: spEmptyToggle
                            visible: Config.scratchpadStyle !== "compact"
                            height: 22
                            width: spEmptyTxt.implicitWidth + 16
                            radius: 11
                            color: Config.scratchpadShowEmptySlots
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : Theme.bgSurface
                            border.width: 1
                            border.color: Config.scratchpadShowEmptySlots ? Theme.accent : Theme.softBorder
                            Text {
                                id: spEmptyTxt
                                anchors.centerIn: parent
                                text: I18n.t("settings.panelconstructor.scratchpad_show_empty")
                                color: Config.scratchpadShowEmptySlots ? Theme.accent : Theme.textSub
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.bold: Config.scratchpadShowEmptySlots
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.setProp("Scratchpad.showEmptySlots", !Config.scratchpadShowEmptySlots)
                            }
                        }
                    }

                    // Компактний список слотів (вкл/викл + команда запуску)
                    Text {
                        text: I18n.t("settings.panelconstructor.scratchpad_slots")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Repeater {
                            model: Config.scratchpadSlots

                            delegate: RowLayout {
                                id: slotEditRow
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 8

                                // Кнопка вкл/викл слота
                                Rectangle {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    radius: 6
                                    color: slotEditRow.modelData.enabled
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                        : Theme.bgSurface
                                    border.width: 1
                                    border.color: slotEditRow.modelData.enabled ? Theme.accent : Theme.softBorder

                                    Text {
                                        anchors.centerIn: parent
                                        text: String(slotEditRow.modelData.icon || "󰏤")
                                        color: slotEditRow.modelData.enabled ? Theme.accent : Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setScratchpadSlotProp(
                                            slotEditRow.modelData.id,
                                            "enabled",
                                            !slotEditRow.modelData.enabled
                                        )
                                    }
                                }

                                Text {
                                    Layout.preferredWidth: 82
                                    text: String(slotEditRow.modelData.label || slotEditRow.modelData.id)
                                    color: slotEditRow.modelData.enabled ? Theme.text : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }

                                TextField {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 26
                                    text: String(slotEditRow.modelData.command || "")
                                    placeholderText: I18n.t("settings.panelconstructor.scratchpad_cmd_placeholder")
                                    placeholderTextColor: Theme.textMuted
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    leftPadding: 8
                                    rightPadding: 8
                                    topPadding: 3
                                    bottomPadding: 3
                                    background: Rectangle {
                                        radius: 6
                                        color: Theme.bgSurface
                                        border.width: 1
                                        border.color: parent.activeFocus ? Theme.accent : Theme.softBorder
                                    }
                                    onEditingFinished: {
                                        if (text.trim() !== String(slotEditRow.modelData.command || "")) {
                                            Config.setScratchpadSlotProp(slotEditRow.modelData.id, "command", text.trim())
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // --- 5. Док доступних (вимкнених) модулів ---
        Rectangle {
            id: dockBox
            Layout.fillWidth: true
            readonly property bool dropRemoveHover: constructorRoot._dragging && constructorRoot.dragTargetZone === "disabled"
            readonly property bool hasDisabled: constructorRoot.layout.disabled && constructorRoot.layout.disabled.length > 0
            implicitHeight: dockRow.implicitHeight + 12
            Layout.preferredHeight: implicitHeight
            radius: Theme.radiusSm
            color: dropRemoveHover
                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.12)
                : "transparent"
            border.width: dropRemoveHover ? 1 : 0
            border.color: Theme.accentRed

            RowLayout {
                id: dockRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 10

                Text {
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: 5
                    text: dockBox.dropRemoveHover
                        ? I18n.t("settings.panelconstructor.drop_to_remove")
                        : I18n.t("settings.panelconstructor.add_module")
                    color: dockBox.dropRemoveHover ? Theme.accentRed : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                }

                Text {
                    visible: !dockBox.hasDisabled && !dockBox.dropRemoveHover
                    Layout.alignment: Qt.AlignVCenter
                    text: I18n.t("settings.panelconstructor.all_modules_are_active_on_the_panel")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                }

                Flow {
                    visible: dockBox.hasDisabled
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: constructorRoot.layout.disabled

                        delegate: Rectangle {
                            id: dockChip
                            required property var modelData
                            readonly property var meta: constructorRoot.getMeta(modelData.id)
                            readonly property bool beingDragged: constructorRoot._dragging && constructorRoot.dragId === modelData.id

                            readonly property int fixedWidth: Math.ceil(dockChipRow.implicitWidth) + 16
                            height: 26
                            implicitWidth: fixedWidth
                            width: fixedWidth
                            radius: 13
                            opacity: beingDragged ? 0.3 : 1.0
                            color: dockMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.5)
                            border.width: 1
                            border.color: dockMa.containsMouse ? Theme.accent : Theme.softBorder

                            Behavior on color { ColorAnimation { duration: constructorRoot.animMs } }
                            Behavior on border.color { ColorAnimation { duration: constructorRoot.animMs } }

                            Row {
                                id: dockChipRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: "+"
                                    color: dockMa.containsMouse ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    text: dockChip.meta.icon
                                    color: dockMa.containsMouse ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    text: dockChip.meta.name
                                    color: dockMa.containsMouse ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: dockMa
                                anchors.fill: parent
                                hoverEnabled: true
                                preventStealing: true
                                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                                property real pressX: 0
                                property real pressY: 0
                                property bool dragged: false

                                onPressed: function(mouse) {
                                    pressX = mouse.x
                                    pressY = mouse.y
                                    dragged = false
                                    constructorRoot._chipPressed = true
                                }
                                onPositionChanged: function(mouse) {
                                    if (!pressed) return
                                    if (!dragged) {
                                        var dx = mouse.x - pressX
                                        var dy = mouse.y - pressY
                                        if (dx * dx + dy * dy > 36) {
                                            dragged = true
                                            var pt = dockChip.mapToItem(constructorRoot, mouse.x, mouse.y)
                                            constructorRoot.beginDrag(dockChip.modelData.id, "disabled", -1, pt.x, pt.y)
                                        }
                                    }
                                    if (dragged) {
                                        var pt2 = dockChip.mapToItem(constructorRoot, mouse.x, mouse.y)
                                        constructorRoot.updateDrag(pt2.x, pt2.y)
                                    }
                                }
                                onReleased: {
                                    if (dragged) {
                                        constructorRoot.finishDrag()
                                    } else {
                                        constructorRoot._chipPressed = false
                                        constructorRoot.addModule(dockChip.modelData.id)
                                    }
                                    dragged = false
                                }
                                onCanceled: {
                                    constructorRoot.cancelDrag()
                                    dragged = false
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ================= Яскрава вертикальна лінія-індикатор місця вставки =================
    Rectangle {
        id: dropIndicator
        visible: constructorRoot._dragging && constructorRoot.dropLineVisible
        z: 180
        x: constructorRoot.dropLineX
        y: constructorRoot.dropLineY
        width: 3
        height: constructorRoot.dropLineH
        radius: 2
        color: Theme.accent
    }

    // ================= Напівпрозорий Ghost-чіп під курсором =================
    Rectangle {
        id: dragGhost
        visible: constructorRoot._dragging
        z: 200
        readonly property var meta: constructorRoot.getMeta(constructorRoot.dragId)

        x: constructorRoot.dragLocalX - width * 0.5
        y: constructorRoot.dragLocalY - height * 0.5
        width: ghostRow.implicitWidth + 20
        height: 30
        radius: 15
        scale: 1.04
        color: Theme.glassPopupSolid
        border.width: 1.5
        border.color: constructorRoot.dragTargetZone === "disabled" ? Theme.accentRed : Theme.accent

        Row {
            id: ghostRow
            anchors.centerIn: parent
            spacing: 6

            Text {
                text: dragGhost.meta.icon
                color: constructorRoot.dragTargetZone === "disabled" ? Theme.accentRed : Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 12
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: dragGhost.meta.name
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
