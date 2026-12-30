import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "."

// ============================================================================
// ScreenRecordCard — Settings card for Wayland screen recording (AboutPage).
// Controls save folder (with native folder picker + open + reset), capture
// mode, FPS, audio/mic, auto KeystrokeOverlay, backend selection, and live
// Start/Stop button synced with ScreenRecordService & Smart Capsule.
// ============================================================================
SettingsCard {
    id: card

    title: I18n.t("screenRecord.card_title")
    hint: ScreenRecordService.detected
        ? (ScreenRecordService.hasAnyBackend
            ? I18n.t("screenRecord.backend_ready", { backend: ScreenRecordService.autoBackend })
            : I18n.t("screenRecord.backend_missing"))
        : ""

    Component.onCompleted: {
        ScreenRecordService.detect()
    }

    SettingsSearchAnchor {
        settingId: "about.screen_record"
    }

    // ---- Compact segmented pill helper ----
    component SegChip: Rectangle {
        id: seg
        property string label: ""
        property bool active: false
        property bool chipEnabled: true
        signal clicked()

        Layout.preferredHeight: 28
        Layout.preferredWidth: Math.max(54, segTxt.implicitWidth + 20)
        radius: 8
        opacity: seg.chipEnabled ? 1.0 : 0.45
        color: seg.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            : (segMa.containsMouse && seg.chipEnabled ? Theme.glassCardHover : Theme.bgSurface)
        border.width: Theme.hairline
        border.color: seg.active ? Theme.accent : Theme.softBorder

        Text {
            id: segTxt
            anchors.centerIn: parent
            text: seg.label
            color: seg.active ? Theme.accent : Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 11
            font.weight: seg.active ? Font.DemiBold : Font.Normal
        }

        MouseArea {
            id: segMa
            anchors.fill: parent
            enabled: seg.chipEnabled
            hoverEnabled: true
            cursorShape: seg.chipEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: seg.clicked()
        }
    }

    // ---- Row 1: Backend status + quick Start/Stop test button ----
    RowLayout {
        Layout.fillWidth: true
        spacing: 10

        Rectangle {
            Layout.preferredWidth: 10
            Layout.preferredHeight: 10
            radius: 5
            color: ScreenRecordService.recording
                ? Theme.accentRed
                : (ScreenRecordService.hasAnyBackend ? Theme.accentGreen : Theme.accentYellow)
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            Text {
                Layout.fillWidth: true
                text: ScreenRecordService.detected
                    ? (ScreenRecordService.hasAnyBackend
                        ? I18n.t("screenRecord.backend_ready", {
                            backend: (Config.screenRecordBackend === "auto"
                                ? ScreenRecordService.autoBackend
                                : Config.screenRecordBackend)
                          })
                        : I18n.t("screenRecord.backend_missing"))
                    : "…"
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 12
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Text {
                visible: ScreenRecordService.detected && !ScreenRecordService.hasAnyBackend
                Layout.fillWidth: true
                text: I18n.t("screenRecord.install_hint")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
                wrapMode: Text.WordWrap
            }
        }

        Rectangle {
            id: recActionBtn
            Layout.preferredHeight: 32
            Layout.preferredWidth: Math.max(120, recBtnRow.implicitWidth + 22)
            radius: Theme.radiusSm
            opacity: (ScreenRecordService.hasAnyBackend && !ScreenRecordService.busy) ? 1.0 : 0.45
            color: ScreenRecordService.recording
                ? Theme.accentRed
                : (recBtnMa.containsMouse ? Theme.accentHover : Theme.accent)

            RowLayout {
                id: recBtnRow
                anchors.centerIn: parent
                spacing: 6

                Text {
                    text: ScreenRecordService.recording ? "󰓛" : "󰑊"
                    color: Theme.bgBase
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                }

                Text {
                    text: ScreenRecordService.recording
                        ? I18n.t("screenRecord.stop_btn", { time: ScreenRecordService.formatElapsed(ScreenRecordService.elapsedSec) })
                        : I18n.t("screenRecord.start_btn")
                    color: Theme.bgBase
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
            }

            MouseArea {
                id: recBtnMa
                anchors.fill: parent
                enabled: ScreenRecordService.hasAnyBackend && !ScreenRecordService.busy
                hoverEnabled: true
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: ScreenRecordService.toggle()
            }
        }
    }

    // ---- Inline error banner if last recording attempt failed ----
    Rectangle {
        visible: ScreenRecordService.lastError.length > 0
        Layout.fillWidth: true
        implicitHeight: errTxt.implicitHeight + 14
        radius: Theme.radiusSm
        color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.14)
        border.width: Theme.hairline
        border.color: Theme.accentRed

        Text {
            id: errTxt
            anchors.fill: parent
            anchors.margins: 7
            text: ScreenRecordService.lastError
            color: Theme.accentRed
            font.family: Theme.fontMono
            font.pixelSize: 10
            wrapMode: Text.WordWrap
        }
    }

    Rectangle {
        Layout.fillWidth: true
        height: Theme.hairline
        color: Theme.softBorder
        opacity: 0.7
    }

    // ---- Row 2: Save directory picker + manual entry + open + reset ----
    ColumnLayout {
        Layout.fillWidth: true
        spacing: 6

        Text {
            Layout.fillWidth: true
            text: I18n.t("screenRecord.save_dir_title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Theme.fontWeightMedium
        }

        Text {
            Layout.fillWidth: true
            text: I18n.t("screenRecord.save_dir_desc", { dir: ScreenRecordService.defaultDir || "~/Videos/Recordings" })
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 11
            elide: Text.ElideMiddle
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 32
                radius: Theme.radiusSm
                color: Theme.bgSurface
                border.width: Theme.hairline
                border.color: saveDirInput.activeFocus ? Theme.accent : Theme.softBorder

                TextField {
                    id: saveDirInput
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    text: Config.screenRecordSaveDir
                    placeholderText: ScreenRecordService.defaultDir || "~/Videos/Recordings"
                    placeholderTextColor: Theme.textMuted
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    selectByMouse: true
                    verticalAlignment: TextInput.AlignVCenter
                    background: null
                    onEditingFinished: {
                        var trimmed = String(text || "").trim()
                        if (trimmed !== Config.screenRecordSaveDir)
                            Config.setProp("ScreenRecord.saveDir", trimmed)
                    }
                    onAccepted: focus = false
                }
            }

            StudioButton {
                label: ScreenRecordService.pickingDir ? "…" : I18n.t("screenRecord.choose_folder")
                primary: false
                enabled: !ScreenRecordService.pickingDir
                onClicked: ScreenRecordService.pickFolder()
            }

            StudioButton {
                label: I18n.t("screenRecord.open_folder")
                primary: false
                onClicked: ScreenRecordService.openFolder()
            }

            StudioButton {
                visible: Config.screenRecordSaveDir.length > 0
                label: I18n.t("screenRecord.reset_folder")
                primary: false
                onClicked: Config.setProp("ScreenRecord.saveDir", "")
            }
        }
    }

    Rectangle {
        Layout.fillWidth: true
        height: Theme.hairline
        color: Theme.softBorder
        opacity: 0.7
    }

    // ---- Row 3: Capture mode ----
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.fillWidth: true
            text: I18n.t("screenRecord.capture_mode_title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Theme.fontWeightMedium
        }

        SegChip {
            label: I18n.t("screenRecord.mode_screen")
            active: Config.screenRecordCaptureMode === "screen"
            onClicked: Config.setProp("ScreenRecord.captureMode", "screen")
        }

        SegChip {
            label: I18n.t("screenRecord.mode_region")
            active: Config.screenRecordCaptureMode === "region"
            chipEnabled: !ScreenRecordService.detected || ScreenRecordService.hasSlurp
            onClicked: Config.setProp("ScreenRecord.captureMode", "region")
        }
    }

    // ---- Row 4: FPS ----
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.fillWidth: true
            text: I18n.t("screenRecord.fps_title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Theme.fontWeightMedium
        }

        SegChip {
            label: "30 FPS"
            active: Config.screenRecordFps === 30
            onClicked: Config.setProp("ScreenRecord.fps", 30)
        }

        SegChip {
            label: "60 FPS"
            active: Config.screenRecordFps === 60
            onClicked: Config.setProp("ScreenRecord.fps", 60)
        }
    }

    // ---- Row 5: Backend selector ----
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.fillWidth: true
            text: I18n.t("screenRecord.backend_title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Theme.fontWeightMedium
        }

        SegChip {
            label: I18n.t("screenRecord.backend_auto")
            active: Config.screenRecordBackend === "auto"
            onClicked: Config.setProp("ScreenRecord.backend", "auto")
        }

        SegChip {
            label: "gpu-screen-recorder"
            active: Config.screenRecordBackend === "gpu-screen-recorder"
            chipEnabled: !ScreenRecordService.detected || ScreenRecordService.hasGsr
            onClicked: Config.setProp("ScreenRecord.backend", "gpu-screen-recorder")
        }

        SegChip {
            label: "wf-recorder"
            active: Config.screenRecordBackend === "wf-recorder"
            chipEnabled: !ScreenRecordService.detected || ScreenRecordService.hasWf
            onClicked: Config.setProp("ScreenRecord.backend", "wf-recorder")
        }
    }

    Rectangle {
        Layout.fillWidth: true
        height: Theme.hairline
        color: Theme.softBorder
        opacity: 0.7
    }

    // ---- Row 6: Toggles (System audio, Mic, Show keystrokes) ----
    SettingsToggleRow {
        icon: "󰕾"
        title: I18n.t("screenRecord.audio_title")
        subtitle: I18n.t("screenRecord.audio_desc")
        checked: Config.screenRecordAudio
        onToggled: function(v) { Config.setProp("ScreenRecord.recordAudio", v) }
    }

    SettingsToggleRow {
        icon: "󰍬"
        title: I18n.t("screenRecord.mic_title")
        subtitle: I18n.t("screenRecord.mic_desc")
        checked: Config.screenRecordMic
        onToggled: function(v) { Config.setProp("ScreenRecord.recordMic", v) }
    }

    SettingsToggleRow {
        icon: "󰌌"
        title: I18n.t("screenRecord.keystrokes_title")
        subtitle: I18n.t("screenRecord.keystrokes_desc")
        checked: Config.screenRecordShowKeystrokes
        onToggled: function(v) { Config.setProp("ScreenRecord.showKeystrokes", v) }
    }
}
