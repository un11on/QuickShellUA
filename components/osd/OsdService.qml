pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."
import "../keyboard"

// ============================================================================
// OsdService — єдиний контролер On-Screen Display (OSD) для QuickShellUA.
//
// Слухає існуючі сінглтони (AudioService, BrightnessService, KeyboardLayout)
// без дублювання їхньої логіки, має startup grace period (~1.5 с) проти
// хибних спрацьовувань при старті, і надає методи для IPC-викликів із
// конфігурації Hyprland (CapsLock / NumLock / Mic / Brightness / PowerProfile).
// Безпечно деградує на стаціонарних ПК без підсвітки, LED-індикаторів або
// power-profiles-daemon.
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
            if (lockProc.running) {
                root._pendingLockAgain = true
                return
            }
            root._startLockRead(root._pendingLockKind)
        }
    }

    property Timer _audioIpcTimer: Timer {
        interval: 40
        repeat: false
        onTriggered: {
            if (root._pendingAudioKind === "")
                return
            if (!audioIpcProc.running) {
                audioIpcProc.kind = root._pendingAudioKind
                var target = audioIpcProc.kind === "mic" ? "@DEFAULT_AUDIO_SOURCE@" : "@DEFAULT_AUDIO_SINK@"
                audioIpcProc.command = [
                    "sh", "-c",
                    "command -v wpctl >/dev/null 2>&1 && wpctl get-volume " + target + " 2>/dev/null || true"
                ]
                audioIpcProc.running = true
            }
        }
    }

    property Timer _brightnessStepTimer: Timer {
        interval: 60
        repeat: false
        onTriggered: {
            if (!brightnessIpcProc.running)
                brightnessIpcProc.running = true
        }
    }

    function _startLockRead(kind) {
        lockProc.kind = kind
        // Primary: authoritative compositor XKB state from hyprctl devices -j
        // (works on Bluetooth/external/multi-keyboard setups without sysfs LEDs).
        // Fallback: max across /sys/class/leds/*<kind>*/brightness.
        lockProc.command = [
            "sh", "-c",
            "if command -v hyprctl >/dev/null 2>&1; then " +
            "  out=$(hyprctl devices -j 2>/dev/null || true); " +
            "  if [ -n \"$out\" ]; then printf 'HYPR:%s' \"$out\"; exit 0; fi; " +
            "fi; " +
            "on=0; for f in /sys/class/leds/*" + kind + "*/brightness; do " +
            "  [ -r \"$f\" ] || continue; " +
            "  v=$(cat \"$f\" 2>/dev/null); [ \"$v\" = \"1\" ] && on=1; " +
            "done; printf 'LED:%s' \"$on\""
        ]
        lockProc.running = true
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
            if (Config.osdEnabled && Config.osdShowBrightness && BrightnessService.available)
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
        if (p === "power-saver" || p === "low-power" || p === "powersave" || p === "power" || p === "quiet") {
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

    // ---------- Одноразові процеси для sysfs / powerprofilesctl ----------
    property Process _brightnessIpcProc: Process {
        id: brightnessIpcProc
        command: [
            "sh", "-c",
            "d=\"" + BrightnessService.device.replace(/"/g, "") + "\"; " +
            "if [ -z \"$d\" ]; then " +
            "  for x in /sys/class/backlight/*; do [ -e \"$x\" ] || continue; readlink -f \"$x\" 2>/dev/null | grep -Eq 'eDP|LVDS|DSI' && { d=$(basename \"$x\"); break; }; done; " +
            "fi; " +
            "if [ -z \"$d\" ]; then " +
            "  for x in /sys/class/backlight/*; do [ -e \"$x\" ] || continue; [ \"$(cat \"$x/type\" 2>/dev/null)\" = \"raw\" ] && { d=$(basename \"$x\"); break; }; done; " +
            "fi; " +
            "if [ -z \"$d\" ]; then d=$(ls /sys/class/backlight 2>/dev/null | head -n1); fi; " +
            "if [ -n \"$d\" ] && [ -r \"/sys/class/backlight/$d/brightness\" ]; then " +
            "  printf '%s %s' \"$(cat \"/sys/class/backlight/$d/brightness\" 2>/dev/null)\" \"$(cat \"/sys/class/backlight/$d/max_brightness\" 2>/dev/null)\"; " +
            "fi"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                var trimmed = text.trim()
                if (trimmed === "") {
                    // Стаціонарний ПК без /sys/class/backlight — тиха обробка без помилок.
                    if (BrightnessService.available)
                        root.presentBrightness()
                    return
                }
                var p = trimmed.split(/\s+/)
                var cur = parseFloat(p[0])
                var max = parseFloat(p[1])
                if (!isNaN(max) && max > 0 && !isNaN(cur)) {
                    var v = Math.max(0, Math.min(1, cur / max))
                    root._lastBrightness = v
                    BrightnessService.refresh()
                    root.presentBrightness(v)
                } else if (BrightnessService.available) {
                    root.presentBrightness()
                }
            }
        }
    }

    property Process _lockProc: Process {
        id: lockProc
        property string kind: "capslock"
        stdout: StdioCollector {
            onStreamFinished: {
                var raw = text.trim()
                var isOn = false
                if (raw.indexOf("HYPR:") === 0) {
                    var hyprKey = lockProc.kind === "capslock" ? "capsLock" : "numLock"
                    try {
                        var parsed = JSON.parse(raw.slice(5))
                        var kbs = parsed && Array.isArray(parsed.keyboards) ? parsed.keyboards : []
                        var mainKb = null
                        for (var i = 0; i < kbs.length; ++i) {
                            if (kbs[i] && kbs[i].main === true) {
                                mainKb = kbs[i]
                                break
                            }
                        }
                        if (!mainKb && kbs.length > 0)
                            mainKb = kbs[0]
                        if (mainKb && mainKb[hyprKey] !== undefined)
                            isOn = mainKb[hyprKey] === true
                    } catch (e) {
                        isOn = false
                    }
                } else if (raw.indexOf("LED:") === 0) {
                    isOn = raw.slice(4).trim() === "1"
                } else {
                    isOn = raw === "1"
                }
                root.presentLockKey(lockProc.kind, isOn)
                if (root._pendingLockAgain) {
                    root._pendingLockAgain = false
                    root._lockDelayTimer.restart()
                }
            }
        }
    }

    property Process _audioIpcProc: Process {
        id: audioIpcProc
        property string kind: "volume"
        stdout: StdioCollector {
            onStreamFinished: {
                var out = text.trim()
                var m = out.match(/Volume:\s*([0-9]+(?:\.[0-9]+)?)/)
                var hasWpctl = m !== null
                var vol = hasWpctl ? parseFloat(m[1]) : NaN
                var isMuted = out.indexOf("[MUTED]") >= 0
                if (audioIpcProc.kind === "mic") {
                    if (hasWpctl && !isNaN(vol)) {
                        root._lastSourceVol = vol
                        root._lastSourceMuted = isMuted
                        root.presentMic(true, vol, isMuted)
                    } else {
                        root.presentMic(true)
                    }
                } else {
                    if (hasWpctl && !isNaN(vol)) {
                        root._lastSinkVol = vol
                        root._lastSinkMuted = isMuted
                        root.presentVolume(vol, isMuted)
                    } else {
                        root.presentVolume()
                    }
                }
            }
        }
    }

    property Process _powerProfileProc: Process {
        id: powerProfileProc
        command: [
            "sh", "-c",
            "p=''; " +
            "if command -v powerprofilesctl >/dev/null 2>&1; then p=$(powerprofilesctl get 2>/dev/null || true); fi; " +
            "if [ -z \"$p\" ] && [ -r /sys/firmware/acpi/platform_profile ]; then p=$(cat /sys/firmware/acpi/platform_profile 2>/dev/null || true); fi; " +
            "if [ -z \"$p\" ] && [ -r /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference ]; then p=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2>/dev/null || true); fi; " +
            "if [ -z \"$p\" ] && [ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor ]; then p=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || true); fi; " +
            "printf '%s' \"$p\""
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                var profile = text.trim()
                root.presentPowerProfile(profile !== "" ? profile : "balanced")
            }
        }
    }

    // ---------- Публічні IPC-методи ----------
    function showVolume() {
        if (!Config.osdEnabled || !Config.osdShowVolume) return "disabled"
        root._pendingAudioKind = "volume"
        _audioIpcTimer.restart()
        return "ok"
    }

    function showMic() {
        if (!Config.osdEnabled || !Config.osdShowMic) return "disabled"
        root._pendingAudioKind = "mic"
        _audioIpcTimer.restart()
        return "ok"
    }

    function showBrightness() {
        if (!Config.osdEnabled || !Config.osdShowBrightness) return "disabled"
        if (!brightnessIpcProc.running)
            brightnessIpcProc.running = true
        return "ok"
    }

    function _stepBrightness(delta) {
        if (!BrightnessService.available) {
            BrightnessService.findDevice()
            return "unavailable"
        }
        var base = BrightnessService.pending >= 0 ? BrightnessService.pending : BrightnessService.value
        var target = Math.max(0.01, Math.min(1.0, base + Number(delta)))
        BrightnessService.setBrightnessPercent(Math.round(target * 100))
        if (Config.osdEnabled && Config.osdShowBrightness)
            _brightnessStepTimer.restart()
        return "ok"
    }

    function brightnessUp() {
        return root._stepBrightness(0.05)
    }

    function brightnessDown() {
        return root._stepBrightness(-0.05)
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
        if (!powerProfileProc.running)
            powerProfileProc.running = true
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
