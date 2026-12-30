import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

PanelWindow {
    id: ccWindow

    // --- Public API ---
    function open() {
        visible = true
    }
    function close() {
        navSidebar.clearSearch()
        visible = false
    }
    function toggle() {
        if (visible) close()
        else open()
    }
    function openSetting(pageId, settingId, subTab) {
        if (pageId && String(pageId).length > 0)
            ccWindow.currentPage = String(pageId)
        SurfaceRouter.pendingSettingId = String(settingId || "")
        SurfaceRouter.pendingSubTab = String(subTab || "")
        if (SurfaceRouter.pendingSettingId !== "") {
            SurfaceRouter.pendingSettingSeq++
            SurfaceRouter.settingJumpRequested(
                SurfaceRouter.pendingSettingId,
                SurfaceRouter.pendingSubTab,
                SurfaceRouter.pendingSettingSeq)
        }
        visible = true
    }
    function unloadPage() {
        pageLoader.active = false
        pageLoader.setSource("")
    }
    function navState() {
        return {
            currentPage: ccWindow.currentPage,
            activeSubItem: SurfaceRouter.activeSubItem,
            breadcrumb: navSidebar.breadcrumb,
            expandedGroups: navSidebar.expandedGroups,
            searchMode: navSidebar.searchMode,
            pageStatus: pageLoader.status,
            pageReady: pageLoader.status === Loader.Ready && pageLoader.item !== null,
            pageWidth: pageLoader.item ? Math.round(pageLoader.item.width) : 0,
            pageHeight: pageLoader.item ? Math.round(pageLoader.item.height) : 0,
            pageChildCount: (pageLoader.item && pageLoader.item.children) ? pageLoader.item.children.length : 0
        }
    }

    // Все всплывающие окна закрыты при запуске — открывается только по действию пользователя
    visible: false
    color: "transparent"

    // Окно настроек открывается с панели — используем её монитор.
    // Фолбек нужен только до готовности host-экрана.
    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.find(s => s.name === (Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""))
           || Quickshell.screens[0])

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-controlcenter"
    WlrLayershell.keyboardFocus: ccWindow.visible ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // --- Внутреннее состояние ---
    property string currentPage: "monitors"
    readonly property string pendingSettingId: SurfaceRouter.pendingSettingId
    property bool _openedOnce: false
    onVisibleChanged: if (visible) _openedOnce = true

    Component.onDestruction: {
        pageLoader.active = false
        pageLoader.setSource("")
    }

    Shortcut {
        sequence: "Escape"
        enabled: ccWindow.visible
        onActivated: {
            if (navSidebar.searchMode)
                navSidebar.clearSearch()
            else
                ccWindow.close()
        }
    }

    Shortcut {
        sequence: "Ctrl+F"
        enabled: ccWindow.visible
        onActivated: navSidebar.focusSearch()
    }

    // --- Закрытие по клику вне окна ---
    // Специально БЕЗ затемнения: полностью прозрачный слой,
    // только ловит клик мимо панельки
    MouseArea {
        anchors.fill: parent
        onClicked: if (!Config.screenshotMode) ccWindow.close()
    }

    // --- Основное окно ---
    Rectangle {
        id: ccPanel
        // Центроване у вільній області екрана (без перекриття панелі на top/bottom/left/right)
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.horizontalCenterOffset: Math.round((PanelController.barClearanceLeft - PanelController.barClearanceRight) / 2)
        anchors.verticalCenterOffset: Math.round((PanelController.barClearanceTop - PanelController.barClearanceBottom) / 2)
        width: DisplayScaleService.clampPopupWidth(ccWindow.screen, 1060)
        height: DisplayScaleService.clampPopupHeight(ccWindow.screen, 660)
        radius: Theme.radiusXl
        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg ? "transparent" : Theme.glassPopupSolid
        border.color: Theme.glassBorder
        border.width: 1
        clip: true

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.glassPopupSolid
            radius: ccPanel.radius
        }

        ThemeEffectOverlay {
            anchors.fill: parent
            anchors.margins: 1
            z: 0
            radius: Math.max(0, ccPanel.radius - 1)
            maxParticles: 20
            showAurora: true
            showWinterBaubles: true
            showFestiveDecor: true
            baublesPlacement: "right"
            baublesRightInset: 54
            visible: ccWindow.visible
            suspended: !ccWindow.visible || ccPanel.opacity < 0.99
        }

        // Блокируем клик на самом окне
        MouseArea {
            anchors.fill: parent
            onClicked: {} // eat click
        }

        opacity: ccWindow.visible ? 1 : 0
        scale: ccWindow.visible ? 1 : 0.92

        Behavior on opacity {
            NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animUseSpring ? Theme.animNormal : Theme.animFast
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                easing.overshoot: Theme.easingOvershoot
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 1
            z: 1
            spacing: 0

            // --- Плоский лівий сайдбар зі скругленням суворо по лівих кутах вікна ---
            SettingsSidebar {
                id: navSidebar
                windowRadius: Math.max(0, ccPanel.radius - 1)
                currentPage: ccWindow.currentPage
                onPageRequested: function(pageName) {
                    ccWindow.currentPage = pageName
                }
                onSettingSelected: function(pageId, settingId, subTab) {
                    ccWindow.openSetting(pageId, settingId, subTab)
                }
                onNavItemActivated: function(pageId, subItemId, settingId, subTab) {
                    ccWindow.currentPage = pageId
                    if (settingId !== "" || subTab !== "")
                        ccWindow.openSetting(pageId, settingId, subTab)
                }
            }

            // Єдиний вертикальний 1px hairline-розділювач
            Rectangle {
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                color: Theme.softBorder
            }

            // --- Контент (праві кути повторюють радіус вікна) ---
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "transparent"
                topLeftRadius: 0
                bottomLeftRadius: 0
                topRightRadius: Math.max(0, ccPanel.radius - 1)
                bottomRightRadius: Math.max(0, ccPanel.radius - 1)
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // Тонка строка хлібних крихт + кнопка закриття ✕ (контрастна підложка при зимовому декорі)
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        Layout.leftMargin: 24
                        Layout.rightMargin: 14
                        Layout.topMargin: Theme.winterGarlandActive ? 14 : 4
                        spacing: 6

                    Rectangle {
                        visible: navSidebar.breadcrumb.leaf.length > 0
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: crumbRow.implicitWidth + (Theme.winterGarlandActive || Theme.winterAuroraActive ? 16 : 0)
                        implicitHeight: 24
                        radius: 8
                        color: (Theme.winterGarlandActive || Theme.winterAuroraActive)
                            ? Qt.rgba(Theme.bgBase.r, Theme.bgBase.g, Theme.bgBase.b, 0.78)
                            : "transparent"

                        Row {
                            id: crumbRow
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                visible: navSidebar.breadcrumb.group.length > 0
                                text: navSidebar.breadcrumb.group
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                                visible: navSidebar.breadcrumb.group.length > 0
                                text: "›"
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                                text: navSidebar.breadcrumb.leaf
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Кнопка закриття
                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: closeMa.containsMouse ? Qt.rgba(0.95, 0.55, 0.66, 0.2) : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: closeMa.containsMouse ? Theme.accentRed : Theme.textMuted
                            font.pixelSize: 14
                        }

                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ccWindow.close()
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    // --- Лоадер страниц ---
                    Loader {
                        id: pageLoader
                        anchors.fill: parent
                        active: ccWindow.visible
                        onLoaded: {
                            var pageKey = ccWindow.currentPage
                            if (item && pageKey === "monitoring") {
                                item.active = Qt.binding(function() {
                                    return ccWindow.visible && ccWindow.currentPage === pageKey
                                })
                            }
                        }
                        onStatusChanged: {
                            if (status === Loader.Error) {
                                console.error("ControlCenter: failed to load page '" + ccWindow.currentPage + "' (" + source + ")")
                            } else if (status === Loader.Null) {
                                Qt.callLater(gc)
                            }
                        }

                        source: {
                            if (!active) return ""
                            switch (ccWindow.currentPage) {
                                case "monitoring": return "settings/SystemMonitorPage.qml"
                                case "appearance": return "settings/AppearancePage.qml"
                                case "panel":      return "settings/PanelPage.qml"
                                case "dock":       return "settings/DockPage.qml"
                                case "media":      return "settings/MediaPlayerPage.qml"
                                case "profiles":   return "settings/WorkspaceProfilesPage.qml"
                                case "notifications": return "settings/NotificationsPage.qml"
                                case "keyboard":   return "settings/KeyboardPage.qml"
                                case "monitors":   return "settings/MonitorsPage.qml"
                                case "cursor":     return "settings/CursorPage.qml"
                                case "language":   return "settings/LanguagePage.qml"
                                case "wallpaper":  return "settings/WallpaperPage.qml"
                                case "widgets":    return "settings/WidgetsPage.qml"
                                case "animations": return "settings/AnimationsPage.qml"
                                case "about":      return "settings/AboutPage.qml"
                                default:           return ""
                            }
                        }

                        // Плавная смена
                        opacity: 1
                        Behavior on opacity {
                            NumberAnimation { duration: Theme.animFast }
                        }
                    }
                }
            }
            }
        }
    }
}
