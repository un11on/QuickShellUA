pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.UPower
import ".."
import "../keyboard"

// ============================================================================
// OsdService — єдиний контролер On-Screen Display (OSD) для QuickShellUA.
//
// Слухає існуючі сінглтони (AudioService, BrightnessService, KeyboardLayout)
// без дублювання їхньої логіки, має startup grace period (~1.5 с) проти
// хибних спрацьовувань при старті, і надає методи для IPC-викликів із
// hyprland.conf (CapsLock / NumLock / Mic / PowerProfile / Test).
// ============================================================================
QtObject {
    id: root

    // ---------- Публічний стан для OsdPopup ----------
    property bool visible: false
    property string mode: "progress"       // "progress" | "badge"
    property string category: "volume"     // "volume" | "mic" | "brightness" | "layout" | "capslock" | "numlock" | "powerprofile"
    property string icon: "󰕾"
    property string title: ""
    property real value: 0.0
    property real maxValue: 1.0
    property int percent: 0
    property bool muted: false
    property bool overdrive: false
    property string badgeText: ""
    property string badgeSubtext: ""
    property string accentState: "normal"  // "normal" | "muted" | "on" | "off" | "overdrive" | "saver" | "performance"
    property int revision: 0

    // ---------- Внутрішній стан і захист від стартового шуму ----------
    property bool _ready: false
    property real _lastSinkVol: -1
    property bool _lastSinkMuted: false
    property real _lastSourceVol: -1
    property bool _lastSourceMuted: false
    property real _lastBrightness: -1
    property string _lastLayoutCode: ""
    property int _testIndex: 0
    property string _pendingLockKind: ""
    property bool _pendingLockAgain: false
    property string _pendingAudioKind: ""

    property Timer _startupGraceTimer: Timer {
        interval: 1500
        repeat: false
        running: true
        onTriggered: {
            root._syncInitialState()
            root._ready = true
        }
    }

    property Timer _hideTimer: Timer {
        interval: Config.osdTimeout
        repeat: false
        onTriggered: root.visible = false
    }

    property Timer _lockDelayTimer: Timer {
        interval: 75
        repeat: false
        onTriggered: {
            if (root._pendingLockKind === "")
                return
            root._startLockRead(root._pendingLockKind)
        }
    }

    function _startLockRead(kind) {
        CompositorService.pollLeds(function(ok, data) {
            if (ok && data) {
                var isOn = (kind === "capslock") ? (data.capsLock === true) : (data.numLock === true)
                root.presentLockKey(kind, isOn)
            }
        })
    }

    Component.onCompleted: {
        root._syncInitialState()
        BrightnessService.refresh()
    }

    function _syncInitialState() {
        root._lastSinkVol = Number(AudioService.sinkVolume) || 0
        root._lastSinkMuted = AudioService.sinkMuted === true
        root._lastSourceVol = Number(AudioService.sourceVolume) || 0
        root._lastSourceMuted = AudioService.sourceMuted === true
        root._lastBrightness = Number(BrightnessService.value) || 0
        root._lastLayoutCode = String(KeyboardLayout.activeCode || "")
    }

    function _present(payload) {
        root.mode = payload.mode || "progress"
        root.category = payload.category || "volume"
        root.icon = payload.icon || ""
        root.title = payload.title || ""
        root.value = payload.value !== undefined ? Number(payload.value) : 0
        root.maxValue = payload.maxValue !== undefined ? Number(payload.maxValue) : 1.0
        root.percent = payload.percent !== undefined ? Math.round(Number(payload.percent)) : 0
        root.muted = payload.muted === true
        root.overdrive = payload.overdrive === true
        root.badgeText = payload.badgeText || ""
        root.badgeSubtext = payload.badgeSubtext || ""
        root.accentState = payload.accentState || "normal"
        root.revision++
        root.visible = true
        _hideTimer.interval = Config.osdTimeout
        _hideTimer.restart()
    }

    function hide() {
        _hideTimer.stop()
        root.visible = false
    }

    // ---------- Підписки на існуючі сервіси ----------
    property Connections _audioConn: Connections {
        target: AudioService

        function onSinkVolumeChanged() {
            var v = Number(AudioService.sinkVolume) || 0
            if (!root._ready) {
                root._lastSinkVol = v
                return
            }
            if (Math.abs(v - root._lastSinkVol) < 0.005)
                return
            root._lastSinkVol = v
            if (Config.osdEnabled && Config.osdShowVolume)
                root.presentVolume()
        }

        function onSinkMutedChanged() {
            var m = AudioService.sinkMuted === true
            if (!root._ready) {
                root._lastSinkMuted = m
                return
            }
            if (m === root._lastSinkMuted)
                return
            root._lastSinkMuted = m
            if (Config.osdEnabled && Config.osdShowVolume)
                root.presentVolume()
        }

        function onSourceMutedChanged() {
            var m = AudioService.sourceMuted === true
            if (!root._ready) {
                root._lastSourceMuted = m
                return
            }
            if (m === root._lastSourceMuted)
                return
            root._lastSourceMuted = m
            if (Config.osdEnabled && Config.osdShowMic)
                root.presentMic(true)
        }

        function onSourceVolumeChanged() {
            var v = Number(AudioService.sourceVolume) || 0
            if (!root._ready) {
                root._lastSourceVol = v
                return
            }
            if (Math.abs(v - root._lastSourceVol) < 0.005)
                return
            root._lastSourceVol = v
            if (Config.osdEnabled && Config.osdShowMic)
                root.presentMic(false)
        }
    }

    property Connections _brightnessConn: Connections {
        target: BrightnessService

        function onValueChanged() {
            var v = Number(BrightnessService.value) || 0
            if (!root._ready) {
                root._lastBrightness = v
                return
            }
            if (Math.abs(v - root._lastBrightness) < 0.005)
                return
            root._lastBrightness = v
            if (Config.osdEnabled && Config.osdShowBrightness)
                root.presentBrightness(v)
        }
    }

    property Connections _layoutConn: Connections {
        target: KeyboardLayout

        function onActiveChanged() {
            var code = String(KeyboardLayout.activeCode || "")
            if (!root._ready) {
                root._lastLayoutCode = code
                return
            }
            if (code === "" || code === root._lastLayoutCode)
                return
            root._lastLayoutCode = code
            if (Config.osdEnabled && Config.osdShowKeyboardLayout)
                root.presentLayout()
        }
    }

    // ---------- Форматування та показ подій ----------
    function _volumeIcon(pct, muted) {
        if (muted || pct <= 0) return "󰝟"
        if (pct <= 33) return "󰕿"
        if (pct <= 66) return "󰖀"
        return "󰕾"
    }

    function _brightnessIcon(pct) {
        if (pct <= 30) return "󰃞"
        if (pct <= 70) return "󰃟"
        return "󰃠"
    }

    function presentVolume(volOverride, mutedOverride) {
        var vol = volOverride !== undefined ? Number(volOverride) : Number(AudioService.sinkVolume)
        if (isNaN(vol)) vol = 0
        vol = Math.max(0, vol)
        var muted = mutedOverride !== undefined ? (mutedOverride === true) : (AudioService.sinkMuted === true)
        var pct = Math.round(vol * 100)
        var od = !muted && pct > 100
        root._present({
            mode: "progress",
            category: "volume",
            icon: root._volumeIcon(pct, muted),
            title: I18n.t("osd.volume"),
            value: vol,
            maxValue: od ? 1.5 : 1.0,
            percent: pct,
            muted: muted,
            overdrive: od,
            accentState: muted ? "muted" : (od ? "overdrive" : "normal")
        })
    }

    function presentMic(preferBadge, volOverride, mutedOverride) {
        var vol = volOverride !== undefined ? Number(volOverride) : Number(AudioService.sourceVolume)
        if (isNaN(vol)) vol = 0
        vol = Math.max(0, Math.min(1.0, vol))
        var muted = mutedOverride !== undefined ? (mutedOverride === true) : (AudioService.sourceMuted === true)
        var pct = Math.round(vol * 100)
        if (muted || preferBadge) {
            root._present({
                mode: "badge",
                category: "mic",
                icon: muted ? "󰍭" : "󰍬",
                title: I18n.t("osd.mic"),
                badgeText: muted ? I18n.t("osd.muted") : I18n.t("osd.active"),
                accentState: muted ? "muted" : "on"
            })
        } else {
            root._present({
                mode: "progress",
                category: "mic",
                icon: "󰍬",
                title: I18n.t("osd.mic"),
                value: vol,
                maxValue: 1.0,
                percent: pct,
                muted: false,
                overdrive: false,
                accentState: "normal"
            })
        }
    }

    function presentBrightness(valOverride) {
        var val = valOverride !== undefined ? Number(valOverride) : Number(BrightnessService.value)
        if (isNaN(val)) val = 0
        val = Math.max(0, Math.min(1.0, val))
        var pct = Math.round(val * 100)
        root._present({
            mode: "progress",
            category: "brightness",
            icon: root._brightnessIcon(pct),
            title: I18n.t("osd.brightness"),
            value: val,
            maxValue: 1.0,
            percent: pct,
            muted: false,
            overdrive: false,
            accentState: "normal"
        })
    }

    function presentLayout() {
        var code = String(KeyboardLayout.activeCode || "us")
        var disp = String(KeyboardLayout.activeDisplay || code.toUpperCase())
        var label = String(KeyboardLayout.layoutLabel(code) || KeyboardLayout.activeKeymap || code)
        root._present({
            mode: "badge",
            category: "layout",
            icon: "󰌌",
            title: I18n.t("osd.keyboard_layout"),
            badgeText: disp,
            badgeSubtext: label,
            accentState: "normal"
        })
    }

    function presentLockKey(kind, isOn) {
        var isCaps = kind === "capslock"
        root._present({
            mode: "badge",
            category: kind,
            icon: isCaps ? (isOn ? "󰪛" : "󰌌") : (isOn ? "󰎠" : "󰎡"),
            title: isCaps ? I18n.t("osd.capslock") : I18n.t("osd.numlock"),
            badgeText: isOn ? I18n.t("osd.on") : I18n.t("osd.off"),
            accentState: isOn ? "on" : "off"
        })
    }

    function presentPowerProfile(rawProfile) {
        var p = String(rawProfile || "").trim().toLowerCase()
        var icon = "󰾅"
        var label = I18n.t("osd.profile_balanced")
        var state = "normal"
        if (p === "power-saver" || p === "low-power") {
            icon = "󰌪"
            label = I18n.t("osd.profile_power_saver")
            state = "saver"
        } else if (p === "performance") {
            icon = "󰓅"
            label = I18n.t("osd.profile_performance")
            state = "performance"
        }
        root._present({
            mode: "badge",
            category: "powerprofile",
            icon: icon,
            title: I18n.t("osd.power_profile"),
            badgeText: label,
            accentState: state
        })
    }

    // ---------- Публічні IPC-методи (0 Process / 0 CLI) ----------
    function showVolume() {
        if (!Config.osdEnabled || !Config.osdShowVolume) return "disabled"
        var v = Number(AudioService.sinkVolume) || 0
        var m = AudioService.sinkMuted === true
        root._lastSinkVol = v
        root._lastSinkMuted = m
        root.presentVolume(v, m)
        return "ok"
    }

    function showMic() {
        if (!Config.osdEnabled || !Config.osdShowMic) return "disabled"
        var v = Number(AudioService.sourceVolume) || 0
        var m = AudioService.sourceMuted === true
        root._lastSourceVol = v
        root._lastSourceMuted = m
        root.presentMic(true, v, m)
        return "ok"
    }

    function showBrightness() {
        if (!Config.osdEnabled || !Config.osdShowBrightness) return "disabled"
        var v = CtrlService.active && CtrlService.brightnessAvailable
            ? Number(CtrlService.brightnessValue) || 0
            : Number(BrightnessService.value) || 0
        root._lastBrightness = v
        root.presentBrightness(v)
        return "ok"
    }

    function showCapsLock() {
        if (!Config.osdEnabled || !Config.osdShowLockKeys) return "disabled"
        root._pendingLockKind = "capslock"
        _lockDelayTimer.restart()
        return "ok"
    }

    function showNumLock() {
        if (!Config.osdEnabled || !Config.osdShowLockKeys) return "disabled"
        root._pendingLockKind = "numlock"
        _lockDelayTimer.restart()
        return "ok"
    }

    function showPowerProfile() {
        if (!Config.osdEnabled || !Config.osdShowPowerProfile) return "disabled"
        if (CtrlService.active && CtrlService.powerAvailable && CtrlService.powerProfile !== "") {
            root.presentPowerProfile(CtrlService.powerProfile)
            return "ok"
        }
        if (PowerProfiles.profile !== undefined) {
            var p = PowerProfiles.profile
            var name = (p === PowerProfile.PowerSaver) ? "power-saver"
                : (p === PowerProfile.Performance ? "performance" : "balanced")
            root.presentPowerProfile(name)
            return "ok"
        }
        DaemonService.request("ctrl", "powerProfile.get", {}, function(ok, data) {
            var prof = (ok && data && data.profile) ? String(data.profile) : "balanced"
            root.presentPowerProfile(prof)
        }, 3000)
        return "ok"
    }

    function test() {
        var samples = [
            function() {
                root._present({
                    mode: "progress", category: "volume", icon: "󰖀",
                    title: I18n.t("osd.volume"), value: 0.65, maxValue: 1.0,
                    percent: 65, muted: false, overdrive: false, accentState: "normal"
                })
            },
            function() {
                root._present({
                    mode: "progress", category: "volume", icon: "󰕾",
                    title: I18n.t("osd.volume"), value: 1.25, maxValue: 1.5,
                    percent: 125, muted: false, overdrive: true, accentState: "overdrive"
                })
            },
            function() {
                root._present({
                    mode: "progress", category: "volume", icon: "󰝟",
                    title: I18n.t("osd.volume"), value: 0.45, maxValue: 1.0,
                    percent: 45, muted: true, overdrive: false, accentState: "muted"
                })
            },
            function() {
                root._present({
                    mode: "badge", category: "mic", icon: "󰍭",
                    title: I18n.t("osd.mic"), badgeText: I18n.t("osd.muted"),
                    accentState: "muted"
                })
            },
            function() {
                root._present({
                    mode: "progress", category: "brightness", icon: "󰃠",
                    title: I18n.t("osd.brightness"), value: 0.78, maxValue: 1.0,
                    percent: 78, muted: false, overdrive: false, accentState: "normal"
                })
            },
            function() { root.presentLayout() },
            function() { root.presentLockKey("capslock", true) },
            function() { root.presentLockKey("numlock", false) },
            function() { root.presentPowerProfile("performance") }
        ]
        var idx = root._testIndex % samples.length
        root._testIndex = (root._testIndex + 1) % samples.length
        samples[idx]()
        return "test:" + idx
    }
}
