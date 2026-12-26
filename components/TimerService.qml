pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// TimerService — фоновий сервіс таймера й секундоміра на реальних мітках часу
// (`Date.now()`): ніколи не відстає у фоні й тримає суворо 0.0% CPU у простої.
//
// QML Timer працює ТІЛЬКИ коли запущено таймер або секундомір:
//   • 50 мс — лише коли вкладка TimerTab видима і йде секундомір (.cc);
//   • 250 мс — коли вкладка видима і йде таймер;
//   • 1000 мс — коли SidePanel закрито (оновлення компактної пігулки на TopBar).
// ============================================================================
QtObject {
    id: root

    property bool tabVisible: false
    property string subTab: "timer" // "timer" | "stopwatch"

    // ---------------- Countdown Timer ----------------
    property int timerTotalMs: 5 * 60 * 1000
    property int timerRemainingMs: 5 * 60 * 1000
    property bool timerRunning: false
    property double _timerEndEpoch: 0
    property string timerLabel: ""
    property bool soundEnabled: true
    property bool alarmRinging: false

    readonly property real timerProgress: root.timerTotalMs > 0
        ? Math.max(0.0, Math.min(1.0, root.timerRemainingMs / root.timerTotalMs))
        : 0.0

    // ---------------- Stopwatch ----------------
    property bool stopwatchRunning: false
    property double _swStartEpoch: 0
    property int _swAccumMs: 0
    property int stopwatchElapsedMs: 0
    property int _lastLapTotalMs: 0
    property var laps: []           // [{ num, lapMs, totalMs }]
    property int fastestLapNum: -1
    property int slowestLapNum: -1

    // ---------------- TopBar Badge ----------------
    readonly property bool hasActiveClock: root.timerRunning || root.stopwatchRunning || root.alarmRinging
    readonly property string barBadgeIcon: root.alarmRinging ? "󰀠" : (root.timerRunning ? "󰔛" : "󱎫")
    readonly property string barBadgeText: {
        if (root.alarmRinging)
            return "00:00"
        if (root.timerRunning)
            return root.formatHMS(root.timerRemainingMs, false)
        if (root.stopwatchRunning)
            return root.formatHMS(root.stopwatchElapsedMs, false)
        return ""
    }

    function _pad2(n) {
        var v = Math.max(0, Math.floor(n))
        return v < 10 ? ("0" + v) : String(v)
    }

    function formatHMS(ms, alwaysHours) {
        var totalSec = Math.max(0, Math.ceil(ms / 1000))
        if (root.stopwatchRunning && !root.timerRunning && !alwaysHours)
            totalSec = Math.max(0, Math.floor(ms / 1000))
        var h = Math.floor(totalSec / 3600)
        var m = Math.floor((totalSec % 3600) / 60)
        var s = totalSec % 60
        if (h > 0 || alwaysHours)
            return root._pad2(h) + ":" + root._pad2(m) + ":" + root._pad2(s)
        return root._pad2(m) + ":" + root._pad2(s)
    }

    function formatStopwatch(ms) {
        var clamped = Math.max(0, Math.floor(ms))
        var totalSec = Math.floor(clamped / 1000)
        var cc = Math.floor((clamped % 1000) / 10)
        var h = Math.floor(totalSec / 3600)
        var m = Math.floor((totalSec % 3600) / 60)
        var s = totalSec % 60
        var base = (h > 0 ? (root._pad2(h) + ":") : "") + root._pad2(m) + ":" + root._pad2(s)
        return base + "." + root._pad2(cc)
    }

    // ---------------- Timer Controls ----------------
    function dismissAlarm() {
        root.alarmRinging = false
        alarmAutoStop.stop()
    }

    function setTimerPreset(seconds) {
        root.dismissAlarm()
        root.timerRunning = false
        var ms = Math.max(1, Math.round(Number(seconds) || 60)) * 1000
        root.timerTotalMs = ms
        root.timerRemainingMs = ms
    }

    function setTimerHMS(h, m, s) {
        var totalSec = Math.max(0, Math.floor(Number(h) || 0)) * 3600
                     + Math.max(0, Math.floor(Number(m) || 0)) * 60
                     + Math.max(0, Math.floor(Number(s) || 0))
        if (totalSec <= 0)
            return false
        root.setTimerPreset(totalSec)
        return true
    }

    function startPauseTimer() {
        root.dismissAlarm()
        if (root.timerRunning) {
            root.timerRemainingMs = Math.max(0, Math.round(root._timerEndEpoch - Date.now()))
            root.timerRunning = false
        } else {
            if (root.timerRemainingMs <= 0)
                root.timerRemainingMs = Math.max(1000, root.timerTotalMs)
            root._timerEndEpoch = Date.now() + root.timerRemainingMs
            root.timerRunning = true
        }
    }

    function addOneMinute() {
        root.dismissAlarm()
        var extra = 60 * 1000
        root.timerTotalMs += extra
        if (root.timerRunning) {
            root._timerEndEpoch += extra
            root.timerRemainingMs = Math.max(0, Math.round(root._timerEndEpoch - Date.now()))
        } else {
            root.timerRemainingMs += extra
        }
    }

    function resetTimer() {
        root.dismissAlarm()
        root.timerRunning = false
        root.timerRemainingMs = root.timerTotalMs
    }

    function _syncLiveActivity() {
        if (!Config.capsuleSourceTimers) {
            LiveActivityService.dismiss("timer-active")
            return
        }
        if (root.timerRunning) {
            var label = root.timerLabel.trim() !== "" ? root.timerLabel.trim() : I18n.t("liveactivity.timer")
            LiveActivityService.start({
                id: "timer-active",
                title: label,
                detail: root.formatHMS(root.timerRemainingMs, false),
                progress: Math.max(0, Math.min(1, 1.0 - root.timerProgress)),
                glyph: "󰔛",
                persistent: true,
                source: "timers",
                actions: [
                    { id: "pause", label: I18n.t("liveactivity.pause"), icon: "󰏤" },
                    { id: "stop",  label: I18n.t("liveactivity.stop"),  icon: "󰓛" }
                ],
                onAction: function(act) {
                    if (act === "pause") root.startPauseTimer()
                    else if (act === "stop") root.resetTimer()
                }
            })
        } else if (root.stopwatchRunning) {
            LiveActivityService.start({
                id: "timer-active",
                title: I18n.t("liveactivity.stopwatch"),
                detail: root.formatHMS(root.stopwatchElapsedMs, false),
                progress: -1,
                glyph: "󱎫",
                persistent: true,
                source: "timers",
                actions: [
                    { id: "pause", label: I18n.t("liveactivity.pause"), icon: "󰏤" },
                    { id: "stop",  label: I18n.t("liveactivity.stop"),  icon: "󰓛" }
                ],
                onAction: function(act) {
                    if (act === "pause") root.startPauseStopwatch()
                    else if (act === "stop") root.resetStopwatch()
                }
            })
        } else if (!root.alarmRinging) {
            LiveActivityService.dismiss("timer-active")
        }
    }

    function _triggerTimerFinished() {
        root.timerRunning = false
        root.timerRemainingMs = 0
        root.alarmRinging = true
        alarmAutoStop.restart()
        if (Config.capsuleSourceTimers) {
            LiveActivityService.finish("timer-active", {
                failed: false,
                title: root.timerLabel.trim() !== "" ? root.timerLabel.trim() : I18n.t("liveactivity.timer"),
                detail: I18n.t("liveactivity.done")
            })
        }

        var title = root.timerLabel.trim() !== ""
            ? root.timerLabel.trim()
            : I18n.t("sidepanel.timer.notif_title")
        var body = I18n.t("sidepanel.timer.notif_body")

        CtrlService.sendNotification(title, body, "alarm-symbolic")

        if (root.soundEnabled) {
            DaemonService.send("media", {
                id: 0,
                cmd: "sound.play",
                args: { kind: "timer" }
            })
        }
    }

    // ---------------- Stopwatch Controls ----------------
    function startPauseStopwatch() {
        if (root.stopwatchRunning) {
            root._swAccumMs = Math.max(0, Math.round(root._swAccumMs + (Date.now() - root._swStartEpoch)))
            root.stopwatchElapsedMs = root._swAccumMs
            root.stopwatchRunning = false
        } else {
            root._swStartEpoch = Date.now()
            root.stopwatchRunning = true
        }
    }

    function recordLap() {
        if (!root.stopwatchRunning && root.stopwatchElapsedMs <= 0)
            return
        var total = root.stopwatchRunning
            ? Math.max(0, Math.round(root._swAccumMs + (Date.now() - root._swStartEpoch)))
            : root.stopwatchElapsedMs
        var lapMs = Math.max(1, total - root._lastLapTotalMs)
        root._lastLapTotalMs = total

        var num = root.laps.length + 1
        var next = [{ num: num, lapMs: lapMs, totalMs: total }].concat(root.laps)

        var fastNum = -1
        var slowNum = -1
        if (next.length >= 2) {
            var minVal = 1e15
            var maxVal = -1
            for (var i = 0; i < next.length; ++i) {
                if (next[i].lapMs < minVal) { minVal = next[i].lapMs; fastNum = next[i].num }
                if (next[i].lapMs > maxVal) { maxVal = next[i].lapMs; slowNum = next[i].num }
            }
            if (fastNum === slowNum) { fastNum = -1; slowNum = -1 }
        }
        root.fastestLapNum = fastNum
        root.slowestLapNum = slowNum
        root.laps = next
    }

    function resetStopwatch() {
        root.stopwatchRunning = false
        root._swAccumMs = 0
        root._swStartEpoch = 0
        root.stopwatchElapsedMs = 0
        root._lastLapTotalMs = 0
        root.laps = []
        root.fastestLapNum = -1
        root.slowestLapNum = -1
    }

    // ---------------- Adaptive Wall-Clock Ticker (0.0% idle CPU) ----------------
    function _tick() {
        var now = Date.now()
        if (root.timerRunning) {
            var rem = Math.round(root._timerEndEpoch - now)
            if (rem <= 0) {
                root._triggerTimerFinished()
            } else {
                root.timerRemainingMs = rem
            }
        }
        if (root.stopwatchRunning) {
            root.stopwatchElapsedMs = Math.max(0, Math.round(root._swAccumMs + (now - root._swStartEpoch)))
        }
        root._syncLiveActivity()
    }

    onTimerRunningChanged: root._syncLiveActivity()
    onStopwatchRunningChanged: root._syncLiveActivity()

    onTabVisibleChanged: {
        if (root.tabVisible && (root.timerRunning || root.stopwatchRunning))
            root._tick()
    }

    property Timer tickTimer: Timer {
        repeat: true
        running: root.timerRunning || root.stopwatchRunning
        interval: {
            if (root.tabVisible && root.stopwatchRunning)
                return 50
            if (root.tabVisible && root.timerRunning)
                return 250
            return 1000
        }
        onTriggered: root._tick()
    }

    property Timer alarmAutoStop: Timer {
        interval: 6500
        repeat: false
        onTriggered: root.alarmRinging = false
    }
}
