import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pam
import Quickshell.Services.UPower
import "translations"

// ============================================================================
// LockScreen — нативний екран блокування QuickShellUA на базі `WlSessionLock`.
//
// Створює `WlSessionLockSurface` для кожного підключеного монітора.
// Авторизація виконується через нативний `bin/qsua auth` (stdin, без libpam-dev)
// із безпечним fallback на `Quickshell.Services.Pam.PamContext`.
// ============================================================================
Scope {
    id: lockRoot

    property string currentTimeStr: Qt.formatTime(new Date(), "HH:mm")
    property string currentDateStr: _formatLocalizedDate(new Date())
    property string currentUser: Quickshell.env("USER") || "user"

    // Shared auth state across lock session
    property bool authenticating: false
    property string errorText: ""
    property int shakeNonce: 0
    property string _pendingPassword: ""

    // Native UPower laptop battery status (0 Process, 0 sysfs shell calls)
    readonly property var _upDev: UPower.displayDevice
    readonly property bool batteryPresent: !!(_upDev && _upDev.ready && _upDev.isLaptopBattery)
    readonly property int batteryPercent: {
        if (!batteryPresent || !_upDev) return 0
        var p = Number(_upDev.percentage || 0)
        if (!isFinite(p) || p < 0) return 0
        return Math.max(0, Math.min(100, Math.round(p <= 1.0 ? p * 100 : p)))
    }
    readonly property bool batteryCharging: batteryPresent && _upDev
        && (_upDev.state === UPowerDeviceState.Charging || _upDev.state === UPowerDeviceState.FullyCharged)

    function _formatLocalizedDate(dt) {
        var loc = Config.interfaceLanguage === "uk" ? Qt.locale("uk_UA") : Qt.locale("en_US")
        return dt.toLocaleDateString(loc, "dddd, d MMMM")
    }

    function _refreshClock() {
        var now = new Date()
        lockRoot.currentTimeStr = Qt.formatTime(now, "HH:mm")
        lockRoot.currentDateStr = lockRoot._formatLocalizedDate(now)
    }

    function _resetAuthState() {
        lockRoot.authenticating = false
        lockRoot.errorText = ""
        lockRoot._pendingPassword = ""
    }

    function submitPassword(pw) {
        if (lockRoot.authenticating)
            return
        var pass = String(pw || "")
        if (pass.length === 0)
            return
        lockRoot.authenticating = true
        lockRoot.errorText = ""
        lockRoot._pendingPassword = pass
        pamContext.start()
    }

    // Native PAM authentication via Quickshell.Services.Pam
    PamContext {
        id: pamContext
        config: "login"

        onResponseRequiredChanged: {
            if (responseRequired) {
                pamContext.respond(lockRoot._pendingPassword)
            }
        }

        onCompleted: function(result) {
            lockRoot._pendingPassword = ""
            lockRoot.authenticating = false
            if (result === PamResult.Success) {
                lockRoot.errorText = ""
                LockService.unlock()
            } else {
                lockRoot.errorText = I18n.t("lockscreen.wrong_password")
                lockRoot.shakeNonce++
            }
        }
    }

    // Clock timer runs ONLY while locked (0% idle CPU when unlocked)
    Timer {
        id: clockTimer
        interval: 1000
        repeat: true
        running: LockService.locked
        onTriggered: lockRoot._refreshClock()
    }

    Connections {
        target: LockService
        function onLockedChanged() {
            if (LockService.locked) {
                lockRoot._resetAuthState()
                lockRoot._refreshClock()
                if (Config.audioAutoPauseOnLock && MediaAudioService.active)
                    MediaAudioService.pauseAll("screen_lock")
            } else {
                lockRoot._resetAuthState()
                Qt.callLater(gc)
            }
        }
    }

    WlSessionLock {
        id: sessionLock
        locked: LockService.locked

        surface: Component {
            WlSessionLockSurface {
                id: lockSurface
                color: Theme.bgCrust

                readonly property bool isPrimary: {
                    if (LockService.primaryScreenName !== "" && lockSurface.screen)
                        return String(lockSurface.screen.name) === LockService.primaryScreenName
                    return Quickshell.screens.length > 0 && lockSurface.screen === Quickshell.screens[0]
                }

                // Confirmation state for Suspend / Reboot buttons (prevents accidental clicks)
                property string confirmAction: ""
                Timer {
                    id: confirmResetTimer
                    interval: 4000
                    repeat: false
                    onTriggered: lockSurface.confirmAction = ""
                }

                function triggerPowerAction(actionId) {
                    if (lockSurface.confirmAction === actionId) {
                        lockSurface.confirmAction = ""
                        confirmResetTimer.stop()
                        if (actionId === "suspend" || actionId === "reboot")
                            CtrlService.systemPower(actionId)
                    } else {
                        lockSurface.confirmAction = actionId
                        confirmResetTimer.restart()
                    }
                }

                // ---------------- Pre-Lock Freeze / Wallpaper Background + Smooth Blur ----------------
                readonly property string screenName: lockSurface.screen && lockSurface.screen.name
                    ? String(lockSurface.screen.name) : ""
                readonly property string prelockUrl: LockService.locked && LockService.prelockFrames && lockSurface.screenName !== ""
                    ? String(LockService.prelockFrames[lockSurface.screenName] || "") : ""
                property real blurProgress: 0.0

                NumberAnimation {
                    id: freezeToBlurAnim
                    target: lockSurface
                    property: "blurProgress"
                    from: 0.0
                    to: 0.55
                    duration: 320
                    easing.type: Easing.OutCubic
                }

                Component.onCompleted: {
                    if (LockService.locked)
                        freezeToBlurAnim.restart()
                }

                Image {
                    id: wallImg
                    anchors.fill: parent
                    // Prefer per-monitor pre-lock freeze frame for seamless blur-in;
                    // fallback to current wallpaper; cleared immediately on unlock.
                    source: {
                        if (!LockService.locked) return ""
                        if (lockSurface.prelockUrl !== "") return lockSurface.prelockUrl
                        return WallpaperService.currentPath ? ("file://" + WallpaperService.currentPath) : ""
                    }
                    sourceSize.width: Math.max(1, Math.round(width * Screen.devicePixelRatio * 0.5))
                    sourceSize.height: Math.max(1, Math.round(height * Screen.devicePixelRatio * 0.5))
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    smooth: true
                    visible: false
                }

                MultiEffect {
                    anchors.fill: parent
                    source: wallImg
                    visible: wallImg.status === Image.Ready
                    blurEnabled: true
                    blur: lockSurface.blurProgress
                    blurMax: 32
                    autoPaddingEnabled: false
                }

                // Fallback gradient when no wallpaper is configured
                Rectangle {
                    anchors.fill: parent
                    visible: wallImg.status !== Image.Ready
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Theme.bgCrust }
                        GradientStop { position: 1.0; color: Theme.bgMantle }
                    }
                }

                // Soft theme-tinted scrim for legible typography
                Rectangle {
                    anchors.fill: parent
                    color: Qt.rgba(Theme.bgCrust.r, Theme.bgCrust.g, Theme.bgCrust.b, Theme.isLightTheme ? 0.36 : 0.48)
                }

                // Winter atmosphere (mood veil / 3-layer snow / bokeh & sparkles / aurora / micro-LED garland)
                WinterBackdropEffect {
                    anchors.fill: parent
                    active: LockService.locked && Theme.winterAnyFeatureActive
                    showTopGarland: Theme.winterGarlandActive
                    allowAurora: true
                    allowBokeh: true
                    allowMood: true
                }

                // Single-instance static frost glass rim & festive decor (baubles + snowman/gifts/candy canes)
                ThemeEffectOverlay {
                    anchors.fill: parent
                    radius: 0
                    showParticles: false
                    showBorder: false
                    showWinterBaubles: true
                    showFestiveDecor: true
                    baublesPlacement: "both"
                    baublesLeftInset: 36
                    baublesRightInset: 36
                    festiveHeroScale: true
                    suspended: !LockService.locked
                }

                // ---------------- Secondary Monitor Minimalist Clock ----------------
                ColumnLayout {
                    visible: !lockSurface.isPrimary
                    anchors.centerIn: parent
                    spacing: 8

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: lockRoot.currentTimeStr
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 72
                        font.weight: Font.Bold
                    }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: lockRoot.currentDateStr
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 18
                    }
                }

                // ---------------- Primary Monitor Full Lock Experience ----------------
                Item {
                    visible: lockSurface.isPrimary
                    anchors.fill: parent

                    // Top: Expressive Clock & Date
                    ColumnLayout {
                        id: clockBlock
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: Math.max(48, parent.height * 0.11)
                        spacing: 6

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: lockRoot.currentTimeStr
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 82
                            font.weight: Font.Bold
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: lockRoot.currentDateStr
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 17
                            font.capitalization: Font.Capitalize
                        }
                    }

                    // Center: Frosted Glass Auth Card + Optional Mini Player
                    ColumnLayout {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: 24
                        width: Math.min(390, parent.width - 48)
                        spacing: 16

                        // Auth Card
                        Rectangle {
                            id: authCard
                            Layout.fillWidth: true
                            implicitHeight: authCol.implicitHeight + 44
                            radius: Theme.radiusLg
                            color: Theme.glassPopup
                            border.color: lockRoot.errorText !== ""
                                ? Theme.accentRed
                                : Theme.glassBorderFocus
                            border.width: 1

                            property real shakeOffset: 0
                            transform: Translate { x: authCard.shakeOffset }

                            SequentialAnimation {
                                id: shakeAnim
                                NumberAnimation { target: authCard; property: "shakeOffset"; to: -12; duration: 48; easing.type: Easing.InOutQuad }
                                NumberAnimation { target: authCard; property: "shakeOffset"; to:  12; duration: 64; easing.type: Easing.InOutQuad }
                                NumberAnimation { target: authCard; property: "shakeOffset"; to:  -9; duration: 56; easing.type: Easing.InOutQuad }
                                NumberAnimation { target: authCard; property: "shakeOffset"; to:   8; duration: 52; easing.type: Easing.InOutQuad }
                                NumberAnimation { target: authCard; property: "shakeOffset"; to:  -4; duration: 44; easing.type: Easing.InOutQuad }
                                NumberAnimation { target: authCard; property: "shakeOffset"; to:   0; duration: 40; easing.type: Easing.OutQuad }
                            }

                            Connections {
                                target: lockRoot
                                function onShakeNonceChanged() {
                                    if (lockRoot.shakeNonce > 0) {
                                        pwInput.text = ""
                                        shakeAnim.restart()
                                        pwInput.forceActiveFocus()
                                    }
                                }
                            }

                            ColumnLayout {
                                id: authCol
                                anchors.fill: parent
                                anchors.margins: 22
                                spacing: 14

                                // User Avatar + Name
                                RowLayout {
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 12

                                    Rectangle {
                                        width: 44
                                        height: 44
                                        radius: 22
                                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰀄"
                                            color: Theme.accent
                                            font.family: Theme.fontMono
                                            font.pixelSize: 22
                                        }
                                    }

                                    ColumnLayout {
                                        spacing: 2
                                        Text {
                                            text: lockRoot.currentUser
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 16
                                            font.bold: true
                                        }
                                        Text {
                                            text: I18n.t("lockscreen.enter_password")
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.weight: Theme.fontWeightRegular
                                            font.pixelSize: 11
                                        }
                                    }
                                }

                                // Password Input Field
                                Rectangle {
                                    id: pwBox
                                    Layout.fillWidth: true
                                    height: 44
                                    radius: Theme.radiusMd
                                    color: Theme.glassCard
                                    border.color: pwInput.activeFocus
                                        ? Theme.borderFocus
                                        : Theme.glassBorder
                                    border.width: 1

                                    property bool showPassword: false

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 14
                                        anchors.rightMargin: 6
                                        spacing: 6

                                        TextInput {
                                            id: pwInput
                                            Layout.fillWidth: true
                                            Layout.alignment: Qt.AlignVCenter
                                            color: Theme.text
                                            selectionColor: Theme.accent
                                            font.family: Theme.fontUi
                                            font.pixelSize: 14
                                            echoMode: pwBox.showPassword ? TextInput.Normal : TextInput.Password
                                            passwordCharacter: "•"
                                            enabled: !lockRoot.authenticating
                                            clip: true
                                            focus: true

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: I18n.t("lockscreen.password_placeholder")
                                                color: Theme.textMuted
                                                font.family: Theme.fontUi
                                                font.weight: Theme.fontWeightRegular
                                                font.pixelSize: 13
                                                visible: pwInput.text.length === 0
                                            }

                                            Keys.onReturnPressed: lockRoot.submitPassword(pwInput.text)
                                            Keys.onEnterPressed: lockRoot.submitPassword(pwInput.text)
                                            Keys.onEscapePressed: {
                                                pwInput.text = ""
                                                lockRoot.errorText = ""
                                            }

                                            Component.onCompleted: {
                                                if (lockSurface.isPrimary)
                                                    pwInput.forceActiveFocus()
                                            }
                                        }

                                        // Show/Hide password toggle
                                        Rectangle {
                                            width: 30
                                            height: 30
                                            radius: Theme.radiusSm
                                            color: eyeMa.containsMouse ? Theme.glassCardHover : "transparent"

                                            Text {
                                                anchors.centerIn: parent
                                                text: pwBox.showPassword ? "󰈉" : "󰈈"
                                                color: Theme.textMuted
                                                font.family: Theme.fontMono
                                                font.pixelSize: 15
                                            }
                                            MouseArea {
                                                id: eyeMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    pwBox.showPassword = !pwBox.showPassword
                                                    pwInput.forceActiveFocus()
                                                }
                                            }
                                        }

                                        // Submit / Spinner button
                                        Rectangle {
                                            width: 34
                                            height: 34
                                            radius: Theme.radiusSm
                                            color: submitMa.containsMouse
                                                ? Theme.accent
                                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.25)
                                            border.color: Theme.accent
                                            border.width: 1

                                            Text {
                                                id: submitIcon
                                                anchors.centerIn: parent
                                                text: lockRoot.authenticating ? "󰑓" : "󰁔"
                                                color: submitMa.containsMouse ? Theme.textDark : Theme.text
                                                font.family: Theme.fontMono
                                                font.pixelSize: 16

                                                RotationAnimation on rotation {
                                                    from: 0; to: 360; duration: 900
                                                    loops: Animation.Infinite
                                                    running: lockRoot.authenticating
                                                }
                                            }

                                            MouseArea {
                                                id: submitMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                enabled: !lockRoot.authenticating
                                                onClicked: lockRoot.submitPassword(pwInput.text)
                                            }
                                        }
                                    }
                                }

                                // Keyboard Layout & CapsLock Status Row
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    // Current keyboard layout pill
                                    Rectangle {
                                        visible: layoutLabel.text.length > 0
                                        height: 24
                                        width: layoutLabel.implicitWidth + 16
                                        radius: 12
                                        color: Theme.glassCard
                                        border.color: Theme.softBorder
                                        border.width: 1

                                        Text {
                                            id: layoutLabel
                                            anchors.centerIn: parent
                                            text: {
                                                var l = CompositorService.layout && CompositorService.layout.layoutString
                                                    ? String(CompositorService.layout.layoutString) : ""
                                                return l.length > 18 ? l.slice(0, 18) : l
                                            }
                                            color: Theme.textSub
                                            font.family: Theme.fontUi
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }

                                    // CapsLock warning pill
                                    Rectangle {
                                        visible: CompositorService.capsLock
                                        height: 24
                                        width: capsRow.implicitWidth + 16
                                        radius: 12
                                        color: Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.20)
                                        border.color: Theme.accentYellow
                                        border.width: 1

                                        RowLayout {
                                            id: capsRow
                                            anchors.centerIn: parent
                                            spacing: 5
                                            Text {
                                                text: "󰪛"
                                                color: Theme.accentYellow
                                                font.family: Theme.fontMono
                                                font.pixelSize: 12
                                            }
                                            Text {
                                                text: I18n.t("lockscreen.capslock_on")
                                                color: Theme.accentYellow
                                                font.family: Theme.fontUi
                                                font.pixelSize: 10
                                                font.bold: true
                                            }
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    // Error label
                                    Text {
                                        visible: lockRoot.errorText !== ""
                                        text: lockRoot.errorText
                                        color: Theme.accentRed
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.bold: true
                                    }
                                }
                            }
                        }

                        // Optional Mini Media Player (when a track is active)
                        Rectangle {
                            visible: MediaService.hasPlayer
                            Layout.fillWidth: true
                            implicitHeight: mediaCol.implicitHeight + 24
                            radius: Theme.radiusLg
                            color: Theme.glassPopup
                            border.color: Theme.glassBorder
                            border.width: 1

                            ColumnLayout {
                                id: mediaCol
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    Rectangle {
                                        width: 42
                                        height: 42
                                        radius: Theme.radiusSm
                                        color: Theme.glassCard
                                        clip: true

                                        Image {
                                            anchors.fill: parent
                                            source: MediaService.artUrl || ""
                                            sourceSize.width: 84
                                            sourceSize.height: 84
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            cache: false
                                            visible: status === Image.Ready
                                        }
                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰎆"
                                            color: Theme.accent
                                            font.family: Theme.fontMono
                                            font.pixelSize: 18
                                            visible: !MediaService.artUrl
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 2

                                        Text {
                                            Layout.fillWidth: true
                                            text: MediaService.title || ""
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                            font.bold: true
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: MediaService.artist || ""
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.weight: Theme.fontWeightRegular
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                            visible: text.length > 0
                                        }
                                    }

                                    // Compact playback buttons
                                    RowLayout {
                                        spacing: 4

                                        Repeater {
                                            model: [
                                                { icon: "󰒮", action: "prev" },
                                                { icon: MediaService.playing ? "󰏤" : "󰐊", action: "toggle" },
                                                { icon: "󰒭", action: "next" }
                                            ]
                                            delegate: Rectangle {
                                                id: mpBtn
                                                required property var modelData
                                                width: 30
                                                height: 30
                                                radius: 15
                                                color: mpMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                                                border.color: mpMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder
                                                border.width: 1

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: mpBtn.modelData.icon
                                                    color: Theme.text
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 14
                                                }
                                                MouseArea {
                                                    id: mpMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (mpBtn.modelData.action === "prev") MediaService.previous()
                                                        else if (mpBtn.modelData.action === "next") MediaService.next()
                                                        else MediaService.playPause()
                                                        pwInput.forceActiveFocus()
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // GPU Audio Visualizer strip
                                AudioVisualizer {
                                    Layout.fillWidth: true
                                    height: 22
                                    visible: MediaService.playing
                                    running: LockService.locked && MediaService.playing
                                    barCount: 24
                                    styleMode: Config.mediaPlayerVisualizerStyle
                                    primaryColor: Theme.accent
                                    secondaryColor: Theme.accentSecondary
                                }
                            }
                        }
                    }

                    // Bottom Status Bar: Battery + Quick Power Actions (Suspend / Reboot with 2-click confirm)
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 28
                        height: 40
                        width: bottomRow.implicitWidth + 24
                        radius: 20
                        color: Theme.glassPopup
                        border.color: Theme.glassBorder
                        border.width: 1

                        RowLayout {
                            id: bottomRow
                            anchors.centerIn: parent
                            spacing: 10

                            // Battery indicator (laptops)
                            RowLayout {
                                visible: lockRoot.batteryPresent
                                spacing: 5
                                Text {
                                    text: lockRoot.batteryCharging ? "󰂄" : "󰁹"
                                    color: lockRoot.batteryPercent <= 20 ? Theme.accentRed : Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 14
                                }
                                Text {
                                    text: lockRoot.batteryPercent + "%"
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                            }

                            Rectangle {
                                visible: lockRoot.batteryPresent
                                width: 1
                                height: 16
                                color: Theme.softBorder
                            }

                            // Suspend button
                            Rectangle {
                                height: 28
                                width: suspendRow.implicitWidth + 16
                                radius: 14
                                color: suspendMa.containsMouse ? Theme.glassCardHover : "transparent"

                                RowLayout {
                                    id: suspendRow
                                    anchors.centerIn: parent
                                    spacing: 5
                                    Text {
                                        text: "󰤄"
                                        color: lockSurface.confirmAction === "suspend" ? Theme.accentYellow : Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 14
                                    }
                                    Text {
                                        text: lockSurface.confirmAction === "suspend"
                                            ? I18n.t("lockscreen.confirm_again")
                                            : I18n.t("lockscreen.suspend")
                                        color: lockSurface.confirmAction === "suspend" ? Theme.accentYellow : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.bold: lockSurface.confirmAction === "suspend"
                                    }
                                }
                                MouseArea {
                                    id: suspendMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        lockSurface.triggerPowerAction("suspend")
                                        pwInput.forceActiveFocus()
                                    }
                                }
                            }

                            // Reboot button
                            Rectangle {
                                height: 28
                                width: rebootRow.implicitWidth + 16
                                radius: 14
                                color: rebootMa.containsMouse ? Theme.glassCardHover : "transparent"

                                RowLayout {
                                    id: rebootRow
                                    anchors.centerIn: parent
                                    spacing: 5
                                    Text {
                                        text: "󰜉"
                                        color: lockSurface.confirmAction === "reboot" ? Theme.accentRed : Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 14
                                    }
                                    Text {
                                        text: lockSurface.confirmAction === "reboot"
                                            ? I18n.t("lockscreen.confirm_again")
                                            : I18n.t("lockscreen.reboot")
                                        color: lockSurface.confirmAction === "reboot" ? Theme.accentRed : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.bold: lockSurface.confirmAction === "reboot"
                                    }
                                }
                                MouseArea {
                                    id: rebootMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        lockSurface.triggerPowerAction("reboot")
                                        pwInput.forceActiveFocus()
                                    }
                                }
                            }
                        }
                    }

                    // Clicking anywhere on background returns focus to password input
                    MouseArea {
                        anchors.fill: parent
                        z: -1
                        onClicked: pwInput.forceActiveFocus()
                    }
                }
            }
        }
    }
}
