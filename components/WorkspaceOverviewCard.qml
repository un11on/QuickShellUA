import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import "."

// ============================================================================
// WorkspaceOverviewCard — картка одного робочого столу в компактному Overview.
//
// Показує номер/назву столу, монітор, кількість вікон і реальні прев'ю вікон.
// Картка є ціллю drag & drop: при перетягуванні вікна підсвічується і приймає
// drop у WorkspaceOverview.
//
// Усі кольори — похідні від Theme/Config. Картка не надсилає жодних команд
// Hyprland: активація відбувається лише через явні сигнали кліку.
// ============================================================================

Item {
    id: root

    // ---------- Вхідні дані ----------
    required property var workspace            // HyprlandWorkspace
    required property string workspaceName
    required property int cardIndex
    required property real cardWidth
    required property real cardHeight
    required property bool shown
    required property bool selected
    required property bool activeWorkspace
    required property bool overviewVisible
    required property bool dragMode
    required property string dragSourceAddress
    required property bool isDropTarget
    required property int windowRevision

    // ---------- Сигнали ----------
    signal cardHovered()
    signal workspaceActivated()
    signal windowActivated(var toplevel)
    signal windowDragStarted(var toplevel)
    signal windowDragMoved(real sceneX, real sceneY)
    signal windowDragFinished(real sceneX, real sceneY)
    signal windowDragCanceled()

    width: root.cardWidth
    height: root.cardHeight

    property bool hovered: false

    readonly property var windowModel: root.workspace
        ? root.workspace.toplevels : null
    readonly property int windowCount: {
        root.windowRevision
        if (!root.workspace || !root.workspace.toplevels)
            return 0
        var v = root.workspace.toplevels.values
        return v ? v.length : 0
    }

    // Показуємо стільки мініатюр, скільки реально читаються в компактній
    // картці. Решта позначається бейджем +N, щоб прев'ю не перетворювалися
    // на нерозбірливі пікселі й не виходили за межі картки.
    readonly property int maxVisibleWindows: root.width < 244
        ? 4 : (root.width < 280 ? 6 : 8)
    readonly property int visibleWindowCount: Math.min(
        root.windowCount, root.maxVisibleWindows)
    readonly property int hiddenWindowCount: Math.max(
        0, root.windowCount - root.visibleWindowCount)

    readonly property string monitorName: root.workspace && root.workspace.monitor
        ? String(root.workspace.monitor.name || "") : ""

    readonly property bool numericName: /^[0-9]+$/.test(root.workspaceName)
    readonly property string badgeText: {
        var n = String(root.workspaceName || "")
        if (n === "")
            return "?"
        if (root.numericName)
            return n.length > 3 ? n.substring(0, 3) : n
        return n.substring(0, 2).toUpperCase()
    }
    readonly property string titleText: {
        var n = String(root.workspaceName || "")
        if (n === "")
            return I18n.t("workspaceoverviewcard.workspace")
        if (root.numericName)
            return I18n.t("workspaceoverviewcard.workspace_title", { name: n })
        return n.toUpperCase()
    }

    // ---------- Внутрішня геометрія ----------
    readonly property real pad: Math.round(Math.max(9, Math.min(14, root.width * 0.045)))
    readonly property real headerH: Math.round(Math.max(44, Math.min(54, root.height * 0.22)))
    readonly property real innerW: Math.max(40, root.width - root.pad * 2)
    readonly property real innerH: Math.max(36, root.height - root.headerH - root.pad * 2)
    readonly property real tileGap: Math.round(Math.max(4, Math.min(9, root.width * 0.026)))

    readonly property var tileLayout: root._computeTiles(
        root.visibleWindowCount, root.innerW, root.innerH, root.tileGap)

    // Гарантовано вписує сітку прев'ю у внутрішню область картки.
    function _computeTiles(n, W, H, gap) {
        if (n <= 0)
            return { cols: 0, rows: 0, cw: 0, ch: 0, gw: 0, gh: 0, gap: gap }

        var target = 1.62
        var best = null
        for (var cols = 1; cols <= n; ++cols) {
            var rows = Math.ceil(n / cols)
            var cellW = (W - (cols - 1) * gap) / cols
            var cellH = (H - (rows - 1) * gap) / rows
            if (cellW < 12 || cellH < 10)
                continue

            // Площа реального зображення (aspect fit) — за нею обираємо сітку.
            var iw = Math.min(cellW, cellH * target)
            var ih = iw / target
            var score = iw * ih
            if (!best || score > best.score + 0.5) {
                best = {
                    cols: cols,
                    rows: rows,
                    cw: cellW,
                    ch: cellH,
                    gap: gap,
                    score: score
                }
            }
        }

        if (!best) {
            // Резервний варіант для дуже щільної сітки: зменшуємо проміжки,
            // щоб сумарний розмір гарантовано не перевищував W/H.
            var cols2 = Math.max(1, Math.min(n,
                Math.round(Math.sqrt(n * W / Math.max(1, H)))))
            var rows2 = Math.ceil(n / cols2)
            var gx = cols2 > 1
                ? Math.min(gap, Math.max(1, Math.floor(W * 0.08 / (cols2 - 1)))) : 0
            var gy = rows2 > 1
                ? Math.min(gap, Math.max(1, Math.floor(H * 0.08 / (rows2 - 1)))) : 0
            best = {
                cols: cols2,
                rows: rows2,
                cw: Math.max(1, (W - (cols2 - 1) * gx) / cols2),
                ch: Math.max(1, (H - (rows2 - 1) * gy) / rows2),
                gap: Math.min(gx, gy),
                score: 0
            }
        }

        best.gw = best.cols * best.cw + (best.cols - 1) * best.gap
        best.gh = best.rows * best.ch + (best.rows - 1) * best.gap
        return best
    }

    function _tilePosition(i) {
        var l = root.tileLayout
        if (!l || l.cols <= 0)
            return { x: 0, y: 0 }
        var col = i % l.cols
        var row = Math.floor(i / l.cols)
        var inRow = Math.min(l.cols, root.visibleWindowCount - row * l.cols)
        var rowW = inRow * l.cw + (inRow - 1) * l.gap
        var x0 = root.pad + (root.innerW - l.gw) / 2
        var y0 = root.headerH + root.pad + (root.innerH - l.gh) / 2
        return {
            x: x0 + col * (l.cw + l.gap) + (l.gw - rowW) / 2,
            y: y0 + row * (l.ch + l.gap)
        }
    }

    function _pluralWindows(n) {
        return I18n.plural("workspaceoverview.window_count",
                           Math.max(0, Number(n) || 0))
    }

    // ---------- Фон ----------
    Rectangle {
        id: cardBg
        anchors.fill: parent
        radius: Theme.radiusLg
        color: root.isDropTarget
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
            : (root.activeWorkspace
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                : (root.selected
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.055)
                    : (root.hovered ? Theme.glassCardHover : Theme.glassCard)))
        border.width: (root.activeWorkspace || root.isDropTarget) ? 2 : 1
        border.color: root.isDropTarget
            ? Theme.accentHover
            : (root.activeWorkspace
                ? Theme.accent
                : (root.selected
                    ? Theme.glassBorderFocus
                    : (root.hovered ? Theme.glassBorderHover : Theme.glassBorder)))

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.width { NumberAnimation { duration: Theme.animFast } }
    }

    // Тематичний градієнт поверх фону картки (не перекриває прев'ю).
    GradientBg {
        anchors.fill: parent
        enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
        intensity: Theme.cfgGradientIntensity
        target: "surf"
        solidColor: "transparent"
        radius: Theme.radiusLg
        border.width: 0
        opacity: 0.22
    }

    // Акцентна смуга зверху для активного столу.
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: 1
        anchors.leftMargin: root.width * 0.18
        anchors.rightMargin: root.width * 0.18
        height: 2
        radius: 1
        color: Theme.accent
        opacity: root.activeWorkspace ? 0.95 : 0.0
        Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
    }

    ThemeBorderGlow {
        anchors.fill: parent
        radius: Theme.radiusLg
        active: root.activeWorkspace || root.isDropTarget
        hovered: root.hovered
        glowColor: root.isDropTarget ? Theme.accentHover : Theme.accent
    }

    // ---------- Клік по картці (під прев'ю, щоб не перехоплювати вікна) ----------
    MouseArea {
        id: cardClick
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        preventStealing: true

        onEntered: {
            root.hovered = true
            root.cardHovered()
        }
        onExited: root.hovered = false
        onClicked: root.workspaceActivated()
    }

    // ---------- Заголовок ----------
    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.headerH
        z: 2

        Rectangle {
            id: badge
            anchors.left: parent.left
            anchors.leftMargin: root.pad
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(30, Math.min(38, root.headerH - 10))
            height: width
            radius: Theme.radiusSm
            color: root.activeWorkspace
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                : Theme.glassCardActive
            border.width: 1
            border.color: root.activeWorkspace ? Theme.accent : Theme.glassBorder

            Behavior on color { ColorAnimation { duration: Theme.animFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

            Text {
                anchors.centerIn: parent
                text: root.badgeText
                color: root.activeWorkspace ? Theme.accent : Theme.text
                font.pixelSize: Math.round(badge.width
                    * (root.badgeText.length > 2 ? 0.34 : 0.44))
                font.bold: true
                font.family: Theme.fontMono
                elide: Text.ElideRight
                width: parent.width - 6
                horizontalAlignment: Text.AlignHCenter
            }
        }

        Column {
            anchors.left: badge.right
            anchors.leftMargin: 9
            anchors.right: countBadge.left
            anchors.rightMargin: 7
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Text {
                width: parent.width
                text: root.titleText
                color: root.activeWorkspace ? Theme.accent : Theme.text
                font.pixelSize: Math.round(Math.max(11, Math.min(14, root.width * 0.045)))
                font.bold: true
                font.family: Theme.fontMono
                elide: Text.ElideRight
            }

            Row {
                width: parent.width
                spacing: 5

                Rectangle {
                    width: 5
                    height: 5
                    radius: 2.5
                    color: Theme.accent
                    visible: root.activeWorkspace
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    width: parent.width - (root.activeWorkspace ? 10 : 0)
                    text: {
                        if (root.activeWorkspace) {
                            return root.monitorName !== ""
                                ? I18n.t("workspaceoverviewcard.active_with_monitor", {
                                    monitor: root.monitorName
                                })
                                : I18n.t("workspaceoverviewcard.active")
                        }
                        return root.monitorName !== ""
                            ? I18n.t("workspaceoverviewcard.windows_with_monitor", {
                                windows: root._pluralWindows(root.windowCount),
                                monitor: root.monitorName
                            })
                            : root._pluralWindows(root.windowCount)
                    }
                    color: root.activeWorkspace ? Theme.accent : Theme.textMuted
                    font.pixelSize: 9
                    font.family: Theme.fontMono
                    elide: Text.ElideRight
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }

        Rectangle {
            id: countBadge
            anchors.right: parent.right
            anchors.rightMargin: root.pad
            anchors.verticalCenter: parent.verticalCenter
            width: countRow.implicitWidth + 14
            height: 21
            radius: 6
            color: Qt.rgba(Theme.glassCard.r, Theme.glassCard.g,
                Theme.glassCard.b, 0.7)
            border.width: 1
            border.color: root.windowCount > 0
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                : Theme.glassBorder

            Row {
                id: countRow
                anchors.centerIn: parent
                spacing: 4

                Text {
                    text: "\uf2d0"
                    color: root.windowCount > 0 ? Theme.accent : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    text: String(root.windowCount)
                    color: root.windowCount > 0 ? Theme.textSub : Theme.textMuted
                    font.pixelSize: 10
                    font.bold: true
                    font.family: Theme.fontMono
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }

    // ---------- Прев'ю вікон ----------
    Item {
        id: windowsHost
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: header.bottom
        anchors.bottom: parent.bottom
        z: 3
        clip: true

        Repeater {
            model: root.visibleWindowCount

            delegate: Item {
                id: tileSlot
                readonly property int windowIndex: index
                readonly property var windowData: {
                    root.windowRevision
                    var model = root.windowModel
                    if (!model || !model.values)
                        return null
                    return model.values[windowIndex] || null
                }

                width: root.tileLayout.cw
                height: root.tileLayout.ch
                x: root._tilePosition(windowIndex).x
                y: root._tilePosition(windowIndex).y - root.headerH

                WorkspaceOverviewThumbnail {
                    id: thumb

                    x: 0
                    y: 0
                    toplevel: tileSlot.windowData
                    workspaceName: root.workspaceName
                    workspaceFocused: root.activeWorkspace
                    overviewVisible: root.overviewVisible
                    dragMode: root.dragMode
                    isDragSource: root.dragMode && root.dragSourceAddress !== ""
                        && tileSlot.windowData
                        && root.dragSourceAddress === String(tileSlot.windowData.address || "")
                    cellWidth: tileSlot.width
                    cellHeight: tileSlot.height

                    onActivated: root.windowActivated(thumb.toplevel)
                    onDragStarted: root.windowDragStarted(thumb.toplevel)
                    onDragMoved: function(sceneX, sceneY) {
                        root.windowDragMoved(sceneX, sceneY)
                    }
                    onDragFinished: function(sceneX, sceneY) {
                        root.windowDragFinished(sceneX, sceneY)
                    }
                    onDragCanceled: root.windowDragCanceled()
                }
            }
        }

        // Порожній стіл.
        Item {
            anchors.fill: parent
            visible: root.windowCount === 0

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - root.pad * 2,
                    Math.max(110, parent.width * 0.74))
                height: Math.min(parent.height - root.pad * 2,
                    Math.max(64, parent.height * 0.6))
                radius: Theme.radiusMd
                color: Qt.rgba(Theme.glassCard.r, Theme.glassCard.g,
                    Theme.glassCard.b, 0.22)
                border.width: 1
                border.color: Qt.rgba(Theme.glassBorder.r, Theme.glassBorder.g,
                    Theme.glassBorder.b, 0.45)

                Column {
                    anchors.centerIn: parent
                    spacing: 6

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "\uf2d0"
                        color: Theme.textMuted
                        opacity: 0.75
                        font.family: Theme.fontMono
                        font.pixelSize: Math.round(Math.max(18,
                            Math.min(30, root.width * 0.065)))
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: I18n.t("workspaceoverviewcard.empty_workspace")
                        color: Theme.textMuted
                        font.pixelSize: Math.round(Math.max(8,
                            Math.min(11, root.width * 0.026)))
                        font.family: Theme.fontMono
                    }
                }
            }
        }

        // Індикатор прихованих вікон (показуються лише читабельні мініатюри).
        Rectangle {
            visible: root.hiddenWindowCount > 0
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: root.pad
            anchors.bottomMargin: root.pad
            width: hiddenText.implicitWidth + 14
            height: 20
            radius: 6
            color: Theme.glassPopupSolid
            border.width: 1
            border.color: Theme.glassBorder
            z: 5

            Text {
                id: hiddenText
                anchors.centerIn: parent
                text: "+" + root.hiddenWindowCount
                color: Theme.textSub
                font.pixelSize: 9
                font.bold: true
                font.family: Theme.fontMono
            }
        }
    }

    // ---------- Підсвітка drop-цілі ----------
    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusLg
        color: root.isDropTarget
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
            : "transparent"
        border.width: root.isDropTarget ? 2 : 0
        border.color: Theme.accentHover
        opacity: root.isDropTarget ? 1.0 : 0.0
        z: 4

        Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

        Rectangle {
            anchors.centerIn: parent
            width: dropText.implicitWidth + 26
            height: 30
            radius: Theme.radiusSm
            color: Theme.glassPopupSolid
            border.width: 1
            border.color: Theme.accentHover
            visible: root.isDropTarget

            Text {
                id: dropText
                anchors.centerIn: parent
                text: I18n.t("workspaceoverviewcard.move_here")
                color: Theme.accentHover
                font.pixelSize: 10
                font.bold: true
                font.family: Theme.fontMono
            }
        }
    }

    // ---------- Анімація появи / hover ----------
    opacity: root.shown ? 1.0 : 0.0
    scale: root.shown
        ? (root.isDropTarget ? 1.012 : (root.hovered ? 1.006 : 1.0))
        : 0.96
    transformOrigin: Item.Center

    Behavior on opacity {
        NumberAnimation {
            duration: Theme.animEnabled
                ? Math.max(120, Theme.animDurFor("window", 210)) : 0
            easing.type: Theme.easingStandard
        }
    }
    Behavior on scale {
        NumberAnimation {
            duration: Theme.animEnabled
                ? Math.max(90, Theme.animDurFor("element", 150)) : 0
            easing.type: Theme.easingStandard
        }
    }
}
