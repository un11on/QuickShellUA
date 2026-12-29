import QtQuick 2.15
import QtQuick.Layouts 1.15
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

// ============================================================================
// FirstRunOnboarding — легкий 3-кроковий майстер першого запуску QuickShellUA.
// Завантажується через IdleLazyLoader ЛИШЕ коли settings.json не існував на
// старті (або через IPC для перевірки) і повністю вивантажується з RAM після
// натискання «Готово» чи «Пропустити».
// ============================================================================
PanelWindow {
    id: root

    property bool shown: false
    property bool closing: false
    property int currentStep: 0 // 0: Мова та тема | 1: Стиль панелі | 2: Перевірка системи

    property bool doctorRunning: false
    property bool buildingFast: false
    property var doctorRows: []
    property string copiedId: ""

    readonly property color cardSurfaceColor: Qt.rgba(
        Theme.cfgBg.r,
        Theme.cfgBg.g,
        Theme.cfgBg.b,
        Config.themeOpacity >= 0.999 ? 1.0 : Math.max(0.86, Config.themeOpacity)
    )

    readonly property var starterThemes: [
        {
            id: "Mocha",
            titleKey: "onboarding.theme_mocha",
            isLight: false,
            bg: "#11111b",
            surface: "#313244",
            accent: "#89b4fa",
            secondaryAccent: "#cba6f7",
            text: "#cdd6f4",
            secondaryText: "#a6adc8",
            border: "#45475a"
        },
        {
            id: "Nordic Night",
            titleKey: "onboarding.theme_nordic",
            isLight: false,
            bg: "#141923",
            surface: "#1f2736",
            accent: "#88c0d0",
            secondaryAccent: "#81a1c1",
            text: "#e5e9f0",
            secondaryText: "#9aa5b8",
            border: "#2e394d"
        },
        {
            id: "Latte",
            titleKey: "onboarding.theme_latte",
            isLight: true,
            bg: "#eff1f5",
            surface: "#dce0e8",
            accent: "#1e66f5",
            secondaryAccent: "#8839ef",
            text: "#1e1e2e",
            secondaryText: "#5c5f77",
            border: "#ccd0da"
        },
        {
            id: "Polar Day",
            titleKey: "onboarding.theme_polar",
            isLight: true,
            bg: "#f4f7fb",
            surface: "#e4ebf3",
            accent: "#2563eb",
            secondaryAccent: "#0284c7",
            text: "#0f172a",
            secondaryText: "#475569",
            border: "#cbd5e1"
        }
    ]

    visible: root.shown
    color: "transparent"
    exclusiveZone: 0
    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    WlrLayershell.namespace: "qsua-onboarding"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: root.shown ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    implicitWidth: 560
    implicitHeight: mainCard.implicitHeight + 24

    function open() {
        root.closing = false
        root.currentStep = 0
        root.copiedId = ""
        root.shown = true
    }

    function close() {
        if (doctorProc.running)
            doctorProc.running = false
        root.closing = false
        root.shown = false
    }

    function finishOnboarding() {
        Config.completeOnboarding()
        root.close()
    }

    function applyStarterTheme(preset) {
        if (!preset)
            return
        // Застосовуємо лише палітру без вмикання блюру та без зміни прозорості
        Config.setProp("Theme.background", preset.bg)
        Config.setProp("Theme.surface", preset.surface)
        Config.setProp("Theme.accent", preset.accent)
        Config.setProp("Theme.secondaryAccent", preset.secondaryAccent)
        Config.setProp("Theme.text", preset.text)
        Config.setProp("Theme.secondaryText", preset.secondaryText)
        Config.setProp("Theme.border", preset.border)
        Config.setProp("Theme.activeTheme", preset.id)
        Config.setProp("Theme.gradientEnabled", false)
        Config.setProp("Panel.blur", false)
    }

    function applyBarStyleChoice(styleId) {
        if (styleId === "solid") {
            Config.setProp("Panel.barStyle", "solid")
            Config.setProp("Panel.background", true)
        } else {
            Config.setProp("Panel.barStyle", "islands")
            Config.setProp("Panel.background", false)
        }
    }

    function runDoctorCheck() {
        if (root.doctorRunning)
            return
        root.doctorRunning = true
        root.copiedId = ""
        doctorProc._buf = ""
        doctorProc.running = true
    }

    function triggerBuildQsuaFast() {
        if (root.buildingFast)
            return
        root.buildingFast = true
        buildFastProc.running = true
    }

    function copyFixCommand(rowId, cmd) {
        var text = String(cmd || "").trim()
        if (!text)
            return
        ClipboardService.setText(text)
        root.copiedId = String(rowId || "")
    }

    onCurrentStepChanged: {
        if (root.currentStep === 2 && root.doctorRows.length === 0 && !root.doctorRunning)
            root.runDoctorCheck()
    }

    Process {
        id: buildFastProc
        command: ["bash", Quickshell.shellDir + "/scripts/build_qsuafast.sh"]
        onExited: function() {
            root.buildingFast = false
            root.runDoctorCheck()
        }
    }

    Process {
        id: doctorProc
        property string _buf: ""
        command: [
            "bash", "-c",
            "SHELL_DIR=\"$1\"; " +
            "DOC=$(\"${SHELL_DIR}/bin/qsua\" doctor --json 2>/dev/null || printf '{\"checks\":[]}'); " +
            "FAST_OK=false; [ -f \"${SHELL_DIR}/plugins/QsuaFast/libQsuaFast.so\" ] && FAST_OK=true; " +
            "OCR_BIN=false; OCR_UKR=false; OCR_ENG=false; " +
            "if command -v tesseract >/dev/null 2>&1; then " +
            "  OCR_BIN=true; " +
            "  LANGS=$(tesseract --list-langs 2>/dev/null || true); " +
            "  printf '%s\\n' \"$LANGS\" | grep -qx 'ukr' && OCR_UKR=true; " +
            "  printf '%s\\n' \"$LANGS\" | grep -qx 'eng' && OCR_ENG=true; " +
            "fi; " +
            "printf '{\"doctor\":%s,\"fastOk\":%s,\"ocrBin\":%s,\"ocrUkr\":%s,\"ocrEng\":%s}\\n' " +
            "\"$DOC\" \"$FAST_OK\" \"$OCR_BIN\" \"$OCR_UKR\" \"$OCR_ENG\"",
            "--",
            Quickshell.shellDir
        ]
        stdout: SplitParser {
            onRead: function(line) {
                if (line && line.trim() !== "")
                    doctorProc._buf += line.trim()
            }
        }
        onExited: function() {
            root.doctorRunning = false
            var raw = doctorProc._buf
            doctorProc._buf = ""
            var parsed = null
            try {
                parsed = JSON.parse(raw)
            } catch (e) {
                parsed = null
            }
            if (!parsed) {
                root.doctorRows = [{
                    id: "doctor_err",
                    status: "WARN",
                    title: I18n.t("onboarding.doc_unavailable"),
                    detail: "",
                    actionKind: "",
                    fixCmd: ""
                }]
                return
            }

            var checks = (parsed.doctor && Array.isArray(parsed.doctor.checks))
                ? parsed.doctor.checks : []
            var byId = {}
            for (var i = 0; i < checks.length; ++i) {
                var c = checks[i]
                if (c && c.id)
                    byId[String(c.id)] = c
            }

            var rows = []

            // 1. Audio / PipeWire & daemon
            var audioCheck = byId["pipewire"] || byId["audio"] || byId["daemon"] || null
            rows.push({
                id: "audio",
                status: audioCheck ? String(audioCheck.status || "OK") : "OK",
                title: I18n.t("onboarding.doc_audio"),
                detail: audioCheck && audioCheck.detail ? String(audioCheck.detail) : "PipeWire",
                actionKind: (audioCheck && audioCheck.fix && audioCheck.status !== "OK") ? "copy" : "",
                fixCmd: audioCheck && audioCheck.fix ? String(audioCheck.fix) : ""
            })

            // 2. Brightness
            var briCheck = byId["backlight"] || byId["brightness"] || null
            rows.push({
                id: "brightness",
                status: briCheck ? String(briCheck.status || "OK") : "OK",
                title: I18n.t("onboarding.doc_brightness"),
                detail: briCheck && briCheck.detail
                    ? String(briCheck.detail)
                    : I18n.t("onboarding.doc_brightness_ready"),
                actionKind: (briCheck && briCheck.fix && briCheck.status !== "OK") ? "copy" : "",
                fixCmd: briCheck && briCheck.fix ? String(briCheck.fix) : ""
            })

            // 3. Fonts
            var fontCheck = byId["fonts"] || byId["nerd_font"] || null
            rows.push({
                id: "fonts",
                status: fontCheck ? String(fontCheck.status || "OK") : "OK",
                title: I18n.t("onboarding.doc_fonts"),
                detail: fontCheck && fontCheck.detail
                    ? String(fontCheck.detail)
                    : I18n.t("onboarding.doc_fonts_ready"),
                actionKind: (fontCheck && fontCheck.fix && fontCheck.status !== "OK") ? "copy" : "",
                fixCmd: fontCheck && fontCheck.fix ? String(fontCheck.fix) : ""
            })

            // 4. QsuaFast C++ Scene Graph plugin
            var fastOk = parsed.fastOk === true
            rows.push({
                id: "qsuafast",
                status: fastOk ? "OK" : "WARN",
                title: I18n.t("onboarding.doc_qsuafast"),
                detail: fastOk
                    ? I18n.t("onboarding.doc_qsuafast_ok")
                    : I18n.t("onboarding.doc_qsuafast_missing"),
                actionKind: fastOk ? "" : "build_fast",
                fixCmd: ""
            })

            // 5. Tesseract OCR (ukr + eng)
            var ocrReady = parsed.ocrBin === true && (parsed.ocrUkr === true || parsed.ocrEng === true)
            var ocrFull = parsed.ocrBin === true && parsed.ocrUkr === true && parsed.ocrEng === true
            rows.push({
                id: "ocr",
                status: ocrFull ? "OK" : (ocrReady ? "WARN" : "WARN"),
                title: I18n.t("onboarding.doc_ocr"),
                detail: ocrFull
                    ? "tesseract (ukr + eng)"
                    : (parsed.ocrBin === true
                        ? I18n.t("onboarding.doc_ocr_partial")
                        : I18n.t("onboarding.doc_ocr_missing")),
                actionKind: ocrFull ? "" : "copy",
                fixCmd: "sudo pacman -S --needed tesseract tesseract-data-ukr tesseract-data-eng"
            })

            // 6. Surface any remaining FAIL checks from qsua doctor (e.g. Qt6 ABI mismatch)
            for (var j = 0; j < checks.length; ++j) {
                var chk = checks[j]
                if (!chk || chk.status !== "FAIL")
                    continue
                var cid = String(chk.id || ("fail_" + j))
                if (cid === "pipewire" || cid === "audio" || cid === "backlight"
                        || cid === "brightness" || cid === "fonts" || cid === "nerd_font")
                    continue
                rows.push({
                    id: cid,
                    status: "FAIL",
                    title: String(chk.title || cid),
                    detail: String(chk.detail || ""),
                    actionKind: chk.fix ? "copy" : "",
                    fixCmd: chk.fix ? String(chk.fix) : ""
                })
            }

            root.doctorRows = rows
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.shown
        onActivated: root.finishOnboarding()
    }

    Rectangle {
        id: mainCard
        anchors.centerIn: parent
        width: 536
        implicitHeight: cardCol.implicitHeight + 44
        radius: Theme.radiusLg
        color: root.cardSurfaceColor
        border.width: 1
        border.color: Theme.softBorder
        clip: true

        ColumnLayout {
            id: cardCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 22
            spacing: 18

            // ---- Header: Title + 1 / 3 counter + Skip ----
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    RowLayout {
                        spacing: 8

                        Text {
                            text: I18n.t("onboarding.welcome_title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 18
                            font.weight: Font.DemiBold
                        }

                        Rectangle {
                            Layout.preferredHeight: 20
                            Layout.preferredWidth: stepIndicatorText.implicitWidth + 14
                            radius: 6
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)

                            Text {
                                id: stepIndicatorText
                                anchors.centerIn: parent
                                text: (root.currentStep + 1) + " / 3"
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    Text {
                        text: root.currentStep === 0
                            ? I18n.t("onboarding.step1_subtitle")
                            : (root.currentStep === 1
                                ? I18n.t("onboarding.step2_subtitle")
                                : I18n.t("onboarding.step3_subtitle"))
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                    }
                }

                Rectangle {
                    Layout.preferredHeight: 28
                    Layout.preferredWidth: skipLabel.implicitWidth + 18
                    radius: 8
                    color: skipMa.containsMouse
                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.07)
                        : "transparent"

                    Text {
                        id: skipLabel
                        anchors.centerIn: parent
                        text: I18n.t("onboarding.skip")
                        color: skipMa.containsMouse ? Theme.text : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: skipMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.finishOnboarding()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.softBorder
                opacity: 0.75
            }

            // ================= STEP 1: LANGUAGE & STARTER THEME =================
            ColumnLayout {
                visible: root.currentStep === 0
                Layout.fillWidth: true
                spacing: 14

                Text {
                    text: I18n.t("onboarding.lang_label")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Repeater {
                        model: [
                            { code: "uk", tag: "UA", name: "Українська" },
                            { code: "en", tag: "EN", name: "English" }
                        ]

                        delegate: Rectangle {
                            id: langOpt
                            required property var modelData
                            readonly property bool active: Config.interfaceLanguage === modelData.code

                            Layout.fillWidth: true
                            Layout.preferredHeight: 44
                            radius: Theme.radiusMd
                            color: active
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                                : (langMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                            border.width: 1
                            border.color: active ? Theme.accent : Theme.softBorder

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 14
                                anchors.rightMargin: 14
                                spacing: 8

                                Text {
                                    text: langOpt.modelData.tag
                                    color: langOpt.active ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: langOpt.modelData.name
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 13
                                    font.weight: langOpt.active ? Font.DemiBold : Font.Normal
                                }

                                Text {
                                    visible: langOpt.active
                                    text: "✓"
                                    color: Theme.accent
                                    font.pixelSize: 13
                                    font.bold: true
                                }
                            }

                            MouseArea {
                                id: langMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.setInterfaceLanguage(langOpt.modelData.code)
                            }
                        }
                    }
                }

                Text {
                    Layout.topMargin: 2
                    text: I18n.t("onboarding.theme_label")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 10
                    rowSpacing: 10

                    Repeater {
                        model: root.starterThemes

                        delegate: Rectangle {
                            id: themeCard
                            required property var modelData
                            readonly property bool selected: Config.themeBackground.toLowerCase() === modelData.bg.toLowerCase()
                                && !Config.themeGradientEnabled

                            Layout.fillWidth: true
                            Layout.preferredHeight: 54
                            radius: Theme.radiusMd
                            color: selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                : (themeMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                            border.width: 1
                            border.color: selected ? Theme.accent : Theme.softBorder

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                // Mini palette swatch
                                Rectangle {
                                    Layout.preferredWidth: 38
                                    Layout.preferredHeight: 28
                                    radius: 6
                                    color: themeCard.modelData.bg
                                    border.width: 1
                                    border.color: themeCard.modelData.border

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 5
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 12
                                        height: 12
                                        radius: 6
                                        color: themeCard.modelData.accent
                                    }

                                    Rectangle {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 5
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 10
                                        height: 10
                                        radius: 5
                                        color: themeCard.modelData.surface
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t(themeCard.modelData.titleKey)
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 13
                                    font.weight: themeCard.selected ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: themeCard.selected
                                    text: "✓"
                                    color: Theme.accent
                                    font.pixelSize: 13
                                    font.bold: true
                                }
                            }

                            MouseArea {
                                id: themeMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.applyStarterTheme(themeCard.modelData)
                            }
                        }
                    }
                }
            }

            // ================= STEP 2: PANEL STYLE (ISLANDS VS SOLID) =================
            ColumnLayout {
                visible: root.currentStep === 1
                Layout.fillWidth: true
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    Repeater {
                        model: [
                            {
                                id: "islands",
                                titleKey: "onboarding.bar_islands_title",
                                descKey: "onboarding.bar_islands_desc"
                            },
                            {
                                id: "solid",
                                titleKey: "onboarding.bar_solid_title",
                                descKey: "onboarding.bar_solid_desc"
                            }
                        ]

                        delegate: Rectangle {
                            id: barOpt
                            required property var modelData
                            readonly property bool selected: Config.panelBarStyle === modelData.id

                            Layout.fillWidth: true
                            Layout.preferredHeight: 158
                            radius: Theme.radiusMd
                            color: selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.13)
                                : (barMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                            border.width: 1
                            border.color: selected ? Theme.accent : Theme.softBorder

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 14
                                spacing: 10

                                // Mini schematic preview of TopBar
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 62
                                    radius: 8
                                    color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b, 0.72)
                                    border.width: 1
                                    border.color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.65)

                                    // Islands schematic
                                    RowLayout {
                                        visible: barOpt.modelData.id === "islands"
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.margins: 8
                                        height: 16
                                        spacing: 8

                                        Rectangle {
                                            Layout.preferredWidth: 42
                                            Layout.preferredHeight: 16
                                            radius: 8
                                            color: Theme.cfgSurface
                                            border.width: 1
                                            border.color: Theme.softBorder
                                        }
                                        Item { Layout.fillWidth: true }
                                        Rectangle {
                                            Layout.preferredWidth: 58
                                            Layout.preferredHeight: 16
                                            radius: 8
                                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                                            border.width: 1
                                            border.color: Theme.accent
                                        }
                                        Item { Layout.fillWidth: true }
                                        Rectangle {
                                            Layout.preferredWidth: 48
                                            Layout.preferredHeight: 16
                                            radius: 8
                                            color: Theme.cfgSurface
                                            border.width: 1
                                            border.color: Theme.softBorder
                                        }
                                    }

                                    // Solid bar schematic
                                    Rectangle {
                                        visible: barOpt.modelData.id === "solid"
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.margins: 8
                                        height: 18
                                        radius: 6
                                        color: Theme.cfgSurface
                                        border.width: 1
                                        border.color: Theme.softBorder

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 8
                                            Rectangle { width: 22; height: 6; radius: 3; color: Theme.accent }
                                            Item { Layout.fillWidth: true }
                                            Rectangle { width: 32; height: 6; radius: 3; color: Theme.textSub; opacity: 0.65 }
                                            Item { Layout.fillWidth: true }
                                            Rectangle { width: 24; height: 6; radius: 3; color: Theme.textMuted; opacity: 0.55 }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        Layout.fillWidth: true
                                        text: I18n.t(barOpt.modelData.titleKey)
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }

                                    Text {
                                        visible: barOpt.selected
                                        text: "✓"
                                        color: Theme.accent
                                        font.pixelSize: 13
                                        font.bold: true
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t(barOpt.modelData.descKey)
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    wrapMode: Text.WordWrap
                                }
                            }

                            MouseArea {
                                id: barMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.applyBarStyleChoice(barOpt.modelData.id)
                            }
                        }
                    }
                }
            }

            // ================= STEP 3: SYSTEM CHECK (qsua doctor) =================
            ColumnLayout {
                visible: root.currentStep === 2
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: docListCol.implicitHeight
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.softBorder
                    clip: true

                    ColumnLayout {
                        id: docListCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        spacing: 0

                        Rectangle {
                            visible: root.doctorRunning && root.doctorRows.length === 0
                            Layout.fillWidth: true
                            implicitHeight: 52
                            color: "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: I18n.t("onboarding.doc_checking")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                            }
                        }

                        Repeater {
                            model: root.doctorRows

                            delegate: Rectangle {
                                id: docRow
                                required property var modelData
                                required property int index

                                Layout.fillWidth: true
                                implicitHeight: 46
                                color: "transparent"

                                readonly property color dotColor: {
                                    var st = String(modelData.status || "OK")
                                    if (st === "OK") return Theme.accentGreen
                                    if (st === "FAIL") return Theme.accentRed
                                    return Theme.accentYellow
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    spacing: 10

                                    Rectangle {
                                        width: 8
                                        height: 8
                                        radius: 4
                                        color: docRow.dotColor
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1

                                        Text {
                                            Layout.fillWidth: true
                                            text: docRow.modelData.title
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            visible: String(docRow.modelData.detail || "") !== ""
                                            Layout.fillWidth: true
                                            text: docRow.modelData.detail
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                        }
                                    }

                                    StudioButton {
                                        visible: docRow.modelData.actionKind === "build_fast"
                                        label: root.buildingFast
                                            ? "…"
                                            : I18n.t("onboarding.doc_build_btn")
                                        primary: false
                                        enabled: !root.buildingFast
                                        onClicked: root.triggerBuildQsuaFast()
                                    }

                                    StudioButton {
                                        visible: docRow.modelData.actionKind === "copy"
                                        label: root.copiedId === docRow.modelData.id
                                            ? I18n.t("onboarding.doc_copied")
                                            : I18n.t("onboarding.doc_copy_fix")
                                        primary: false
                                        onClicked: root.copyFixCommand(docRow.modelData.id, docRow.modelData.fixCmd)
                                    }
                                }

                                Rectangle {
                                    visible: docRow.index < root.doctorRows.length - 1
                                    anchors.left: parent.left
                                    anchors.leftMargin: 14
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 1
                                    color: Theme.softBorder
                                    opacity: 0.65
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    StudioButton {
                        label: root.doctorRunning
                            ? I18n.t("onboarding.doc_checking")
                            : I18n.t("onboarding.doc_recheck")
                        primary: false
                        enabled: !root.doctorRunning
                        onClicked: root.runDoctorCheck()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.softBorder
                opacity: 0.75
            }

            // ---- Footer: Back / Next / Finish ----
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                StudioButton {
                    visible: root.currentStep > 0
                    label: I18n.t("onboarding.back")
                    primary: false
                    onClicked: root.currentStep = Math.max(0, root.currentStep - 1)
                }

                Item { Layout.fillWidth: true }

                StudioButton {
                    visible: root.currentStep < 2
                    label: I18n.t("onboarding.next")
                    primary: true
                    onClicked: root.currentStep = Math.min(2, root.currentStep + 1)
                }

                StudioButton {
                    visible: root.currentStep === 2
                    label: I18n.t("onboarding.finish")
                    primary: true
                    onClicked: root.finishOnboarding()
                }
            }
        }
    }
}
