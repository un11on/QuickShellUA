pragma Singleton
import QtQuick
import Quickshell
import "."

// ============================================================================
// EffectGovernor — централізований контролер FPS і автопаузи візуальних ефектів.
//
// 1. Єдиний спільний таймер часу (30 FPS замість 240 Hz монітора; 20 FPS у
//    режимі power-saver або effectsPerformanceMode) для всіх GLSL-шейдерів.
// 2. Таймер працює ТІЛЬКИ коли є хоча б один видимий активний споживач
//    (_consumers > 0) і не активно повноекранне вікно в Hyprland.
// 3. Повноекранні ігри/відео в Hyprland автоматично ставлять декоративні
//    ефекти на паузу без жодних зовнішніх команд (через Hyprland.rawEvent).
// ============================================================================
QtObject {
    id: root

    property real time: 0.0
    property int _consumers: 0
    readonly property bool fullscreenActive: CompositorService.active
        ? CompositorService.fullscreen
        : false

    readonly property bool powerSaver: (CtrlService.powerAvailable
        && CtrlService.powerProfile === "power-saver") || EcoModeService.ecoActive
    readonly property bool lowPower: powerSaver || Theme.effectsPerformanceMode
    readonly property int targetFps: lowPower ? 20 : 30
    readonly property int frameIntervalMs: Math.round(1000 / targetFps)
    readonly property bool paused: !Theme.animEnabled || root.fullscreenActive || EcoModeService.ecoActive
    readonly property bool clockRunning: root._consumers > 0 && !root.paused

    readonly property url shaderUrl: Qt.resolvedUrl("../shaders/theme_effects.frag.qsb")

    function acquire() {
        root._consumers++
    }

    function release() {
        root._consumers = Math.max(0, root._consumers - 1)
    }

    property Timer clockTimer: Timer {
        interval: root.frameIntervalMs
        repeat: true
        running: root.clockRunning
        onTriggered: {
            root.time += root.frameIntervalMs / 1000.0
            if (root.time > 86400.0)
                root.time = 0.0
        }
    }
}
