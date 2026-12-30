pragma Singleton
import QtQuick
import Quickshell
import "."

// ============================================================================
// PanelController — единственный источник состояния положения панели.
//
// Все компоненты (TopBar, popup-окна, ShellOverlayWindow, страницы настроек)
// читают положение, направление открытия popup, толщину и отступы отсюда.
// ============================================================================
QtObject {
    id: root

    // ---------- Исходные настройки (из Config / settings.json) ----------
    property string panelPosition: Config.panelPosition          // "top" | "bottom" | "left" | "right"
    property bool   autoHideEnabled: Config.panelAutoHide
    property int    autoHideDelay: Config.panelAutoHideDelay     // мс до скрытия после ухода с панели
    property int    autoHideShowDelay: Config.panelAutoHideShowDelay // мс задержка показа у края
    property int    autoHideEdgeZone: Config.panelAutoHideEdgeZone // ширина чувствительной зоны у края

    // ---------- Производные ----------
    readonly property string barEdge: panelPosition              // "top" | "bottom" | "left" | "right"
    readonly property bool isHorizontal: panelPosition === "top" || panelPosition === "bottom"
    readonly property bool isVertical: panelPosition === "left" || panelPosition === "right"

    // Компактная фиксированная ширина вертикальной панели (44..54 px)
    readonly property int verticalBarThickness: Math.max(44, Math.min(54, Config.panelHeight + 8))

    // Чистый визуальный зазор между краем панели и любым попапом
    readonly property int popupGap: 10

    // Направление открытия popup относительно панели:
    // top → вниз, bottom → вверх, left → вправо, right → влево.
    readonly property string popupDirection: {
        if (panelPosition === "top")    return "down"
        if (panelPosition === "bottom") return "up"
        if (panelPosition === "left")   return "right"
        return "left"
    }

    // Якорь панели (сторона экрана, к которой приклеено окно панели).
    readonly property string anchorSide: panelPosition

    // ---------- Внутренний размер панели (поперечная ось) ----------
    property int panelWindowWidth: isVertical ? verticalBarThickness : Config.panelHeight
    property int panelWindowHeight: Config.panelHeight
    readonly property int panelThickness: isHorizontal
        ? Math.max(Config.panelHeight, panelWindowHeight)
        : verticalBarThickness

    // Внешний отступ панели от края экрана со стороны её привязки
    readonly property int barOuterMargin: {
        if (panelPosition === "left")   return Config.panelMarginLeft
        if (panelPosition === "right")  return Config.panelMarginRight
        return Config.panelMarginTop
    }

    // Полная занятая панелью зона (толщина + внешний отступ + визуальный зазор 10 px)
    readonly property int barOccupiedThickness: panelThickness + barOuterMargin + popupGap

    // Занятая зона без визуального зазора (для exclusive/cutout/dock)
    readonly property int barReservedThickness: autoHideEnabled ? 0 : (panelThickness + barOuterMargin)

    // Единые отступы по сторонам экрана (для PanelWindow / ShellOverlayWindow / SidePanel / ControlCenter)
    readonly property int barClearanceTop:    barEdge === "top"    ? barOccupiedThickness : 0
    readonly property int barClearanceBottom: barEdge === "bottom" ? barOccupiedThickness : 0
    readonly property int barClearanceLeft:   barEdge === "left"   ? barOccupiedThickness : 0
    readonly property int barClearanceRight:  barEdge === "right"  ? barOccupiedThickness : 0

    // ---------- Нативные Wayland PopupAnchor параметры (edges / gravity / adjustment) ----------
    readonly property var popupEdges: {
        if (barEdge === "bottom") return Edges.Top
        if (barEdge === "left")   return Edges.Right
        if (barEdge === "right")  return Edges.Left
        return Edges.Bottom
    }
    readonly property var popupGravity: {
        if (barEdge === "bottom") return Edges.Top
        if (barEdge === "left")   return Edges.Right
        if (barEdge === "right")  return Edges.Left
        return Edges.Bottom
    }
    readonly property var popupAdjustment: isHorizontal
        ? PopupAdjustment.SlideX
        : PopupAdjustment.SlideY

    // Позиция элемента внутри окна панели (в координатах contentItem).
    // mapToItem не является реактивным, поэтому дополнительно читаем x/y
    // каждого родителя — это заставляет binding пересчитаться при сдвиге
    // капсулы/островка внутри панели.
    function itemWindowPos(item) {
        if (!item || typeof item.mapToItem !== "function")
            return { x: 0, y: 0 }
        var pos = item.mapToItem(null, 0, 0)
        var node = item
        while (node) {
            var tracked = node.x + node.y
            if (tracked === -2147483648)
                break
            node = node.parent
        }
        return pos
    }

    // Единый прямоугольник якоря в координатах окна панели (`anchor.window = barWindow`).
    // С нативными `popupEdges` + `popupGravity` + `popupAdjustment` композитор сам
    // приклеивает нужную сторону popup к краю бара с зазором `gap` (10 px) и двигает
    // по поперечной оси в пределах монитора, никогда не перекрывая саму панель.
    function popupWindowAnchorRect(anchorItem, panelW, panelH, gap) {
        var side = barEdge
        var pos = itemWindowPos(anchorItem)
        var iw = anchorItem ? Math.max(1, Math.round(anchorItem.width)) : 1
        var ih = anchorItem ? Math.max(1, Math.round(anchorItem.height)) : 1
        var pw = Math.max(1, Math.round(panelW > 0 ? panelW : panelThickness))
        var ph = Math.max(1, Math.round(panelH > 0 ? panelH : panelThickness))
        var g = (gap !== undefined && gap >= 0) ? Math.round(gap) : popupGap
        if (side === "top")
            return { x: Math.round(pos.x), y: 0, width: iw, height: ph + g }
        if (side === "bottom")
            return { x: Math.round(pos.x), y: -g, width: iw, height: ph + g }
        if (side === "left")
            return { x: 0, y: Math.round(pos.y), width: pw + g, height: ih }
        // "right"
        return { x: -g, y: Math.round(pos.y), width: pw + g, height: ih }
    }

    // Точка на краю панели со стороны открытия popup, относительно верхнего
    // левого угла anchor.item. Используется в QsMenuAnchor (меню трея).
    function panelEdgeOffset(anchorItem, gap, panelW, panelH) {
        var side = panelPosition
        var pos = itemWindowPos(anchorItem)
        var pw = panelW > 0 ? panelW : panelThickness
        var ph = panelH > 0 ? panelH : panelThickness
        gap = gap === undefined ? popupGap : gap
        if (side === "top")
            return { x: 0, y: ph + gap - pos.y }
        if (side === "bottom")
            return { x: 0, y: -gap - pos.y }
        if (side === "left")
            return { x: pw + gap - pos.x, y: 0 }
        return { x: -gap - pos.x, y: 0 }
    }

    // Legacy-совместимое смещение popup-якоря относительно anchor.item.
    function popupOffset(anchorItem, popupW, popupH, gap, panelW, panelH) {
        var side = panelPosition
        var iw = anchorItem ? anchorItem.width : 0
        var ih = anchorItem ? anchorItem.height : 0
        var edge = panelEdgeOffset(anchorItem, gap, panelW, panelH)
        var x = 0, y = 0
        if (side === "top") {
            x = (iw - popupW) / 2
            y = edge.y
        } else if (side === "bottom") {
            x = (iw - popupW) / 2
            y = edge.y - popupH
        } else if (side === "left") {
            x = edge.x
            y = (ih - popupH) / 2
        } else {
            x = edge.x - popupW
            y = (ih - popupH) / 2
        }
        return { x: x, y: y }
    }

    // ---------- Безопасное позиционирование popup по экрану ----------
    function clampPopupX(screenX, popupW, screenW) {
        var scr = panelScreen
        var minX = (scr ? scr.x : 0) + barClearanceLeft
        var maxX = (scr ? scr.x + scr.width : screenW) - barClearanceRight - popupW
        if (maxX < minX) maxX = minX
        return Math.min(maxX, Math.max(minX, screenX))
    }
    function clampPopupY(screenY, popupH, screenH) {
        var scr = panelScreen
        var minY = (scr ? scr.y : 0) + barClearanceTop
        var maxY = (scr ? scr.y + scr.height : screenH) - barClearanceBottom - popupH
        if (maxY < minY) maxY = minY
        return Math.min(maxY, Math.max(minY, screenY))
    }

    // ---------- Геометрия монитора панели ----------
    property var panelScreen: null
    readonly property int screenWidth:  panelScreen ? panelScreen.width : 0
    readonly property int screenHeight: panelScreen ? panelScreen.height : 0

    // ---------- Міст до єдиного MediaPlayerPanel ----------
    property var mediaPanel: null
}
