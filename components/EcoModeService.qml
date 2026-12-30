pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "."

// ============================================================================
// EcoModeService — неруйнівний авто-тригер Eco Mode при низькому заряді (<20%).
//
// 1. Повністю подієвий (UPower.displayDevice): 0.0% idle CPU, жодного поллінгу.
// 2. НЕ перезаписує settings.json користувача: зберігає попередній профіль
//    живлення в пам'яті, а декоративні ефекти/частинки/візуалізатор тимчасово
//    пригнічуються через прапор `ecoActive`.
// 3. При підключенні живлення (!onBattery) або ручному вимкненні миттєво
//    відновлює збережений профіль живлення й ефекти.
// ============================================================================
QtObject {
    id: root

    property bool ecoActive: false
    property bool activatedByAuto: false
    property bool _manualDismissedOnBattery: false
    property string _savedPowerProfile: ""

    readonly property var _upDev: UPower.displayDevice
    readonly property bool hasBattery: !!(_upDev && _upDev.ready && _upDev.isLaptopBattery)
    readonly property bool onBattery: hasBattery && _upDev
        && _upDev.state === UPowerDeviceState.Discharging
    readonly property int batteryPercent: {
        if (!hasBattery || !_upDev) return 100
        var p = Number(_upDev.percentage || 0)
        if (!isFinite(p) || p < 0) return 100
        return Math.max(0, Math.min(100, Math.round(p <= 1.0 ? p * 100 : p)))
    }

    function activate(isAuto) {
        root._manualDismissedOnBattery = false
        if (root.ecoActive)
            return true
        if (CtrlService.hasPowerProfiles && CtrlService.powerProfile
                && CtrlService.powerProfile !== "power-saver") {
            root._savedPowerProfile = CtrlService.powerProfile
        }
        root.ecoActive = true
        root.activatedByAuto = isAuto === true
        if (CtrlService.hasPowerProfiles && CtrlService.powerProfile !== "power-saver") {
            CtrlService.setPowerProfile("power-saver")
        }
        if (isAuto) {
            Quickshell.execDetached([
                "notify-send", "-a", "QuickShellUA", "-u", "low", "-t", "3500",
                "-i", "battery-low",
                I18n.t("eco.auto_enabled_title"),
                I18n.t("eco.auto_enabled_body", { percent: root.batteryPercent })
            ])
        }
        return true
    }

    function deactivate(isManual) {
        if (isManual && root.onBattery)
            root._manualDismissedOnBattery = true
        if (!root.ecoActive)
            return false
        root.ecoActive = false
        root.activatedByAuto = false
        if (root._savedPowerProfile && root._savedPowerProfile !== "power-saver"
                && CtrlService.hasPowerProfiles) {
            CtrlService.setPowerProfile(root._savedPowerProfile)
        }
        root._savedPowerProfile = ""
        return false
    }

    function toggle() {
        return root.ecoActive ? root.deactivate(true) : root.activate(false)
    }

    function _evaluateBattery() {
        if (!root.hasBattery)
            return
        if (!root.onBattery) {
            root._manualDismissedOnBattery = false
            if (root.ecoActive && root.activatedByAuto)
                root.deactivate(false)
            return
        }
        if (Config.powerEcoAutoEnabled
                && !root.ecoActive
                && !root._manualDismissedOnBattery
                && root.batteryPercent <= Config.powerEcoThreshold) {
            root.activate(true)
        }
    }

    onOnBatteryChanged: root._evaluateBattery()
    onBatteryPercentChanged: root._evaluateBattery()

    property Connections _cfgConn: Connections {
        target: Config
        function onPowerEcoAutoEnabledChanged() { root._evaluateBattery() }
        function onPowerEcoThresholdChanged() { root._evaluateBattery() }
    }
}
