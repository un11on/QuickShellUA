import QtQuick
import QtQuick.Layouts
import "."

Rectangle {
    id: root
    property string direction: "row"   // "row" | "column"
    property string zoneName: "center" // "left" | "center" | "right"
    property Item contentItem: null    // Set from TopBar.qml to the GridLayout inside

    // Висота і ширина залежно від напрямку панелі та вмісту.
    // Горизонтальний режим: висота = висота панелі, ширина = ширина вмісту.
    // Вертикальний режим: ширина = висота панелі, висота = висота вмісту.
    implicitHeight: PanelController.isVertical
        ? (contentItem ? contentItem.implicitHeight : PanelController.verticalBarThickness)
        : (flat ? Math.max(20, Config.panelHeight - 6) : Config.panelHeight)
    implicitWidth: PanelController.isVertical
        ? PanelController.verticalBarThickness
        : (contentItem ? contentItem.implicitWidth : Config.panelHeight * 2)
    readonly property bool flat: Config.panelBackground || Config.panelBarStyle === "solid"
    clip: !flat
    radius: flat ? 0 : Math.min(Config.panelIslandRadius, Math.min(width, height) / 2)

    color: flat ? "transparent" : (Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf ? "transparent" : WallpaperPaletteService.barSurfaceColor)
    border.color: flat ? "transparent" : WallpaperPaletteService.barBorderColor
    border.width: flat ? 0 : 1

    GradientBg {
        anchors.fill: parent
        radius: root.radius
        visible: !root.flat && Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
        enabled: !root.flat && Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
        intensity: Theme.cfgGradientIntensity
        target: "surf"
        solidColor: WallpaperPaletteService.barSurfaceColor
        clip: true
    }

    ThemeBorderGlow {
        radius: root.radius
        visible: !root.flat
    }

    // Статичний (0.0% idle CPU) зимовий декор і гірлянда всередині капсул-острівців (islands)
    WinterBarDecor {
        visible: !root.flat
        radius: root.radius
        isIsland: true
        zoneName: root.zoneName
        panelPosition: PanelController.panelPosition
    }

    Behavior on radius {
        NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
    }
    Behavior on color {
        ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
    }
    Behavior on border.color {
        ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
    }
}
