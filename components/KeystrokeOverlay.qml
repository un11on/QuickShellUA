import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

// ============================================================================
// KeystrokeOverlay — нативний Screenkey-оверлей для туторіалів і запису екрана.
// Завантажується через IdleLazyLoader (0 RAM / 0 fd коли вимкнений).
//   • Click-through (mask: Region {}, WlrKeyboardFocus.None)
//   • Автопауза при блокуванні, PolkitPrompt і вікнах менеджерів паролів
//   • Ніколи не пише натискання у файли чи логи
// ============================================================================
PanelWindow {
    id: root

    property bool activeStream: false
    property bool privacyBlocked: false

    property var currentKeys: []
    property int repeatCount: 1
    property bool capsuleVisible: false
    property string permHint: ""

    readonly property bool isPasswordWindow: {
        var aw = HyprService.activeWindow
        if (!aw) return false
        var hay = (String(aw["class"] || "") + " " + String(aw.title || "")).toLowerCase()
        return hay.indexOf("keepass") !== -1
            || hay.indexOf("bitwarden") !== -1
            || hay.indexOf("1password") !== -1
            || hay.indexOf("polkit") !== -1
            || hay.indexOf("pinentry") !== -1
            || hay.indexOf("askpass") !== -1
            || hay.indexOf("hyprlock") !== -1
            || hay.indexOf("password") !== -1
            || hay.indexOf("пароль") !== -1
    }

    readonly property bool effectivelyPaused: root.privacyBlocked || LockService.locked || root.isPasswordWindow

    visible: root.capsuleVisible || root.permHint !== ""
    color: "transparent"
    exclusiveZone: 0
    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    anchors {
        bottom: true
    }
    margins {
        bottom: 36
    }

    WlrLayershell.namespace: "qsua-keystroke"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Click-through: не перехоплює кліки миші
    mask: Region {}

    implicitWidth: Math.max(120, Math.min(640, (root.permHint !== "" ? permCard.implicitWidth : keyCapsule.implicitWidth) + 16))
    implicitHeight: Math.max(48, (root.permHint !== "" ? permCard.implicitHeight : keyCapsule.implicitHeight) + 12)

    Timer {
        id: hideTimer
        interval: 2200
        repeat: false
        onTriggered: {
            root.capsuleVisible = false
            root.currentKeys = []
            root.repeatCount = 1
        }
    }

    Timer {
        id: permHideTimer
        interval: 6000
        repeat: false
        onTriggered: root.permHint = ""
    }

    Process {
        id: evdevProc
        running: root.activeStream && !root.effectivelyPaused
        command: Config.keystrokeShortcutsOnly
            ? [Quickshell.shellDir + "/bin/qsua", "keystroke-stream", "--shortcuts-only"]
            : [Quickshell.shellDir + "/bin/qsua", "keystroke-stream"]

        stdout: SplitParser {
            onRead: function(line) {
                var s = String(line || "").trim()
                if (!s) return
                var msg = null
                try { msg = JSON.parse(s) } catch (e) { return }
                if (!msg) return
                if (msg.type === "error") {
                    if (msg.code === "permission_denied") {
                        root.permHint = I18n.t("keystroke.perm_hint")
                        permHideTimer.restart()
                    }
                    return
                }
                if (msg.type === "key" && Array.isArray(msg.keys) && msg.keys.length > 0) {
                    if (root.effectivelyPaused) return
                    root.permHint = ""
                    root.currentKeys = msg.keys
                    root.repeatCount = Math.max(1, Number(msg.count) || 1)
                    root.capsuleVisible = true
                    hideTimer.restart()
                }
            }
        }
    }

    onEffectivelyPausedChanged: {
        if (effectivelyPaused) {
            hideTimer.stop()
            root.capsuleVisible = false
            root.currentKeys = []
        }
    }

    Component.onDestruction: {
        hideTimer.stop()
        permHideTimer.stop()
        if (evdevProc.running)
            evdevProc.running = false
    }

    readonly property color solidSurface: Qt.rgba(
        Theme.cfgBg.r,
        Theme.cfgBg.g,
        Theme.cfgBg.b,
        Config.themeOpacity >= 0.999 ? 1.0 : Math.max(0.88, Config.themeOpacity)
    )

    // Капсула кейкапів
    Rectangle {
        id: keyCapsule
        visible: root.capsuleVisible && root.permHint === ""
        anchors.centerIn: parent
        implicitWidth: keysRow.implicitWidth + 24
        implicitHeight: 44
        radius: 14
        color: root.solidSurface
        border.width: 1
        border.color: Theme.softBorder

        Row {
            id: keysRow
            anchors.centerIn: parent
            spacing: 6

            Repeater {
                model: root.currentKeys

                delegate: Row {
                    required property var modelData
                    required property int index
                    spacing: 6

                    Text {
                        visible: index > 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: "+"
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.bold: true
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(28, keyCapTxt.implicitWidth + 16)
                        height: 28
                        radius: 7
                        color: Theme.bgSurface
                        border.width: 1
                        border.color: Theme.softBorder

                        Text {
                            id: keyCapTxt
                            anchors.centerIn: parent
                            text: String(modelData || "")
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }

            Rectangle {
                visible: root.repeatCount > 1
                anchors.verticalCenter: parent.verticalCenter
                width: repTxt.implicitWidth + 12
                height: 22
                radius: 11
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                border.width: 1
                border.color: Theme.accent

                Text {
                    id: repTxt
                    anchors.centerIn: parent
                    text: "×" + root.repeatCount
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.bold: true
                }
            }
        }
    }

    // Спокійна підказка про права на /dev/input/event* (якщо користувач не в групі input)
    Rectangle {
        id: permCard
        visible: root.permHint !== ""
        anchors.centerIn: parent
        implicitWidth: Math.min(580, permTxt.implicitWidth + 28)
        implicitHeight: 40
        radius: 12
        color: root.solidSurface
        border.width: 1
        border.color: Theme.accentYellow

        Text {
            id: permTxt
            anchors.centerIn: parent
            text: root.permHint
            color: Theme.accentYellow
            font.family: Theme.fontMono
            font.pixelSize: 11
        }
    }
}
