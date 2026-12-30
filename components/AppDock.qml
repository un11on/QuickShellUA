import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "."

// ============================================================================
// AppDock — нативний нижній док для Hyprland.
//
// Бюджет продуктивності (0.0% idle CPU/GPU):
//   • Завантажується лише через IdleLazyLoader при Config.dockEnabled === true.
//   • Модель елементів оновлюється строго подієво через DockService/HyprService.
//   • Анімація збільшення іконок активна лише поки курсор усередині доку.
//   • У прихованому стані й у простої: 0 активних анімацій і 0 таймерів.
//   • Чесна непрозорість (Theme.glassPopupSolid, alpha = 1.0 при 1.00),
//     1px роздільники через DisplayScaleService.hairline, HiDPI/мультимонітор.
// ============================================================================
Item {
    id: appDockRoot

    visible: false
    width: 0
    height: 0

    property bool forceShown: false
    property bool forceHidden: false
    property int _stateRev: 0

    readonly property var targetScreens: {
        const screens = Quickshell.screens || []
        if (screens.length === 0)
            return []
        const mode = Config.dockMonitorMode
        if (mode === "all")
            return screens

        if (mode === "primary") {
            const primName = Config.monitorsMultiMonitorMode ? String(Config.monitorsPrimary || "") : ""
            if (primName !== "") {
                for (let i = 0; i < screens.length; ++i) {
                    if (screens[i] && screens[i].name === primName)
                        return [screens[i]]
                }
            }
            if (PanelController.panelScreen)
                return [PanelController.panelScreen]
            return [screens[0]]
        }

        // "active" (за замовчуванням)
        const focused = Hyprland.focusedMonitor
        if (focused && focused.name) {
            for (let j = 0; j < screens.length; ++j) {
                if (screens[j] && screens[j].name === focused.name)
                    return [screens[j]]
            }
        }
        if (PanelController.panelScreen)
            return [PanelController.panelScreen]
        return [screens[0]]
    }

    readonly property bool anyRevealed: {
        const _r = appDockRoot._stateRev
        const inst = dockVariants.instances || []
        for (let i = 0; i < inst.length; ++i) {
            if (inst[i] && inst[i].revealed)
                return true
        }
        return false
    }

    readonly property bool anyShouldDodge: {
        const _r = appDockRoot._stateRev
        const inst = dockVariants.instances || []
        if (inst.length === 0)
            return DockService.shouldDodge
        for (let i = 0; i < inst.length; ++i) {
            if (inst[i] && inst[i].screenShouldDodge)
                return true
        }
        return false
    }

    readonly property var activeScreenNames: {
        const _r = appDockRoot._stateRev
        const inst = dockVariants.instances || []
        const out = []
        for (let i = 0; i < inst.length; ++i) {
            if (inst[i] && inst[i].screen && inst[i].screen.name)
                out.push(String(inst[i].screen.name))
        }
        return out
    }

    function show() {
        appDockRoot.forceHidden = false
        appDockRoot.forceShown = true
        appDockRoot._stateRev++
        return true
    }

    function hide() {
        appDockRoot.forceShown = false
        appDockRoot.forceHidden = true
        const inst = dockVariants.instances || []
        for (let i = 0; i < inst.length; ++i) {
            if (inst[i])
                inst[i].forceCollapse()
        }
        appDockRoot._stateRev++
        return false
    }

    function toggle() {
        if (appDockRoot.anyRevealed)
            return appDockRoot.hide()
        return appDockRoot.show()
    }

    // При перемиканні режиму видимості скидаємо ручні IPC-перевизначення
    Connections {
        target: Config
        function onDockVisibilityModeChanged() {
            appDockRoot.forceShown = false
            appDockRoot.forceHidden = false
            appDockRoot._stateRev++
        }
    }

    Variants {
        id: dockVariants
        model: appDockRoot.targetScreens

        delegate: PanelWindow {
            id: dockWin

            required property var modelData
            screen: modelData

            // --- Per-screen HiDPI tokens (DisplayScaleService) ---
            readonly property real screenDpr: DisplayScaleService.dprFor(dockWin.screen)
            readonly property real hairline: DisplayScaleService.hairline(dockWin.screenDpr)
            readonly property real uiScale: DisplayScaleService.uiScale(dockWin.screen)
            readonly property real radiusScale: DisplayScaleService.radiusScale(dockWin.screen)
            readonly property int renderType: DisplayScaleService.textRenderTypeFor(dockWin.screen)

            // --- Geometry tokens ---
            readonly property int baseIconSize: Math.max(28, Math.round(Config.dockIconSize * dockWin.uiScale))
            readonly property real maxMagScale: Config.dockMagnificationEnabled ? Config.dockMagnificationScale : 1.0
            readonly property int magHeadroom: Config.dockMagnificationEnabled
                ? Math.max(6, Math.ceil(dockWin.baseIconSize * (dockWin.maxMagScale - 1.0)) + 6)
                : 4
            readonly property int iconGap: Math.round(6 * dockWin.uiScale)
            readonly property int pillPadH: Math.round(10 * dockWin.uiScale)
            readonly property int pillPadTop: Math.round(7 * dockWin.uiScale)
            readonly property int pillPadBottom: Math.round(5 * dockWin.uiScale)
            readonly property int indicatorSpace: Config.dockShowIndicators ? 8 : 2
            readonly property int pillHeight: dockWin.baseIconSize + dockWin.pillPadTop + dockWin.pillPadBottom + dockWin.indicatorSpace
            readonly property bool isAttached: Config.dockStyle === "attached"
            readonly property int bottomMarginEff: dockWin.isAttached ? 0 : Config.dockBottomMargin
            readonly property bool topBarAtBottom: PanelController.panelPosition === "bottom" && !PanelController.autoHideEnabled
            readonly property int bottomBarClearance: (dockWin.topBarAtBottom && Config.dockVisibilityMode !== "always")
                ? PanelController.barOccupiedThickness
                : 0
            readonly property int sideBarClearance: (PanelController.isVertical && !PanelController.autoHideEnabled)
                ? PanelController.barOccupiedThickness
                : 0
            readonly property int pillRadius: Math.min(Math.round(16 * dockWin.radiusScale), Math.floor(dockWin.pillHeight * 0.5))

            readonly property var pinnedList: DockService.pinnedItems || []
            readonly property var runningList: Config.dockShowRunningApps ? (DockService.runningOnlyItems || []) : []
            readonly property bool showLauncher: Config.dockShowLauncherButton
            readonly property bool hasAnyApps: dockWin.pinnedList.length > 0 || dockWin.runningList.length > 0
            readonly property bool showLauncherDivider: dockWin.showLauncher && dockWin.hasAnyApps
            readonly property bool showRunningDivider: dockWin.pinnedList.length > 0 && dockWin.runningList.length > 0

            // Статичні координати центрів іконок для безджиттерного параболічного збільшення
            readonly property int dividerSlotW: Math.round(12 * dockWin.uiScale)
            readonly property int launcherStartX: 0
            readonly property int pinnedStartX: (dockWin.showLauncher ? (dockWin.baseIconSize + dockWin.iconGap) : 0)
                + (dockWin.showLauncherDivider ? dockWin.dividerSlotW : 0)
            readonly property int runningStartX: dockWin.pinnedStartX
                + dockWin.pinnedList.length * (dockWin.baseIconSize + dockWin.iconGap)
                + (dockWin.showRunningDivider ? dockWin.dividerSlotW : 0)

            readonly property int restRowWidth: {
                let w = 0
                let slots = 0
                if (dockWin.showLauncher) slots++
                slots += dockWin.pinnedList.length + dockWin.runningList.length
                if (slots > 0)
                    w += slots * dockWin.baseIconSize + Math.max(0, slots - 1) * dockWin.iconGap
                if (dockWin.showLauncherDivider) w += dockWin.dividerSlotW + dockWin.iconGap
                if (dockWin.showRunningDivider) w += dockWin.dividerSlotW + dockWin.iconGap
                return Math.max(dockWin.baseIconSize, w)
            }
            readonly property int magExpandPad: Config.dockMagnificationEnabled
                ? Math.ceil(dockWin.baseIconSize * (dockWin.maxMagScale - 1.0) * 2.4)
                : 0
            readonly property int screenLogicalW: {
                const sw = (dockWin.screen && dockWin.screen.width > 0)
                    ? Number(dockWin.screen.width) : 1600
                // When TopBar is docked on left/right, reserve symmetric horizontal clearance so
                // the bottom-centered dock never overlaps the vertical bar.
                return dockWin.sideBarClearance > 0
                    ? Math.max(240, sw - dockWin.sideBarClearance * 2 - 16)
                    : sw
            }

            // --- Interactive & visibility state ---
            property bool edgeHovered: false
            property bool hoverRevealed: false
            property bool pointerInsideDock: false
            property real pointerX: -1
            property string hoveredTooltipText: ""
            property Item hoveredTooltipAnchor: null

            property bool contextMenuOpen: false
            property var contextItem: null
            property Item contextAnchorItem: null

            readonly property bool screenShouldDodge: DockService.shouldDodgeForScreen(
                dockWin.screen,
                dockWin.restRowWidth + dockWin.pillPadH * 2,
                dockWin.pillHeight
            )

            function _clearStuckHover() {
                showDelayTimer.stop()
                hideDelayTimer.stop()
                dockWin.edgeHovered = false
                if (!dockWin.contextMenuOpen && !dockHoverHandler.hovered) {
                    dockWin.hoverRevealed = false
                    dockWin.pointerInsideDock = false
                    dockWin.pointerX = -1
                    dockWin.hoveredTooltipText = ""
                    dockWin.hoveredTooltipAnchor = null
                }
            }

            onScreenShouldDodgeChanged: {
                appDockRoot._stateRev++
                if (dockWin.screenShouldDodge) {
                    appDockRoot.forceShown = false
                    dockWin._clearStuckHover()
                }
            }

            readonly property bool baseVisible: {
                if (appDockRoot.forceHidden)
                    return false
                if (appDockRoot.forceShown)
                    return true
                if (Config.dockVisibilityMode === "always")
                    return true
                if (Config.dockVisibilityMode === "dodge")
                    return !dockWin.screenShouldDodge
                return false
            }

            onBaseVisibleChanged: {
                appDockRoot._stateRev++
                if (!dockWin.baseVisible)
                    dockWin._clearStuckHover()
            }

            readonly property bool revealed: dockWin.baseVisible || dockWin.hoverRevealed || dockWin.contextMenuOpen

            onRevealedChanged: {
                appDockRoot._stateRev++
                if (!revealed) {
                    dockWin.edgeHovered = false
                    dockWin.pointerInsideDock = false
                    dockWin.pointerX = -1
                    dockWin.hoveredTooltipText = ""
                    dockWin.hoveredTooltipAnchor = null
                }
            }

            // Якщо користувач переключився на вікно браузера/терміналу, а Wayland не доставив
            // hover-exit при швидкому виведенні курсора — гарантовано скидаємо залиплий hover.
            Connections {
                target: HyprService
                function onActiveWindowUpdated() {
                    if (dockWin.screenShouldDodge && !dockWin.baseVisible)
                        dockWin._clearStuckHover()
                }
            }

            function forceCollapse() {
                showDelayTimer.stop()
                hideDelayTimer.stop()
                dockWin.closeContextMenu()
                dockWin.hoverRevealed = false
                dockWin.pointerInsideDock = false
                dockWin.pointerX = -1
                dockWin.hoveredTooltipText = ""
                dockWin.hoveredTooltipAnchor = null
            }

            function openContextMenu(itemData, anchorItem) {
                if (!itemData || !anchorItem)
                    return
                hideDelayTimer.stop()
                dockWin.hoveredTooltipText = ""
                dockWin.hoveredTooltipAnchor = null
                dockWin.contextItem = itemData
                dockWin.contextAnchorItem = anchorItem
                dockWin.contextMenuOpen = true
            }

            function closeContextMenu() {
                dockWin.contextMenuOpen = false
                dockWin.contextItem = null
                dockWin.contextAnchorItem = null
                if (!dockWin.pointerInsideDock && !dockWin.baseVisible)
                    hideDelayTimer.restart()
            }

            function parabolicScaleFor(restCenterX) {
                if (!dockWin.revealed || !dockWin.pointerInsideDock || !Config.dockMagnificationEnabled || dockWin.pointerX < 0)
                    return 1.0
                const maxSc = dockWin.maxMagScale
                if (maxSc <= 1.001)
                    return 1.0
                const radius = dockWin.baseIconSize * 2.35
                const dist = Math.abs(dockWin.pointerX - restCenterX)
                if (dist >= radius)
                    return 1.0
                const u = 1.0 - (dist / radius)
                const bell = u * u * (3.0 - 2.0 * u)
                return 1.0 + (maxSc - 1.0) * bell
            }

            function initialColor(name) {
                const s = String(name || "")
                if (s === "")
                    return Theme.accent
                let hash = 0
                for (let i = 0; i < s.length; ++i)
                    hash = ((hash << 5) - hash + s.charCodeAt(i)) & 0xffff
                const palette = [
                    Theme.accent, Theme.accentSecondary, Theme.accentTeal,
                    Theme.accentSapphire, Theme.accentGreen, Theme.accentPink, Theme.accentPeach
                ]
                return palette[hash % palette.length]
            }

            // --- Layer-shell configuration ---
            anchors {
                bottom: true
            }
            margins {
                bottom: dockWin.bottomBarClearance
            }

            color: "transparent"
            implicitWidth: Math.min(
                dockWin.screenLogicalW,
                Math.max(dockWin.restRowWidth + dockWin.pillPadH * 2 + dockWin.magExpandPad + 32, 240)
            )
            implicitHeight: dockWin.pillHeight + dockWin.magHeadroom + dockWin.bottomMarginEff

            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "quickshell-dock"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            WlrLayershell.exclusionMode: (Config.dockVisibilityMode === "always" && !appDockRoot.forceHidden)
                ? ExclusionMode.Auto
                : ExclusionMode.Ignore

            // Сувора вхідна маска:
            //   • прихований док → лише 4px-смужка біля нижнього краю екрана;
            //   • показаний док  → лише область пілюлі + верхній запас збільшення.
            mask: Region {
                id: dockInputMask
                readonly property int triggerW: Math.min(dockWin.width, Math.max(dockPill.width + 24, 220))
                x: dockWin.revealed
                    ? Math.max(0, Math.round(dockPill.x - 8))
                    : Math.max(0, Math.round((dockWin.width - triggerW) * 0.5))
                y: dockWin.revealed
                    ? Math.max(0, Math.round(dockWin.height - dockWin.bottomMarginEff - dockWin.pillHeight - dockWin.magHeadroom))
                    : Math.max(0, Math.round(dockWin.height - 4))
                width: dockWin.revealed
                    ? Math.min(dockWin.width, Math.round(dockPill.width + 16))
                    : triggerW
                height: dockWin.revealed
                    ? Math.max(4, Math.round(dockWin.height - y))
                    : 4
            }

            // Одноразові таймери затримки показу/приховування (0% CPU у простої)
            Timer {
                id: showDelayTimer
                interval: 80
                repeat: false
                onTriggered: {
                    appDockRoot.forceHidden = false
                    dockWin.hoverRevealed = true
                }
            }

            Timer {
                id: hideDelayTimer
                interval: 350
                repeat: false
                onTriggered: {
                    if (!dockWin.contextMenuOpen && !dockWin.pointerInsideDock)
                        dockWin.hoverRevealed = false
                }
            }

            // --- 4px прозора смуга-тригер у прихованому стані ---
            MouseArea {
                id: edgeTriggerArea
                visible: !dockWin.revealed
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: dockInputMask.triggerW
                height: 4
                hoverEnabled: true
                acceptedButtons: Qt.NoButton

                onEntered: {
                    dockWin.edgeHovered = true
                    hideDelayTimer.stop()
                    showDelayTimer.restart()
                }
                onExited: {
                    dockWin.edgeHovered = false
                    showDelayTimer.stop()
                }
                onVisibleChanged: {
                    if (!visible) {
                        dockWin.edgeHovered = false
                        showDelayTimer.stop()
                    }
                }
            }

            // --- Внутрішній делегат іконки додатку ---
            component DockAppSlot: Item {
                id: slot

                required property var itemData
                required property real restCenterX

                readonly property real targetScale: dockWin.parabolicScaleFor(slot.restCenterX)
                property real animScale: slot.targetScale
                readonly property real iconDim: dockWin.baseIconSize * slot.animScale
                readonly property bool isRunning: slot.itemData && Number(slot.itemData.windowCount || 0) > 0
                readonly property bool isActive: slot.itemData && slot.itemData.isActive === true
                readonly property int winCount: slot.itemData ? Number(slot.itemData.windowCount || 0) : 0
                readonly property string labelText: slot.itemData ? String(slot.itemData.name || slot.itemData.appId || "") : ""
                readonly property string iconSrc: slot.itemData ? String(slot.itemData.iconSource || "") : ""

                Behavior on animScale {
                    NumberAnimation {
                        duration: Theme.animEnabled ? 110 : 0
                        easing.type: Easing.OutCubic
                    }
                }

                width: Math.round(dockWin.baseIconSize * (1.0 + (slot.animScale - 1.0) * 0.85))
                height: dockWin.baseIconSize + dockWin.indicatorSpace
                anchors.bottom: parent.bottom

                // Іконка росте вгору від базової лінії, не зсуваючи індикатори
                Item {
                    id: iconVisual
                    width: Math.round(slot.iconDim)
                    height: Math.round(slot.iconDim)
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: dockWin.indicatorSpace

                    // Легке акцентне підсвічування під активною або наведеною іконкою
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: -3
                        radius: Math.round(10 * dockWin.radiusScale)
                        color: slot.isActive
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                            : (slotMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                : "transparent")
                        visible: slot.isActive || slotMa.containsMouse
                    }

                    Image {
                        id: appImg
                        anchors.fill: parent
                        source: slot.iconSrc
                        visible: slot.iconSrc !== "" && status === Image.Ready
                        smooth: true
                        mipmap: true
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        sourceSize.width: Math.ceil(dockWin.baseIconSize * dockWin.maxMagScale * dockWin.screenDpr)
                        sourceSize.height: Math.ceil(dockWin.baseIconSize * dockWin.maxMagScale * dockWin.screenDpr)
                    }

                    // Акуратний фолбек-бейдж, якщо у теми немає іконки для додатку
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 2
                        visible: !appImg.visible
                        radius: Math.round(10 * dockWin.radiusScale)
                        color: Qt.rgba(dockWin.initialColor(slot.labelText).r,
                                       dockWin.initialColor(slot.labelText).g,
                                       dockWin.initialColor(slot.labelText).b, 0.24)
                        border.width: dockWin.hairline
                        border.color: Qt.rgba(dockWin.initialColor(slot.labelText).r,
                                              dockWin.initialColor(slot.labelText).g,
                                              dockWin.initialColor(slot.labelText).b, 0.55)

                        Text {
                            anchors.centerIn: parent
                            text: slot.labelText.length > 0 ? slot.labelText.charAt(0).toUpperCase() : "?"
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Math.max(12, Math.round(iconVisual.height * 0.44))
                            font.weight: Font.DemiBold
                            renderType: dockWin.renderType
                        }
                    }
                }

                // Індикатор запущених вікон (активна пілюля або крапки)
                Row {
                    visible: Config.dockShowIndicators && slot.isRunning
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 1
                    spacing: 2

                    Rectangle {
                        width: slot.isActive ? 14 : (slot.winCount > 1 ? 5 : 4)
                        height: 3
                        radius: 1.5
                        color: slot.isActive ? Theme.accent : Theme.textSub
                    }

                    Rectangle {
                        visible: !slot.isActive && slot.winCount > 1
                        width: 4
                        height: 3
                        radius: 1.5
                        color: Theme.textMuted
                    }
                }

                MouseArea {
                    id: slotMa
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: Math.max(parent.height, iconVisual.height + dockWin.indicatorSpace)
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    cursorShape: Qt.PointingHandCursor

                    onEntered: {
                        if (!dockWin.contextMenuOpen) {
                            const suffix = slot.winCount > 1 ? (" · " + slot.winCount) : ""
                            dockWin.hoveredTooltipText = slot.labelText + suffix
                            dockWin.hoveredTooltipAnchor = iconVisual
                        }
                    }
                    onExited: {
                        if (dockWin.hoveredTooltipAnchor === iconVisual) {
                            dockWin.hoveredTooltipText = ""
                            dockWin.hoveredTooltipAnchor = null
                        }
                    }
                    onClicked: function(mouse) {
                        if (mouse.button === Qt.RightButton) {
                            dockWin.openContextMenu(slot.itemData, iconVisual)
                        } else if (mouse.button === Qt.MiddleButton) {
                            dockWin.closeContextMenu()
                            DockService.launchNewInstance(slot.itemData)
                        } else {
                            dockWin.closeContextMenu()
                            DockService.activateOrLaunch(slot.itemData)
                        }
                    }
                }
            }

            // --- Контейнер доку з плавним виїздом знизу ---
            Item {
                id: dockStage
                anchors.left: parent.left
                anchors.right: parent.right
                height: dockWin.height
                y: dockWin.revealed ? 0 : (dockWin.pillHeight + dockWin.bottomMarginEff + 12)
                opacity: dockWin.revealed ? 1.0 : 0.0
                visible: opacity > 0.01

                Behavior on y {
                    NumberAnimation {
                        duration: Theme.animNormal
                        easing.type: Theme.easingStandard
                    }
                }
                Behavior on opacity {
                    NumberAnimation {
                        duration: Theme.animFast
                        easing.type: Theme.easingStandard
                    }
                }

                // Область наведення (пілюля + верхній запас збільшення + нижній відступ)
                Item {
                    id: dockInteractiveWrap
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    width: Math.min(dockWin.width, dockPill.width + 16)
                    height: dockWin.pillHeight + dockWin.magHeadroom + dockWin.bottomMarginEff

                    HoverHandler {
                        id: dockHoverHandler
                        enabled: dockWin.revealed
                        onHoveredChanged: {
                            if (hovered) {
                                hideDelayTimer.stop()
                                showDelayTimer.stop()
                                dockWin.pointerInsideDock = true
                                const mapped = dockInteractiveWrap.mapToItem(iconsRow, point.position.x, point.position.y)
                                dockWin.pointerX = mapped.x
                            } else {
                                dockWin.pointerInsideDock = false
                                dockWin.pointerX = -1
                                dockWin.hoveredTooltipText = ""
                                dockWin.hoveredTooltipAnchor = null
                                if (!dockWin.contextMenuOpen && !dockWin.baseVisible)
                                    hideDelayTimer.restart()
                            }
                        }
                        onPointChanged: {
                            if (!hovered || !dockWin.revealed)
                                return
                            const mapped = dockInteractiveWrap.mapToItem(iconsRow, point.position.x, point.position.y)
                            dockWin.pointerX = mapped.x
                        }
                    }
                }

                // Візуальна підкладка доку (чесна непрозорість Theme.glassPopupSolid)
                Rectangle {
                    id: dockPill
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: dockWin.bottomMarginEff
                    width: Math.min(dockWin.width - 12, iconsRow.implicitWidth + dockWin.pillPadH * 2)
                    height: dockWin.pillHeight
                    topLeftRadius: dockWin.pillRadius
                    topRightRadius: dockWin.pillRadius
                    bottomLeftRadius: dockWin.isAttached ? 0 : dockWin.pillRadius
                    bottomRightRadius: dockWin.isAttached ? 0 : dockWin.pillRadius
                    color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg ? "transparent" : WallpaperPaletteService.dockSurfaceColor
                    border.width: dockWin.hairline
                    border.color: WallpaperPaletteService.dockBorderColor

                    Behavior on color { ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
                    Behavior on border.color { ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }

                    GradientBg {
                        anchors.fill: parent
                        visible: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
                        enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
                        intensity: Theme.cfgGradientIntensity
                        target: "bg"
                        solidColor: WallpaperPaletteService.dockSurfaceColor
                        radius: dockWin.pillRadius
                        clip: true
                    }

                    // Тонке верхнє світлове підкреслення (анти-слоп, без важких тіней)
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: dockWin.pillRadius
                        anchors.rightMargin: dockWin.pillRadius
                        height: dockWin.hairline
                        color: Theme.topHighlight
                    }

                    // Для режиму "attached" прибираємо нижню лінію рамки біля краю екрана
                    Rectangle {
                        visible: dockWin.isAttached
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: dockWin.hairline
                        anchors.rightMargin: dockWin.hairline
                        height: dockWin.hairline
                        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg ? Theme.gradBgSolid : WallpaperPaletteService.dockSurfaceColor
                    }
                }

                // Ряд елементів доку (виходить за верхній край dockPill при збільшенні, не обрізаючись)
                Row {
                    id: iconsRow
                    anchors.horizontalCenter: dockPill.horizontalCenter
                    anchors.bottom: dockPill.bottom
                    anchors.bottomMargin: dockWin.pillPadBottom
                    spacing: dockWin.iconGap

                    // 1. Опційна кнопка лаунчера програм зліва
                    Item {
                        id: launcherSlot
                        visible: dockWin.showLauncher

                        readonly property real restCenterX: dockWin.launcherStartX + dockWin.baseIconSize * 0.5
                        readonly property real targetScale: dockWin.parabolicScaleFor(launcherSlot.restCenterX)
                        property real animScale: launcherSlot.targetScale

                        Behavior on animScale {
                            NumberAnimation {
                                duration: Theme.animEnabled ? 110 : 0
                                easing.type: Easing.OutCubic
                            }
                        }

                        width: Math.round(dockWin.baseIconSize * (1.0 + (launcherSlot.animScale - 1.0) * 0.85))
                        height: dockWin.baseIconSize + dockWin.indicatorSpace
                        anchors.bottom: parent.bottom

                        Rectangle {
                            id: launcherVisual
                            width: Math.round(dockWin.baseIconSize * launcherSlot.animScale)
                            height: Math.round(dockWin.baseIconSize * launcherSlot.animScale)
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: dockWin.indicatorSpace
                            radius: Math.round(10 * dockWin.radiusScale)
                            color: launcherMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                            border.width: dockWin.hairline
                            border.color: launcherMa.containsMouse ? Theme.accent : Theme.softBorder

                            Text {
                                anchors.centerIn: parent
                                text: "󰀻"
                                color: launcherMa.containsMouse ? Theme.accent : Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: Math.max(15, Math.round(launcherVisual.height * 0.48))
                            }
                        }

                        MouseArea {
                            id: launcherMa
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: Math.max(parent.height, launcherVisual.height + dockWin.indicatorSpace)
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor

                            onEntered: {
                                if (!dockWin.contextMenuOpen) {
                                    dockWin.hoveredTooltipText = I18n.t("dock.launcher_tooltip")
                                    dockWin.hoveredTooltipAnchor = launcherVisual
                                }
                            }
                            onExited: {
                                if (dockWin.hoveredTooltipAnchor === launcherVisual) {
                                    dockWin.hoveredTooltipText = ""
                                    dockWin.hoveredTooltipAnchor = null
                                }
                            }
                            onClicked: {
                                dockWin.closeContextMenu()
                                SurfaceRouter.toggle("commandPalette")
                            }
                        }
                    }

                    // Тонкий 1px hairline-розділювач після лаунчера
                    Item {
                        visible: dockWin.showLauncherDivider
                        width: dockWin.dividerSlotW
                        height: dockWin.baseIconSize + dockWin.indicatorSpace
                        anchors.bottom: parent.bottom

                        Rectangle {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -Math.round(dockWin.indicatorSpace * 0.5)
                            width: dockWin.hairline
                            height: Math.round(dockWin.baseIconSize * 0.56)
                            color: Theme.softBorder
                            opacity: 0.85
                        }
                    }

                    // 2. Закріплені програми
                    Repeater {
                        model: dockWin.pinnedList

                        delegate: DockAppSlot {
                            required property int index
                            required property var modelData
                            itemData: modelData
                            restCenterX: dockWin.pinnedStartX
                                + index * (dockWin.baseIconSize + dockWin.iconGap)
                                + dockWin.baseIconSize * 0.5
                        }
                    }

                    // Тонкий 1px hairline-розділювач між закріпленими та запущеними
                    Item {
                        visible: dockWin.showRunningDivider
                        width: dockWin.dividerSlotW
                        height: dockWin.baseIconSize + dockWin.indicatorSpace
                        anchors.bottom: parent.bottom

                        Rectangle {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -Math.round(dockWin.indicatorSpace * 0.5)
                            width: dockWin.hairline
                            height: Math.round(dockWin.baseIconSize * 0.56)
                            color: Theme.softBorder
                            opacity: 0.85
                        }
                    }

                    // 3. Незакріплені запущені програми
                    Repeater {
                        model: dockWin.runningList

                        delegate: DockAppSlot {
                            required property int index
                            required property var modelData
                            itemData: modelData
                            restCenterX: dockWin.runningStartX
                                + index * (dockWin.baseIconSize + dockWin.iconGap)
                                + dockWin.baseIconSize * 0.5
                        }
                    }
                }
            }

            // =================================================================
            // Акуратний тултип із назвою програми над іконкою (click-through)
            // =================================================================
            PopupWindow {
                id: tooltipPopup

                visible: dockWin.revealed
                    && !dockWin.contextMenuOpen
                    && dockWin.hoveredTooltipText !== ""
                    && dockWin.hoveredTooltipAnchor !== null
                grabFocus: false
                color: "transparent"
                mask: Region {}

                implicitWidth: Math.max(48, Math.min(280, tooltipText.implicitWidth + 20))
                implicitHeight: tooltipText.implicitHeight + 12

                anchor.item: dockWin.hoveredTooltipAnchor
                anchor.rect.x: dockWin.hoveredTooltipAnchor
                    ? Math.round((dockWin.hoveredTooltipAnchor.width - tooltipPopup.implicitWidth) * 0.5)
                    : 0
                anchor.rect.y: -(tooltipPopup.implicitHeight + 10)

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusSm
                    color: Theme.glassPopupSolid
                    border.width: dockWin.hairline
                    border.color: Theme.glassBorder

                    Text {
                        id: tooltipText
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, 260)
                        text: dockWin.hoveredTooltipText
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: DisplayScaleService.fontSize(11, dockWin.screen)
                        font.weight: Theme.fontWeightMedium
                        renderType: dockWin.renderType
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }

            // =================================================================
            // Контекстне меню ПКМ (чесна непрозорість, тримає док відкритим)
            // =================================================================
            PopupWindow {
                id: contextPopup

                visible: dockWin.contextMenuOpen
                    && dockWin.contextAnchorItem !== null
                    && dockWin.contextItem !== null
                grabFocus: !Config.screenshotMode
                color: "transparent"

                implicitWidth: Math.max(186, Math.min(250, ctxCol.implicitWidth + 16))
                implicitHeight: ctxCol.implicitHeight + 12

                anchor.item: dockWin.contextAnchorItem
                anchor.rect.x: dockWin.contextAnchorItem
                    ? Math.round((dockWin.contextAnchorItem.width - contextPopup.implicitWidth) * 0.5)
                    : 0
                anchor.rect.y: -(contextPopup.implicitHeight + 10)

                onVisibleChanged: {
                    if (!visible && dockWin.contextMenuOpen)
                        dockWin.closeContextMenu()
                }

                readonly property bool targetRunning: dockWin.contextItem
                    && Number(dockWin.contextItem.windowCount || 0) > 0
                readonly property bool targetPinned: dockWin.contextItem
                    && dockWin.contextItem.pinned === true

                component CtxMenuItem: Rectangle {
                    id: mi
                    property string icon: ""
                    property string label: ""
                    property bool danger: false
                    signal triggered()

                    Layout.fillWidth: true
                    implicitHeight: 32
                    implicitWidth: miRow.implicitWidth + 20
                    radius: Theme.radiusSm
                    color: miMa.containsMouse
                        ? (mi.danger
                            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                            : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08))
                        : "transparent"

                    RowLayout {
                        id: miRow
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Text {
                            visible: mi.icon.length > 0
                            Layout.preferredWidth: 16
                            text: mi.icon
                            color: mi.danger
                                ? (miMa.containsMouse ? Theme.accentRed : Theme.textSub)
                                : (miMa.containsMouse ? Theme.accent : Theme.textSub)
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                            horizontalAlignment: Text.AlignHCenter
                        }

                        Text {
                            Layout.fillWidth: true
                            text: mi.label
                            color: (mi.danger && miMa.containsMouse) ? Theme.accentRed : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: DisplayScaleService.fontSize(12, dockWin.screen)
                            font.weight: Theme.fontWeightMedium
                            renderType: dockWin.renderType
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: miMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mi.triggered()
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusMd
                    color: Theme.glassPopupSolid
                    border.width: dockWin.hairline
                    border.color: Theme.glassBorder

                    ColumnLayout {
                        id: ctxCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 6
                        spacing: 2

                        // Шапка меню з назвою додатку
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 8
                            Layout.rightMargin: 8
                            Layout.topMargin: 2
                            Layout.bottomMargin: 4
                            spacing: 6

                            Text {
                                Layout.fillWidth: true
                                text: dockWin.contextItem ? String(dockWin.contextItem.name || "") : ""
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: DisplayScaleService.fontSize(11, dockWin.screen)
                                font.weight: Font.DemiBold
                                renderType: dockWin.renderType
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                visible: dockWin.contextItem && Number(dockWin.contextItem.windowCount || 0) > 1
                                implicitWidth: cntLbl.implicitWidth + 10
                                implicitHeight: 16
                                radius: 8
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)

                                Text {
                                    id: cntLbl
                                    anchors.centerIn: parent
                                    text: dockWin.contextItem ? String(dockWin.contextItem.windowCount) : ""
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            Layout.rightMargin: 4
                            Layout.preferredHeight: dockWin.hairline
                            color: Theme.softBorder
                            opacity: 0.75
                        }

                        CtxMenuItem {
                            icon: "󰐕"
                            label: I18n.t("dock.menu_new_window")
                            onTriggered: {
                                const target = dockWin.contextItem
                                dockWin.closeContextMenu()
                                DockService.launchNewInstance(target)
                            }
                        }

                        CtxMenuItem {
                            icon: contextPopup.targetPinned ? "󰐄" : "󰐃"
                            label: contextPopup.targetPinned
                                ? I18n.t("dock.menu_unpin")
                                : I18n.t("dock.menu_pin")
                            onTriggered: {
                                const target = dockWin.contextItem
                                dockWin.closeContextMenu()
                                DockService.togglePin(target)
                            }
                        }

                        CtxMenuItem {
                            visible: contextPopup.targetRunning
                            icon: "󰏤"
                            label: I18n.t("dock.menu_stash")
                            onTriggered: {
                                const target = dockWin.contextItem
                                dockWin.closeContextMenu()
                                DockService.stashAppToScratchpad(target)
                            }
                        }

                        Rectangle {
                            visible: contextPopup.targetRunning
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            Layout.rightMargin: 4
                            Layout.preferredHeight: dockWin.hairline
                            color: Theme.softBorder
                            opacity: 0.75
                        }

                        CtxMenuItem {
                            visible: contextPopup.targetRunning
                            icon: "󰅖"
                            label: I18n.t("dock.menu_close")
                            danger: true
                            onTriggered: {
                                const target = dockWin.contextItem
                                dockWin.closeContextMenu()
                                DockService.closeAppWindows(target)
                            }
                        }
                    }
                }
            }
        }
    }
}
