import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "."

// ============================================================================
// Audio Control Popup.
//
// Компактне вікно керування звуком, що відкривається з кнопки гучності TopBar.
// Backend: PipeWire через Quickshell.Services.Pipewire. Гучність, mute та
// рівень входу змінюються напряму через PwNodeAudio; перемикання default
// sink/source — через preferredDefaultAudioSink/Source з wpctl як гарантією
// негайного застосування. Маршрутизація окремих потоків виконується через
// media.audio.move_stream (нативний PipeWire-Pulse протокол у qsua daemon).
//
// Геометрія вікна фіксована: Theme Effects не впливають на розмір чи позицію.
// ============================================================================
PopupWindow {
    id: root

    implicitWidth: DisplayScaleService.clampPopupWidth(screen, 430)
    implicitHeight: DisplayScaleService.clampPopupHeight(screen, 620)
    visible: false
    grabFocus: !Config.screenshotMode
    color: "transparent"

    // ---------- View state ----------
    property string currentTab: "output" // "output" | "input" | "streams"
    property string errorKey: ""
    property string errorRaw: ""
    readonly property string errorText: root.errorRaw.length > 0
        ? root.errorRaw
        : (root.errorKey !== "" ? I18n.t(root.errorKey) : "")
    property bool animating: false
    property bool routingServiceAvailable: MediaAudioService.active && MediaAudioService.audioAvailable
    property bool wpctlAvailable: false
    property string settingsCommand: ""

    // ---------- PipeWire state ----------
    readonly property var sink: AudioService.sink
    readonly property var source: AudioService.source
    readonly property real sinkVolume: sink && sink.audio ? sink.audio.volume : 0.0
    readonly property bool sinkMuted: sink && sink.audio ? sink.audio.muted : false
    readonly property real sourceVolume: source && source.audio ? source.audio.volume : 0.0
    readonly property bool sourceMuted: source && source.audio ? source.audio.muted : false
    readonly property real sourcePeak: root.sourceMuted
        ? 0.0
        : Math.max(0, Math.min(1, Math.max(MediaAudioService.micPeak, peakMonitor.peak * 1.2)))
    readonly property bool peakSupported: {
        if (!source || !source.audio)
            return false
        var channels = source.audio.channels || []
        for (var i = 0; i < channels.length; ++i) {
            var channel = channels[i]
            if (channel === PwAudioChannel.Unknown
                    || channel >= PwAudioChannel.AuxRangeStart)
                return false
        }
        return channels.length > 0
    }

    readonly property var trackedNodes: root.buildTrackedNodes()
    readonly property var sinkList: root.buildDeviceList(true)
    readonly property var sourceList: root.buildDeviceList(false)
    readonly property var streamList: root.buildStreamList()
    readonly property int streamCount: streamList.length

    PwObjectTracker { objects: root.visible ? root.trackedNodes : [] }

    PwNodePeakMonitor {
        id: peakMonitor
        node: root.source
        enabled: false
    }

    function updatePeakMonitor() {
        var onInput = root.visible && root.currentTab === "input"
        peakMonitor.enabled = root.peakSupported && onInput
        if (onInput && MediaAudioService.active) {
            MediaAudioService.startMicMeter()
        } else {
            MediaAudioService.stopMicMeter()
            if (!root.visible && MediaAudioService.voiceCheckState !== "idle")
                MediaAudioService.cancelVoiceCheck()
        }
    }

    Component.onDestruction: {
        MediaAudioService.stopMicMeter()
    }

    Component.onCompleted: {
        currentTab = AudioService.lastTab
        updatePeakMonitor()
    }
    onSourceChanged: updatePeakMonitor()
    onPeakSupportedChanged: updatePeakMonitor()
    onCurrentTabChanged: {
        AudioService.lastTab = currentTab
        updatePeakMonitor()
    }

    onVisibleChanged: {
        if (visible) {
            currentTab = AudioService.lastTab
            root.clearError()
            animating = true
            animTimer.restart()
        } else {
            animating = false
            animTimer.stop()
            errorTimer.stop()
            root.clearError()
        }
        updatePeakMonitor()
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.visible
        onActivated: root.visible = false
    }

    Timer {
        id: animTimer
        interval: Theme.animNormal + 80
        onTriggered: root.animating = false
    }

    Timer {
        id: errorTimer
        interval: 4500
        onTriggered: root.clearError()
    }

    onErrorTextChanged: {
        if (errorText.length > 0)
            errorTimer.restart()
    }

    // =========================================================================
    // Helpers
    // =========================================================================
    function buildTrackedNodes() {
        var values = Pipewire.nodes.values || []
        var out = []
        for (var i = 0; i < values.length; ++i) {
            var node = values[i]
            if (!node || !node.audio)
                continue
            var type = node.type
            if (node.isStream) {
                if ((type & PwNodeType.AudioOutStream) === PwNodeType.AudioOutStream)
                    out.push(node)
            } else if ((type & PwNodeType.AudioSink) === PwNodeType.AudioSink) {
                out.push(node)
            } else if ((type & PwNodeType.AudioSource) === PwNodeType.AudioSource) {
                out.push(node)
            }
        }
        return out
    }

    readonly property bool eqActive: MediaAudioService.eqPreset !== "flat" && Config.audioEqPreset !== "flat"
    readonly property var displaySink: {
        if (root.eqActive && MediaAudioService.eqTargetSink !== "") {
            var values = Pipewire.nodes.values || []
            for (var i = 0; i < values.length; ++i) {
                var n = values[i]
                if (n && String(n.name || "") === MediaAudioService.eqTargetSink)
                    return n
            }
        }
        return root.sink
    }

    function eqPresetDisplayName(p) {
        if (p === "bass") return "Bass Boost"
        if (p === "voice") return "Voice"
        if (p === "night") return "Night"
        return "Flat"
    }

    function isInternalEqNode(node) {
        if (!node) return false
        var name = String(node.name || "").toLowerCase()
        var desc = String(node.description || "").toLowerCase()
        var nick = String(node.nickname || "").toLowerCase()
        return name === "qsua_eq_sink" || name === "qsua_eq_playback"
            || name.indexOf("qsua_eq") === 0 || name.indexOf("quickshellua_eq") === 0
            || desc.indexOf("quickshellua eq") >= 0 || nick.indexOf("quickshellua eq") >= 0
    }

    function buildDeviceList(isSink) {
        var values = Pipewire.nodes.values || []
        var fallback = isSink ? Pipewire.defaultAudioSink : Pipewire.defaultAudioSource
        var out = []
        for (var i = 0; i < values.length; ++i) {
            var node = values[i]
            if (!node || node.isStream || !node.audio)
                continue
            var type = node.type
            if (isSink) {
                if ((type & PwNodeType.AudioSink) !== PwNodeType.AudioSink)
                    continue
                if (root.isInternalEqNode(node))
                    continue
            } else {
                if ((type & PwNodeType.AudioSource) !== PwNodeType.AudioSource)
                    continue
                if (String(node.name || "").indexOf(".monitor") >= 0)
                    continue
            }
            out.push(node)
        }
        out.sort(function(a, b) {
            var activeNode = isSink ? root.displaySink : fallback
            var ad = a === activeNode
            var bd = b === activeNode
            if (ad !== bd)
                return ad ? -1 : 1
            return root.nodeTitle(a).toLowerCase().localeCompare(
                root.nodeTitle(b).toLowerCase(), "uk")
        })
        return out
    }

    function buildStreamList() {
        var values = Pipewire.nodes.values || []
        var out = []
        for (var i = 0; i < values.length; ++i) {
            var node = values[i]
            if (!node || !node.isStream || !node.audio)
                continue
            if ((node.type & PwNodeType.AudioOutStream) !== PwNodeType.AudioOutStream)
                continue
            if (root.isInternalEqNode(node))
                continue
            out.push(node)
        }
        out.sort(function(a, b) {
            return root.streamTitle(a).toLowerCase().localeCompare(
                root.streamTitle(b).toLowerCase(), "uk")
        })
        return out
    }

    function nodeTitle(node) {
        if (!node)
            return ""
        var nick = String(node.nickname || "").trim()
        var desc = String(node.description || "").trim()
        var name = String(node.name || "").trim()
        if (nick.length > 0)
            return nick
        if (desc.length > 0)
            return desc
        return name.length > 0 ? name : I18n.t("audiocontrolpopup.audio_device")
    }

    function deviceTag(node) {
        if (!node)
            return ""
        var desc = String(node.description || "")
        if (desc.indexOf("GB206") >= 0)
            return "GPU"
        if (desc.indexOf("Chipset") >= 0)
            return I18n.t("audiocontrolpopup.integrated")
        return ""
    }

    // Дружня назва пристрою. Якщо два вузли мають однаковий nickname
    // (типово HDMI 0…3 на різних картах), додаємо короткий дискримінатор,
    // інакше користувач бачить у списку дві однакові назви.
    function deviceTitle(node, isSink) {
        var base = nodeTitle(node)
        var list = isSink ? root.sinkList : root.sourceList
        var duplicate = false
        for (var i = 0; i < list.length; ++i) {
            if (list[i] !== node && nodeTitle(list[i]) === base) {
                duplicate = true
                break
            }
        }
        if (!duplicate)
            return base
        var tag = deviceTag(node)
        return tag.length > 0 ? base + " · " + tag : base
    }

    function connectionLabel(node) {
        if (!node)
            return I18n.t("audiocontrolpopup.none")
        var props = node.properties || ({})
        var bus = String(props["device.bus"] || "").toLowerCase()
        var api = String(props["device.api"] || "").toLowerCase()
        var name = String(node.name || "").toLowerCase()
        var nick = String(node.nickname || "").toLowerCase()
        var icon = String(props["device.icon_name"] || "").toLowerCase()

        if (bus === "bluetooth" || api.indexOf("bluez") >= 0
                || name.indexOf("bluez") === 0)
            return "Bluetooth"
        if (nick.indexOf("hdmi") >= 0 || name.indexOf("hdmi") >= 0)
            return "HDMI"
        if (bus === "usb" || api.indexOf("usb") >= 0)
            return "USB"
        if (bus === "pci")
            return I18n.t("audiocontrolpopup.integrated")
        if (icon.indexOf("headset") >= 0 || icon.indexOf("headphone") >= 0)
            return I18n.t("audiocontrolpopup.headphones")
        if (icon.indexOf("speaker") >= 0)
            return I18n.t("audiocontrolpopup.speakers")
        return I18n.t("audiocontrolpopup.audio")
    }

    function deviceIcon(node, isSource) {
        if (isSource)
            return node && node.audio && node.audio.muted ? "󰍭" : "󰍬"
        if (!node)
            return "󰕾"
        var connection = connectionLabel(node)
        if (connection === "Bluetooth")
            return "󰋋"
        if (connection === "HDMI")
            return "󰍹"
        if (connection === "USB")
            return "󰕾"
        var props = node.properties || ({})
        var icon = String(props["device.icon_name"] || "").toLowerCase()
        if (icon.indexOf("headset") >= 0 || icon.indexOf("headphone") >= 0)
            return "󰋋"
        if (icon.indexOf("speaker") >= 0)
            return "󰓆"
        return "󰕾"
    }

    function deviceSubtitle(node, isSource) {
        if (!node)
            return I18n.t("audiocontrolpopup.device_unavailable")
        var parts = []
        var connection = connectionLabel(node)
        if (connection.length > 0)
            parts.push(connection)
        var desc = String(node.description || "").trim()
        if (desc.length > 0 && desc !== nodeTitle(node))
            parts.push(desc)
        var active = isSource ? Pipewire.defaultAudioSource : Pipewire.defaultAudioSink
        parts.push(node === active ? I18n.t("audiocontrolpopup.active") : I18n.t("audiocontrolpopup.available"))
        return parts.join(" · ")
    }

    function streamTitle(node) {
        if (!node)
            return I18n.t("audiocontrolpopup.audio_stream")
        var props = node.properties || ({})
        var app = String(props["application.name"] || "").trim()
        if (app.length > 0)
            return app
        var media = String(props["media.name"] || "").trim()
        if (media.length > 0)
            return media
        var name = String(node.name || "").trim()
        return name.length > 0 ? name : I18n.t("audiocontrolpopup.audio_stream")
    }

    function streamSubtitle(node) {
        if (!node)
            return ""
        var props = node.properties || ({})
        var title = String(props["media.title"] || "").trim()
        var artist = String(props["media.artist"] || "").trim()
        var media = String(props["media.name"] || "").trim()
        var text = title.length > 0 ? title : media
        if (artist.length > 0)
            text = text.length > 0 ? text + " · " + artist : artist
        if (text.length === 0)
            text = String(node.name || "")
        return text
    }

    function streamIcon(node) {
        var props = node && node.properties ? node.properties : ({})
        var app = String(props["application.name"] || "").toLowerCase()
        if (app.indexOf("telegram") >= 0)
            return "󰭹"
        if (app.indexOf("zen") >= 0 || app.indexOf("firefox") >= 0
                || app.indexOf("chrome") >= 0 || app.indexOf("chromium") >= 0)
            return "󰖟"
        if (app.indexOf("spotify") >= 0)
            return "󰓇"
        if (app.indexOf("discord") >= 0)
            return "󰙯"
        if (app.indexOf("steam") >= 0)
            return "󰓓"
        if (app.indexOf("mpv") >= 0 || app.indexOf("vlc") >= 0
                || app.indexOf("celluloid") >= 0)
            return "󰐊"
        return "󰝚"
    }

    function streamSink(node) {
        if (!node)
            return null
        var links = Pipewire.links.values || []
        for (var i = 0; i < links.length; ++i) {
            var link = links[i]
            if (link && link.source === node && link.target
                    && link.target.isSink && !link.target.isStream)
                return link.target
        }
        var props = node.properties || ({})
        var driverId = Number(props["node.driver-id"] || 0)
        if (driverId > 0) {
            var sinks = root.sinkList
            for (var j = 0; j < sinks.length; ++j) {
                if (sinks[j].id === driverId)
                    return sinks[j]
            }
        }
        return null
    }

    function streamSerial(node) {
        if (!node)
            return 0
        var props = node.properties || ({})
        var serial = Number(props["object.serial"] || 0)
        return isNaN(serial) ? 0 : serial
    }

    function percent(value) {
        var v = Number(value)
        if (isNaN(v))
            v = 0
        return Math.round(v * 100) + "%"
    }

    function clearError() {
        root.errorKey = ""
        root.errorRaw = ""
    }

    function reportError(key) {
        root.errorRaw = ""
        root.errorKey = String(key || "")
        errorTimer.restart()
    }

    function reportErrorRaw(msg) {
        var raw = String(msg || "").trim()
        if (raw.length === 0)
            return
        var lower = raw.toLowerCase()
        if (lower.indexOf("pulse error code 5") >= 0) {
            root.reportError("audiocontrolpopup.this_flow_does_not_support_rerouting")
            return
        }
        if (lower.indexOf("pulse error code 7") >= 0
                || lower.indexOf("pulse error code 2") >= 0
                || lower.indexOf("pulse worker stopped") >= 0
                || lower.indexOf("media-d unavailable") >= 0) {
            root.reportError("audiocontrolpopup.routing_not_available")
            return
        }
        root.errorKey = ""
        root.errorRaw = raw
        errorTimer.restart()
    }

    function resolveStreamIndex(node) {
        if (!node)
            return 0
        var serial = root.streamSerial(node)
        var list = MediaAudioService.streams || []
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && Number(list[i].index) === serial && serial > 0)
                return serial
        }
        var titleLower = root.streamTitle(node).toLowerCase()
        var subLower = root.streamSubtitle(node).toLowerCase()
        for (var j = 0; j < list.length; ++j) {
            var s = list[j]
            if (!s) continue
            var appL = String(s.appName || "").toLowerCase()
            var nameL = String(s.name || "").toLowerCase()
            if (appL.length > 0 && appL === titleLower && (subLower.length === 0 || nameL === subLower))
                return Number(s.index || 0)
        }
        for (var k = 0; k < list.length; ++k) {
            var s2 = list[k]
            if (s2 && String(s2.appName || "").toLowerCase() === titleLower)
                return Number(s2.index || 0)
        }
        return serial
    }

    // =========================================================================
    // Actions
    // =========================================================================
    function switchSink(node) {
        if (!node)
            return
        if (root.eqActive) {
            if (MediaAudioService.eqTargetSink === String(node.name || ""))
                return
            root.clearError()
            MediaAudioService.markManualSwitch(2000)
            if (MediaAudioService.active && MediaAudioService.audioAvailable && node.name)
                MediaAudioService.setDefaultSink(String(node.name))
            return
        }
        if (node === Pipewire.defaultAudioSink)
            return
        root.clearError()
        if (MediaAudioService.active)
            MediaAudioService.markManualSwitch(1500)
        Pipewire.preferredDefaultAudioSink = node
        if (MediaAudioService.active && MediaAudioService.audioAvailable && node.name)
            MediaAudioService.setDefaultSink(String(node.name))
    }

    function switchSource(node) {
        if (!node || node === Pipewire.defaultAudioSource)
            return
        root.clearError()
        Pipewire.preferredDefaultAudioSource = node
        if (MediaAudioService.active && MediaAudioService.audioAvailable && node.name)
            MediaAudioService.setDefaultSource(String(node.name))
    }

    function setVolume(node, value) {
        if (!node || !node.audio)
            return
        var v = Number(value)
        if (isNaN(v))
            return
        v = Math.max(0, Math.min(1.5, v))
        node.audio.volume = v
        if (v > 0.001 && node.audio.muted)
            node.audio.muted = false
        root.clearError()
    }

    function toggleMute(node) {
        if (node && node.audio) {
            node.audio.muted = !node.audio.muted
            root.clearError()
        }
    }

    // Публічні facade-методи для Command Palette: та сама модель PipeWire,
    // без окремого контролера й без shell-команд.
    function setMuted(node, muted) {
        if (!node || !node.audio)
            return false
        node.audio.muted = muted === true
        return true
    }

    function setOutputMuted(muted) {
        return root.setMuted(Pipewire.defaultAudioSink, muted)
    }

    function setInputMuted(muted) {
        return root.setMuted(Pipewire.defaultAudioSource, muted)
    }

    function routeStream(node, target) {
        if (!node || !target)
            return
        if (!(MediaAudioService.active && MediaAudioService.audioAvailable)) {
            reportError("audiocontrolpopup.routing_not_available")
            return
        }
        if (target === streamSink(node))
            return
        var idx = root.resolveStreamIndex(node)
        if (idx <= 0) {
            reportError("audiocontrolpopup.this_flow_does_not_support_rerouting")
            return
        }
        var sinkName = String(target.name || "")
        if (sinkName.length === 0) {
            reportError("audiocontrolpopup.the_output_device_could_not_be_determined")
            return
        }
        root.clearError()
        MediaAudioService.moveStream(idx, sinkName, function(ok, err) {
            if (ok)
                root.clearError()
            else if (err && err.length > 0)
                reportErrorRaw(err)
        })
    }

    function openSettings() {
        Quickshell.execDetached(["pavucontrol"])
        visible = false
    }

    // =========================================================================
    // UI
    // =========================================================================
    Rectangle {
        id: panel
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.glassPopupSolid
        border.color: Theme.glassBorder
        border.width: 1
        clip: true

        opacity: root.visible ? 1 : 0
        scale: root.visible ? 1 : 0.97
        transformOrigin: PanelController.barEdge === "bottom" ? Item.Bottom
            : (PanelController.barEdge === "left" ? Item.Left
                : (PanelController.barEdge === "right" ? Item.Right : Item.Top))

        transform: Translate {
            x: root.visible ? 0 : (PanelController.popupDirection === "right" ? -10 : (PanelController.popupDirection === "left" ? 10 : 0))
            y: root.visible ? 0 : (PanelController.popupDirection === "down" ? -10 : (PanelController.popupDirection === "up" ? 10 : 0))
            Behavior on x {
                NumberAnimation {
                    duration: Theme.animNormal
                    easing.type: Theme.easingStandard
                }
            }
            Behavior on y {
                NumberAnimation {
                    duration: Theme.animNormal
                    easing.type: Theme.easingStandard
                }
            }
        }

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.animNormal
                easing.type: Theme.easingStandard
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animNormal
                easing.type: Theme.easingStandard
            }
        }

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.glassPopupSolid
            radius: Theme.radiusXl
            clip: true
        }

        ThemeEffectOverlay {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, Theme.radiusXl - 1)
            maxParticles: 18
            showSnowmen: false
            visible: root.visible
            suspended: root.animating
        }

        // Блокуємо клік поза інтерактивними елементами, але не перекриваємо їх.
        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 9

            // ---------- Header ----------
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    implicitWidth: 34
                    implicitHeight: 34
                    radius: 11
                    color: root.sinkMuted
                        ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g,
                                  Theme.accentRed.b, 0.16 * Theme.glassOpacity)
                        : Qt.rgba(Theme.accent.r, Theme.accent.g,
                                  Theme.accent.b, 0.16 * Theme.glassOpacity)
                    border.color: root.sinkMuted
                        ? Theme.glassBorderFocus : Theme.glassBorder
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        text: root.sinkMuted ? "󰖁"
                            : (root.sinkVolume > 0.5 ? "󰕾"
                            : (root.sinkVolume > 0 ? "󰖀" : "󰕿"))
                        color: root.sinkMuted ? Theme.accentRed : Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 16
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 1

                    Text {
                        text: I18n.t("audiocontrolpopup.sound")
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 14
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        text: {
                            if (!Pipewire.ready)
                                return I18n.t("audiocontrolpopup.connecting_to_pipewire")
                            if (!root.sink)
                                return I18n.t("audiocontrolpopup.the_audio_device_is_not_available")
                            return root.nodeTitle(root.sink) + " · "
                                + root.connectionLabel(root.sink)
                        }
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    implicitWidth: 28
                    implicitHeight: 28
                    radius: 9
                    color: closeHover.hovered ? Theme.glassCardHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeHover.hovered ? Theme.accentRed : Theme.textMuted
                        font.pixelSize: 12
                    }

                    HoverHandler { id: closeHover }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.visible = false
                    }
                }
            }

            // ---------- Tabs ----------
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 32
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 3
                    spacing: 3

                    Repeater {
                        model: [
                            { key: "output", label: I18n.t("audiocontrolpopup.output"), icon: "󰕾" },
                            { key: "input", label: I18n.t("audiocontrolpopup.input"), icon: "󰍬" },
                            { key: "streams", label: I18n.t("audiocontrolpopup.apps"), icon: "󰝚" }
                        ]

                        delegate: Rectangle {
                            required property var modelData

                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.radiusSm
                            color: root.currentTab === modelData.key
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g,
                                          Theme.accent.b, 0.18 * Theme.glassOpacity)
                                : (tabHover.hovered ? Theme.glassCardHover : "transparent")
                            border.color: root.currentTab === modelData.key
                                ? Theme.glassBorderFocus : "transparent"
                            border.width: 1

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                anchors.centerIn: parent
                                text: modelData.icon + "  " + modelData.label
                                    + (modelData.key === "streams" && root.streamCount > 0
                                       ? "  " + root.streamCount : "")
                                color: root.currentTab === modelData.key
                                    ? Theme.accent : Theme.textSub
                                font.pixelSize: 10
                                font.bold: root.currentTab === modelData.key
                            }

                            HoverHandler { id: tabHover }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.currentTab = modelData.key
                            }
                        }
                    }
                }
            }

            // ---------- Error banner ----------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? 28 : 0
                visible: root.errorText.length > 0
                radius: Theme.radiusSm
                color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g,
                               Theme.accentRed.b, 0.12 * Theme.glassOpacity)
                border.color: Theme.accentRed
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 16
                    text: root.errorText
                    color: Theme.accentRed
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 9
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignHCenter
                }
            }

            // ---------- Pages ----------
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                // ================= OUTPUT =================
                ColumnLayout {
                    anchors.fill: parent
                    visible: root.currentTab === "output"
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 112
                        radius: Theme.radiusLg
                        color: Theme.glassCard
                        border.color: Theme.glassBorderFocus
                        border.width: 1
                        clip: true

                        ThemeBorderGlow {
                            radius: Theme.radiusLg
                            active: true
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    implicitWidth: 36
                                    implicitHeight: 36
                                    radius: 11
                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g,
                                                   Theme.accent.b,
                                                   0.16 * Theme.glassOpacity)
                                    border.color: Theme.glassBorderFocus
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: root.deviceIcon(root.displaySink, false)
                                        color: root.sinkMuted ? Theme.accentRed : Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 17
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 1

                                    Text {
                                        Layout.fillWidth: true
                                        text: {
                                            if (!root.displaySink)
                                                return I18n.t("audiocontrolpopup.no_output_device")
                                            var base = root.nodeTitle(root.displaySink)
                                            if (root.eqActive)
                                                return base + " · EQ: " + root.eqPresetDisplayName(MediaAudioService.eqPreset)
                                            return base
                                        }
                                        color: Theme.text
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 11
                                        font.bold: true
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.displaySink
                                            ? I18n.t("audiocontrolpopup.connection_active", {
                                                connection: root.connectionLabel(root.displaySink)
                                            })
                                            : I18n.t("audiocontrolpopup.check_pipewire")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }

                                Rectangle {
                                    implicitWidth: 30
                                    implicitHeight: 30
                                    radius: 9
                                    color: root.sinkMuted
                                        ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g,
                                                  Theme.accentRed.b,
                                                  0.18 * Theme.glassOpacity)
                                        : (sinkMuteHover.hovered
                                           ? Theme.glassCardHover : Theme.glassPopup)
                                    border.color: root.sinkMuted
                                        ? Theme.accentRed : Theme.glassBorder
                                    border.width: 1

                                    Behavior on color {
                                        ColorAnimation { duration: Theme.animFast }
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        text: root.sinkMuted ? "󰖁" : "󰕾"
                                        color: root.sinkMuted
                                            ? Theme.accentRed : Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 13
                                    }

                                    HoverHandler { id: sinkMuteHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleMute(root.sink)
                                    }
                                }

                                Text {
                                    text: root.sinkMuted
                                        ? I18n.t("audiocontrolpopup.muted") : root.percent(root.sinkVolume)
                                    color: root.sinkMuted
                                        ? Theme.accentRed : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: I18n.t("audiocontrolpopup.volume")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 9
                                    Layout.preferredWidth: 54
                                }

                                AudioSlider {
                                    Layout.fillWidth: true
                                    external: root.sinkVolume
                                    trackDim: root.sinkMuted
                                    onMoved: root.setVolume(root.sink, value)
                                }
                            }
                        }
                    }

                    // Компактний швидкий еквалайзер PipeWire (Flat / Bass / Voice / Night)
                    Rectangle {
                        visible: MediaAudioService.isPipeWire
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: Theme.radiusMd
                        color: Theme.glassCard
                        border.color: Theme.softBorder
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 8

                            Text {
                                text: I18n.t("audio_dsp.equalizer")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                Layout.preferredWidth: eqRow.implicitWidth + 4
                                Layout.preferredHeight: 26
                                radius: 7
                                color: Theme.bgSurface
                                border.color: Theme.softBorder
                                border.width: 1

                                Row {
                                    id: eqRow
                                    anchors.centerIn: parent
                                    spacing: 2

                                    Repeater {
                                        model: [
                                            { id: "flat",  label: "Flat"  },
                                            { id: "bass",  label: "Bass"  },
                                            { id: "voice", label: "Voice" },
                                            { id: "night", label: "Night" }
                                        ]

                                        delegate: Rectangle {
                                            id: eqPill
                                            required property var modelData
                                            readonly property bool selected: Config.audioEqPreset === modelData.id
                                            width: eqTxt.implicitWidth + 14
                                            height: 22
                                            radius: 5
                                            color: selected
                                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                                : (eqMa.containsMouse ? Theme.glassBgHover : "transparent")
                                            border.width: selected ? 1 : 0
                                            border.color: Theme.accent

                                            Text {
                                                id: eqTxt
                                                anchors.centerIn: parent
                                                text: eqPill.modelData.label
                                                color: eqPill.selected ? Theme.accent : Theme.textSub
                                                font.family: Theme.fontUi
                                                font.pixelSize: 10
                                                font.weight: eqPill.selected ? Font.DemiBold : Font.Normal
                                            }

                                            MouseArea {
                                                id: eqMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    Config.setProp("Audio.eqPreset", eqPill.modelData.id)
                                                    MediaAudioService.setEqPreset(eqPill.modelData.id)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: I18n.t("audiocontrolpopup.output_devices")
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                            font.bold: true
                        }

                        Text {
                            text: root.sinkList.length
                            color: Theme.textMuted
                            font.pixelSize: 9
                            font.family: Theme.fontMono
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: I18n.t("audiocontrolpopup.click_to_switch")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 8
                        }
                    }

                    ListView {
                        id: sinkListView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        model: root.sinkList
                        spacing: 5
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ScrollBar.vertical: ScrollBar {
                            policy: ScrollBar.AsNeeded
                            width: 4
                            contentItem: Rectangle {
                                implicitWidth: 4
                                radius: 2
                                color: Theme.glassBorderHover
                            }
                        }

                        delegate: AudioDeviceRow {
                            required property var modelData

                            width: sinkListView.width
                            title: root.deviceTitle(modelData, false)
                            subtitle: root.deviceSubtitle(modelData, false)
                            icon: root.deviceIcon(modelData, false)
                            active: modelData === root.displaySink
                            muted: modelData.audio ? modelData.audio.muted : false
                            volume: modelData.audio ? modelData.audio.volume : 0
                            onActivated: root.switchSink(modelData)
                        }
                    }

                    // 1px делікатний розділювач + компактна секція «Програми» прямо на головній вкладці
                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: Theme.softBorder
                        opacity: 0.65
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: I18n.t("audiocontrolpopup.apps")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }

                        Text {
                            visible: root.streamCount > 0
                            text: String(root.streamCount)
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            visible: root.streamCount > 2
                            text: I18n.t("audiocontrolpopup.all_apps")
                            color: allAppsMa.containsMouse ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 10

                            MouseArea {
                                id: allAppsMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.currentTab = "streams"
                            }
                        }
                    }

                    // Тихий рядок-заглушка при порожньому списку
                    Text {
                        visible: root.streamCount === 0
                        Layout.fillWidth: true
                        Layout.bottomMargin: 2
                        text: I18n.t("audiocontrolpopup.no_active_apps")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }

                    ListView {
                        id: inlineAppsList
                        visible: root.streamCount > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(136, contentHeight)
                        model: root.streamList
                        spacing: 2
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        delegate: AudioStreamRow {
                            required property var modelData
                            required property int index

                            width: inlineAppsList.width
                            compact: true
                            showDivider: index < root.streamCount - 1
                            title: root.streamTitle(modelData)
                            subtitle: root.streamSubtitle(modelData)
                            icon: root.streamIcon(modelData)
                            volume: modelData.audio ? modelData.audio.volume : 0
                            muted: modelData.audio ? modelData.audio.muted : false
                            sinks: root.sinkList
                            sinkTitle: function(node) {
                                return root.deviceTitle(node, true)
                            }
                            currentSink: root.streamSink(modelData)
                            routingAvailable: MediaAudioService.active && MediaAudioService.audioAvailable
                                && root.sinkList.length > 1
                                && root.resolveStreamIndex(modelData) > 0
                            onVolumeMoved: function(value) {
                                root.setVolume(modelData, value)
                            }
                            onToggleMute: root.toggleMute(modelData)
                            onRouteRequested: function(target) {
                                root.routeStream(modelData, target)
                            }
                        }
                    }
                }

                // ================= INPUT =================
                ColumnLayout {
                    anchors.fill: parent
                    visible: root.currentTab === "input"
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 138
                        radius: Theme.radiusLg
                        color: Theme.glassCard
                        border.color: Theme.glassBorderFocus
                        border.width: 1
                        clip: true

                        ThemeBorderGlow {
                            radius: Theme.radiusLg
                            active: true
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 7

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    implicitWidth: 36
                                    implicitHeight: 36
                                    radius: 11
                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g,
                                                   Theme.accent.b,
                                                   0.16 * Theme.glassOpacity)
                                    border.color: Theme.glassBorderFocus
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: root.deviceIcon(root.source, true)
                                        color: root.sourceMuted
                                            ? Theme.accentRed : Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 17
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 1

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.source
                                            ? root.nodeTitle(root.source)
                                            : I18n.t("audiocontrolpopup.no_microphone")
                                        color: Theme.text
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 11
                                        font.bold: true
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.source
                                            ? I18n.t("audiocontrolpopup.connection_active", {
                                                connection: root.connectionLabel(root.source)
                                            })
                                            : I18n.t("audiocontrolpopup.check_pipewire")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }

                                Rectangle {
                                    implicitWidth: 30
                                    implicitHeight: 30
                                    radius: 9
                                    color: root.sourceMuted
                                        ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g,
                                                  Theme.accentRed.b,
                                                  0.18 * Theme.glassOpacity)
                                        : (sourceMuteHover.hovered
                                           ? Theme.glassCardHover : Theme.glassPopup)
                                    border.color: root.sourceMuted
                                        ? Theme.accentRed : Theme.glassBorder
                                    border.width: 1

                                    Behavior on color {
                                        ColorAnimation { duration: Theme.animFast }
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        text: root.sourceMuted ? "󰍭" : "󰍬"
                                        color: root.sourceMuted
                                            ? Theme.accentRed : Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 13
                                    }

                                    HoverHandler { id: sourceMuteHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleMute(root.source)
                                    }
                                }

                                Text {
                                    text: root.sourceMuted
                                        ? I18n.t("audiocontrolpopup.muted") : root.percent(root.sourceVolume)
                                    color: root.sourceMuted
                                        ? Theme.accentRed : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: I18n.t("audiocontrolpopup.sensitivity")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 9
                                    Layout.preferredWidth: 54
                                }

                                AudioSlider {
                                    Layout.fillWidth: true
                                    external: root.sourceVolume
                                    trackDim: root.sourceMuted
                                    onMoved: root.setVolume(root.source, value)
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: I18n.t("audiocontrolpopup.level")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 9
                                    Layout.preferredWidth: 54
                                }

                                Rectangle {
                                    visible: !root.sourceMuted && (root.peakSupported || MediaAudioService.active)
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 6
                                    radius: 3
                                    color: Theme.bgSurface
                                    border.color: Theme.glassBorder
                                    border.width: 1

                                    Rectangle {
                                        width: Math.max(0, Math.min(parent.width,
                                            root.sourcePeak * parent.width))
                                        height: parent.height
                                        radius: 3
                                        color: root.sourcePeak > 0.85
                                            ? Theme.accentRed
                                            : (root.sourcePeak > 0.55
                                               ? Theme.accentYellow : Theme.accentGreen)

                                        Behavior on width {
                                            NumberAnimation {
                                                duration: 40
                                                easing.type: Easing.Linear
                                            }
                                        }
                                        Behavior on color {
                                            ColorAnimation { duration: Theme.animFast }
                                        }
                                    }
                                }

                                Text {
                                    visible: !root.sourceMuted && (root.peakSupported || MediaAudioService.active)
                                    text: root.sourcePeak > 0.01
                                        ? Math.round(root.sourcePeak * 100) + "%" : "—"
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    Layout.preferredWidth: 32
                                    horizontalAlignment: Text.AlignRight
                                }

                                Text {
                                    visible: root.sourceMuted
                                    Layout.fillWidth: true
                                    text: I18n.t("audio_dsp.mic_muted")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: !root.sourceMuted && !root.peakSupported && !MediaAudioService.active
                                    Layout.fillWidth: true
                                    text: I18n.t("audiocontrolpopup.indicator_is_not_available_for_this_device")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 8
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }

                    // Voice Check (тест голосу + шумоподавлення PipeWire/RNNoise)
                    Rectangle {
                        visible: MediaAudioService.isPipeWire
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        radius: Theme.radiusMd
                        color: Theme.glassCard
                        border.color: Theme.softBorder
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            // Кнопка «Перевірити голос» з прогресом Запис… → Відтворення…
                            Rectangle {
                                id: voiceTestBtn
                                readonly property string st: MediaAudioService.voiceCheckState
                                readonly property bool busy: st !== "idle"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 26
                                radius: 7
                                clip: true
                                color: busy
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                    : (voiceTestMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface)
                                border.width: 1
                                border.color: busy ? Theme.accent : Theme.softBorder

                                // Тонка смужка прогресу знизу кнопки
                                Rectangle {
                                    visible: voiceTestBtn.busy
                                    anchors.left: parent.left
                                    anchors.bottom: parent.bottom
                                    height: 2
                                    width: parent.width * MediaAudioService.voiceCheckProgress
                                    color: voiceTestBtn.st === "recording" ? Theme.accentRed : Theme.accent
                                }

                                RowLayout {
                                    anchors.centerIn: parent
                                    spacing: 5
                                    Text {
                                        text: voiceTestBtn.st === "recording" ? "󰍬"
                                            : (voiceTestBtn.st === "playing" ? "󰕾" : "󰍬")
                                        color: voiceTestBtn.st === "recording" ? Theme.accentRed : Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                    }
                                    Text {
                                        text: voiceTestBtn.st === "recording"
                                            ? I18n.t("audio_dsp.voice_recording")
                                            : (voiceTestBtn.st === "playing"
                                                ? I18n.t("audio_dsp.voice_playing")
                                                : I18n.t("audio_dsp.voice_check"))
                                        color: voiceTestBtn.busy ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        font.weight: Font.Medium
                                    }
                                }

                                MouseArea {
                                    id: voiceTestMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (voiceTestBtn.busy)
                                            MediaAudioService.cancelVoiceCheck()
                                        else
                                            MediaAudioService.startVoiceCheck()
                                    }
                                }
                            }

                            // Тумблер «Шумоподавлення»
                            Rectangle {
                                id: denoiseBtn
                                readonly property bool active: Config.audioMicDenoise || MediaAudioService.denoiseEnabled
                                Layout.preferredWidth: denoiseRow.implicitWidth + 16
                                Layout.preferredHeight: 26
                                radius: 7
                                color: active
                                    ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.18)
                                    : (denoiseMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface)
                                border.width: 1
                                border.color: active ? Theme.accentGreen : Theme.softBorder

                                RowLayout {
                                    id: denoiseRow
                                    anchors.centerIn: parent
                                    spacing: 5
                                    Text {
                                        text: "󰺢"
                                        color: denoiseBtn.active ? Theme.accentGreen : Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                    }
                                    Text {
                                        text: I18n.t("audio_dsp.denoise")
                                        color: denoiseBtn.active ? Theme.accentGreen : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        font.weight: Font.Medium
                                    }
                                }

                                MouseArea {
                                    id: denoiseMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        var next = !denoiseBtn.active
                                        Config.setProp("Audio.micDenoise", next)
                                        MediaAudioService.setDenoise(next)
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: I18n.t("audiocontrolpopup.input_devices")
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                            font.bold: true
                        }

                        Text {
                            text: root.sourceList.length
                            color: Theme.textMuted
                            font.pixelSize: 9
                            font.family: Theme.fontMono
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: I18n.t("audiocontrolpopup.click_to_switch")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 8
                        }
                    }

                    ListView {
                        id: sourceListView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        model: root.sourceList
                        spacing: 5
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ScrollBar.vertical: ScrollBar {
                            policy: ScrollBar.AsNeeded
                            width: 4
                            contentItem: Rectangle {
                                implicitWidth: 4
                                radius: 2
                                color: Theme.glassBorderHover
                            }
                        }

                        delegate: AudioDeviceRow {
                            required property var modelData

                            width: sourceListView.width
                            title: root.deviceTitle(modelData, true)
                            subtitle: root.deviceSubtitle(modelData, true)
                            icon: root.deviceIcon(modelData, true)
                            active: modelData === Pipewire.defaultAudioSource
                            muted: modelData.audio ? modelData.audio.muted : false
                            volume: modelData.audio ? modelData.audio.volume : 0
                            onActivated: root.switchSource(modelData)
                        }
                    }
                }

                // ================= STREAMS =================
                ColumnLayout {
                    anchors.fill: parent
                    visible: root.currentTab === "streams"
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: I18n.t("audiocontrolpopup.active_streams")
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                            font.bold: true
                        }

                        Text {
                            text: root.streamCount
                            color: Theme.textMuted
                            font.pixelSize: 9
                            font.family: Theme.fontMono
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: I18n.t("audiocontrolpopup.volume_route")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 8
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        ListView {
                            id: streamListView
                            anchors.fill: parent
                            model: root.streamList
                            spacing: 6
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            ScrollBar.vertical: ScrollBar {
                                policy: ScrollBar.AsNeeded
                                width: 4
                                contentItem: Rectangle {
                                    implicitWidth: 4
                                    radius: 2
                                    color: Theme.glassBorderHover
                                }
                            }

                            delegate: AudioStreamRow {
                                required property var modelData
                                required property int index

                                width: streamListView.width
                                showDivider: index < root.streamCount - 1
                                title: root.streamTitle(modelData)
                                subtitle: root.streamSubtitle(modelData)
                                icon: root.streamIcon(modelData)
                                volume: modelData.audio ? modelData.audio.volume : 0
                                muted: modelData.audio ? modelData.audio.muted : false
                                sinks: root.sinkList
                                sinkTitle: function(node) {
                                    return root.deviceTitle(node, true)
                                }
                                currentSink: root.streamSink(modelData)
                                routingAvailable: MediaAudioService.active && MediaAudioService.audioAvailable
                                    && root.sinkList.length > 1
                                    && root.resolveStreamIndex(modelData) > 0
                                onVolumeMoved: function(value) {
                                    root.setVolume(modelData, value)
                                }
                                onToggleMute: root.toggleMute(modelData)
                                onRouteRequested: function(target) {
                                    root.routeStream(modelData, target)
                                }
                            }
                        }

                        ColumnLayout {
                            anchors.centerIn: parent
                            width: parent.width - 40
                            visible: root.streamList.length === 0
                            spacing: 8

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: "󰝟"
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 34
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: I18n.t("audiocontrolpopup.there_are_no_active_audio_streams")
                                color: Theme.textSub
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                font.bold: true
                                horizontalAlignment: Text.AlignHCenter
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                width: parent.width
                                text: I18n.t("audiocontrolpopup.turn_on_playback_in_any_application_the_stre")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 9
                                wrapMode: Text.WordWrap
                                horizontalAlignment: Text.AlignHCenter
                            }
                        }
                    }
                }
            }

            // ---------- Footer (схований, якщо зовнішній мікшер недоступний) ----------
            Rectangle {
                visible: root.settingsCommand.length > 0
                Layout.fillWidth: true
                implicitHeight: 32
                radius: Theme.radiusMd
                color: settingsHover.hovered
                    ? Theme.glassCardHover : Theme.glassCard
                border.color: settingsHover.hovered
                    ? Theme.glassBorderHover : Theme.glassBorder
                border.width: 1

                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 7

                    Text {
                        text: "󰒓"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                    }

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("audiocontrolpopup.system_audio_settings")
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }

                    Text {
                        text: root.settingsCommand.length > 0 ? I18n.t("audiocontrolpopup.open") : I18n.t("audiocontrolpopup.unavailable")
                        color: root.settingsCommand.length > 0
                            ? Theme.textSub : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                    }
                }

                HoverHandler { id: settingsHover }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: root.settingsCommand.length > 0
                        ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.openSettings()
                }
            }
        }
    }
}
