import QtQuick
import QtQuick.Layouts
import "."

Rectangle {
    id: root
    property string direction: "row"   // "row" | "column"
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

    color: flat ? "transparent" : (Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf ? "transparent" : Theme.glassBg)
    border.color: flat ? "transparent" : Theme.glassBorder
    border.width: flat ? 0 : 1

    GradientBg {
        anchors.fill: parent
        radius: root.radius
        visible: !root.flat && Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
        enabled: !root.flat && Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
        intensity: Theme.cfgGradientIntensity
        target: "surf"
        solidColor: Theme.glassBg
        clip: true
    }

    ThemeBorderGlow {
        radius: root.radius
        visible: !root.flat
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
