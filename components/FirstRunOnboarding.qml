pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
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

    readonly property int padH: 24
    readonly property real hairline: DisplayScaleService.activeHairline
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

    // Єдина фіксована геометрія вікна для всіх 3 кроків (без стрибків висоти)
    implicitWidth: 600
    implicitHeight: 500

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
        if (Paths.immutable || root.buildingFast)
            return
        root.buildingFast = true
        buildFastProc.running = true
    }

    function copyFixCommand(rowId, cmd) {
        const text = String(cmd || "").trim()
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
            "SHELL_DIR=\"$1\"; QSUA_BIN=\"$2\"; " +
            "DOC=$(\"$QSUA_BIN\" doctor --json 2>/dev/null || printf '{\"checks\":[]}'); " +
            "FAST_OK=false; [ -f \"${SHELL_DIR}/plugins/QsuaFast/libQsuaFast.so\" ] && FAST_OK=true; " +
            "if [ \"$FAST_OK\" = false ] && [ -n \"${QML_IMPORT_PATH:-}\" ]; then " +
            "  OLD_IFS=\"$IFS\"; IFS=':'; " +
            "  for p in $QML_IMPORT_PATH; do [ -f \"$p/QsuaFast/libQsuaFast.so\" ] && FAST_OK=true && break; done; " +
            "  IFS=\"$OLD_IFS\"; " +
            "fi; " +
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
            Quickshell.shellDir,
            Paths.qsuaBin
        ]
        stdout: SplitParser {
            onRead: function(line) {
                if (line && line.trim() !== "")
                    doctorProc._buf += line.trim()
            }
        }
        onExited: function() {
            root.doctorRunning = false
            const raw = doctorProc._buf
            doctorProc._buf = ""
            let parsed = null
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

            const checks = (parsed.doctor && Array.isArray(parsed.doctor.checks))
                ? parsed.doctor.checks : []
            const byId = ({})
            for (let i = 0; i < checks.length; ++i) {
                const c = checks[i]
                if (c && c.id)
                    byId[String(c.id)] = c
            }

            const rows = []

            // 1. Audio / PipeWire & daemon
            const audioCheck = byId["pipewire"] || byId["audio"] || byId["daemon"] || null
            rows.push({
                id: "audio",
                status: audioCheck ? String(audioCheck.status || "OK") : "OK",
                title: I18n.t("onboarding.doc_audio"),
                detail: audioCheck && audioCheck.detail ? String(audioCheck.detail) : "PipeWire",
                actionKind: (audioCheck && audioCheck.fix && audioCheck.status !== "OK") ? "copy" : "",
                fixCmd: audioCheck && audioCheck.fix ? String(audioCheck.fix) : ""
            })

            // 2. Brightness
            const briCheck = byId["backlight"] || byId["brightness"] || null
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
            const fontCheck = byId["fonts"] || byId["nerd_font"] || null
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
            const fastOk = parsed.fastOk === true
            rows.push({
                id: "qsuafast",
                status: fastOk ? "OK" : "WARN",
                title: I18n.t("onboarding.doc_qsuafast"),
                detail: fastOk
                    ? I18n.t("onboarding.doc_qsuafast_ok")
                    : I18n.t("onboarding.doc_qsuafast_missing"),
                actionKind: (fastOk || Paths.immutable) ? "" : "build_fast",
                fixCmd: ""
            })

            // 5. Tesseract OCR (ukr + eng)
            const ocrReady = parsed.ocrBin === true && (parsed.ocrUkr === true || parsed.ocrEng === true)
            const ocrFull = parsed.ocrBin === true && parsed.ocrUkr === true && parsed.ocrEng === true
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
            for (let j = 0; j < checks.length; ++j) {
                const chk = checks[j]
                if (!chk || chk.status !== "FAIL")
                    continue
                const cid = String(chk.id || ("fail_" + j))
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

    // Компактна кнопка футера (36px висота, radius 10, рівні горизонтальні відступи 19px)
    component FooterButton: Rectangle {
        id: fbtn

        property string label: ""
        property bool primary: false
        signal clicked()

        implicitHeight: 36
        Layout.preferredHeight: 36
        implicitWidth: fbtnText.implicitWidth + 38
        Layout.preferredWidth: implicitWidth
        radius: 10
        color: fbtn.primary
            ? (fbtnMa.containsMouse ? Theme.accentHover : Theme.accent)
            : (fbtnMa.containsMouse
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.55))
        border.width: root.hairline
        border.color: fbtn.primary
            ? Theme.accentHover
            : (fbtnMa.containsMouse
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)
                : Theme.softBorder)
        opacity: fbtn.enabled ? 1.0 : 0.42

        Text {
            id: fbtnText
            anchors.centerIn: parent
            text: fbtn.label
            color: fbtn.primary ? Theme.textDark : Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: fbtn.primary ? Font.DemiBold : Theme.fontWeightMedium
            renderType: Theme.textRenderType
        }

        MouseArea {
            id: fbtnMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: fbtn.enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: fbtn.clicked()
        }
    }

    // Компактна кнопка дії для рядків перевірки (30px висота, вирівняна по центру)
    component InlineActionButton: Rectangle {
        id: ibtn

        property string label: ""
        property bool ghost: false
        signal clicked()

        implicitHeight: 30
        Layout.preferredHeight: 30
        implicitWidth: ibtnText.implicitWidth + 24
        Layout.preferredWidth: implicitWidth
        radius: 8
        color: ibtn.ghost
            ? (ibtnMa.containsMouse
                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                : "transparent")
            : (ibtnMa.containsMouse
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.65))
        border.width: root.hairline
        border.color: ibtnMa.containsMouse
            ? (ibtn.ghost ? Theme.softBorder : Theme.accent)
            : (ibtn.ghost
                ? Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.75)
                : Theme.softBorder)
        opacity: ibtn.enabled ? 1.0 : 0.45

        Text {
            id: ibtnText
            anchors.centerIn: parent
            text: ibtn.label
            color: ibtn.ghost
                ? (ibtnMa.containsMouse ? Theme.text : Theme.textSub)
                : Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 11
            font.weight: Theme.fontWeightMedium
            renderType: Theme.textRenderType
        }

        MouseArea {
            id: ibtnMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: ibtn.enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: ibtn.clicked()
        }
    }

    Rectangle {
        id: mainCard
        anchors.fill: parent
        radius: Theme.radiusLg
        color: root.cardSurfaceColor
        border.width: root.hairline
        border.color: Theme.softBorder
        clip: true

        ColumnLayout {
            id: cardCol
            anchors.fill: parent
            spacing: 0

            // =================================================================
            // HEADER (симетричні поля 24px, заголовок + бейдж 1 / 3 + Пропустити)
            // =================================================================
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: root.padH
                Layout.rightMargin: root.padH
                Layout.topMargin: 20
                Layout.bottomMargin: 16
                spacing: 12

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: I18n.t("onboarding.welcome_title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 17
                            font.weight: Font.DemiBold
                            renderType: Theme.textRenderType
                            elide: Text.ElideRight
                            Layout.alignment: Qt.AlignVCenter
                            Layout.maximumWidth: 380
                        }

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            Layout.preferredHeight: 22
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
                                renderType: Theme.textRenderType
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.currentStep === 0
                            ? I18n.t("onboarding.step1_subtitle")
                            : (root.currentStep === 1
                                ? I18n.t("onboarding.step2_subtitle")
                                : I18n.t("onboarding.step3_subtitle"))
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Theme.fontWeightRegular
                        renderType: Theme.textRenderType
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    Layout.alignment: Qt.AlignTop
                    Layout.preferredHeight: 26
                    Layout.preferredWidth: skipLabel.implicitWidth + 16
                    radius: 8
                    color: skipMa.containsMouse
                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                        : "transparent"
                    border.width: skipMa.containsMouse ? root.hairline : 0
                    border.color: Theme.softBorder

                    Text {
                        id: skipLabel
                        anchors.centerIn: parent
                        text: I18n.t("onboarding.skip")
                        color: skipMa.containsMouse ? Theme.text : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Theme.fontWeightMedium
                        renderType: Theme.textRenderType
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

            // 1px hairline-розділювач під шапкою
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: root.hairline
                color: Theme.softBorder
                opacity: 0.75
            }

            // =================================================================
            // СТАБІЛЬНА ОБЛАСТЬ КОНТЕНТУ (фіксована висота без стрибків кроків)
            // =================================================================
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 336

                // ================= STEP 1: LANGUAGE & STARTER THEME =================
                ColumnLayout {
                    visible: root.currentStep === 0
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: root.padH
                    anchors.rightMargin: root.padH
                    anchors.topMargin: 20
                    spacing: 12

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("onboarding.lang_label")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        renderType: Theme.textRenderType
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 12
                        rowSpacing: 10
                        uniformCellWidths: true

                        Repeater {
                            model: [
                                { code: "uk", tag: "UA", name: "Українська" },
                                { code: "en", tag: "EN", name: "English" }
                            ]

                            delegate: Rectangle {
                                id: langOpt
                                required property var modelData
                                readonly property bool active: Config.interfaceLanguage === langOpt.modelData.code

                                Layout.fillWidth: true
                                Layout.preferredHeight: 52
                                radius: Theme.radiusMd
                                color: langOpt.active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                                    : (langMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                                border.width: root.hairline
                                border.color: langOpt.active ? Theme.accent : Theme.softBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    spacing: 10

                                    Text {
                                        text: langOpt.modelData.tag
                                        color: langOpt.active ? Theme.accent : Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                        font.bold: true
                                        renderType: Theme.textRenderType
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: langOpt.modelData.name
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 13
                                        font.weight: langOpt.active ? Font.DemiBold : Theme.fontWeightRegular
                                        renderType: Theme.textRenderType
                                        elide: Text.ElideRight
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
                        Layout.fillWidth: true
                        Layout.topMargin: 8
                        text: I18n.t("onboarding.theme_label")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        renderType: Theme.textRenderType
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 12
                        rowSpacing: 10
                        uniformCellWidths: true

                        Repeater {
                            model: root.starterThemes

                            delegate: Rectangle {
                                id: themeCard
                                required property var modelData
                                readonly property bool selected: Config.themeBackground.toLowerCase() === themeCard.modelData.bg.toLowerCase()
                                    && !Config.themeGradientEnabled

                                Layout.fillWidth: true
                                Layout.preferredHeight: 52
                                radius: Theme.radiusMd
                                color: themeCard.selected
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                    : (themeMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                                border.width: root.hairline
                                border.color: themeCard.selected ? Theme.accent : Theme.softBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    spacing: 10

                                    // Міні-палітра теми
                                    Rectangle {
                                        Layout.preferredWidth: 38
                                        Layout.preferredHeight: 26
                                        radius: 6
                                        color: themeCard.modelData.bg
                                        border.width: root.hairline
                                        border.color: themeCard.modelData.border

                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 5
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 11
                                            height: 11
                                            radius: 5.5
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
                                        font.weight: themeCard.selected ? Font.DemiBold : Theme.fontWeightRegular
                                        renderType: Theme.textRenderType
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
                Item {
                    visible: root.currentStep === 1
                    anchors.fill: parent
                    anchors.leftMargin: root.padH
                    anchors.rightMargin: root.padH
                    anchors.topMargin: 20
                    anchors.bottomMargin: 20

                    RowLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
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
                                readonly property bool selected: Config.panelBarStyle === barOpt.modelData.id

                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.preferredHeight: 196
                                radius: Theme.radiusMd
                                color: barOpt.selected
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.13)
                                    : (barMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                                border.width: root.hairline
                                border.color: barOpt.selected ? Theme.accent : Theme.softBorder

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 16
                                    spacing: 12

                                    // Схематичне прев'ю верхньої панелі
                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 84
                                        radius: 8
                                        color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b, 0.78)
                                        border.width: root.hairline
                                        border.color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.65)

                                        // Прев'ю «Острови»
                                        RowLayout {
                                            visible: barOpt.modelData.id === "islands"
                                            anchors.top: parent.top
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.margins: 10
                                            height: 18
                                            spacing: 8

                                            Rectangle {
                                                Layout.preferredWidth: 44
                                                Layout.preferredHeight: 16
                                                radius: 8
                                                color: Theme.cfgSurface
                                                border.width: root.hairline
                                                border.color: Theme.softBorder
                                            }
                                            Item { Layout.fillWidth: true }
                                            Rectangle {
                                                Layout.preferredWidth: 60
                                                Layout.preferredHeight: 16
                                                radius: 8
                                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                                                border.width: root.hairline
                                                border.color: Theme.accent
                                            }
                                            Item { Layout.fillWidth: true }
                                            Rectangle {
                                                Layout.preferredWidth: 44
                                                Layout.preferredHeight: 16
                                                radius: 8
                                                color: Theme.cfgSurface
                                                border.width: root.hairline
                                                border.color: Theme.softBorder
                                            }
                                        }

                                        // Прев'ю «Суцільна»
                                        Rectangle {
                                            visible: barOpt.modelData.id === "solid"
                                            anchors.top: parent.top
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.margins: 10
                                            height: 18
                                            radius: 6
                                            color: Theme.cfgSurface
                                            border.width: root.hairline
                                            border.color: Theme.softBorder

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 8
                                                anchors.rightMargin: 8
                                                spacing: 6

                                                Rectangle {
                                                    Layout.preferredWidth: 24
                                                    Layout.preferredHeight: 6
                                                    radius: 3
                                                    color: Theme.accent
                                                }
                                                Item { Layout.fillWidth: true }
                                                Rectangle {
                                                    Layout.preferredWidth: 36
                                                    Layout.preferredHeight: 6
                                                    radius: 3
                                                    color: Theme.textSub
                                                    opacity: 0.65
                                                }
                                                Item { Layout.fillWidth: true }
                                                Rectangle {
                                                    Layout.preferredWidth: 24
                                                    Layout.preferredHeight: 6
                                                    radius: 3
                                                    color: Theme.textMuted
                                                    opacity: 0.55
                                                }
                                            }
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Text {
                                            Layout.fillWidth: true
                                            text: I18n.t(barOpt.modelData.titleKey)
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 13
                                            font.weight: Font.DemiBold
                                            renderType: Theme.textRenderType
                                            elide: Text.ElideRight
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
                                        Layout.fillHeight: true
                                        text: I18n.t(barOpt.modelData.descKey)
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.weight: Theme.fontWeightRegular
                                        renderType: Theme.textRenderType
                                        wrapMode: Text.WordWrap
                                        verticalAlignment: Text.AlignTop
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
                    anchors.fill: parent
                    anchors.leftMargin: root.padH
                    anchors.rightMargin: root.padH
                    anchors.topMargin: 16
                    anchors.bottomMargin: 16
                    spacing: 10

                    // Верхня компактна панель над списком: заголовок + «Перевірити знову»
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            text: I18n.t("onboarding.doc_components")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            renderType: Theme.textRenderType
                        }

                        InlineActionButton {
                            Layout.alignment: Qt.AlignVCenter
                            ghost: true
                            label: root.doctorRunning
                                ? I18n.t("onboarding.doc_checking")
                                : I18n.t("onboarding.doc_recheck")
                            enabled: !root.doctorRunning
                            onClicked: root.runDoctorCheck()
                        }
                    }

                    // Список перевірок із рівномірним ритмом 12px 16px (54px на рядок)
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(276, Math.max(56, docListCol.implicitHeight + 2))
                        radius: Theme.radiusMd
                        color: Theme.glassCard
                        border.width: root.hairline
                        border.color: Theme.softBorder
                        clip: true

                        Flickable {
                            id: docFlick
                            anchors.fill: parent
                            anchors.margins: 1
                            contentWidth: width
                            contentHeight: docListCol.implicitHeight
                            clip: true
                            interactive: contentHeight > height
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollBar.vertical: ScrollBar {
                                policy: docFlick.contentHeight > docFlick.height
                                    ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                                width: 4
                            }

                            ColumnLayout {
                                id: docListCol
                                width: docFlick.width
                                spacing: 0

                                Item {
                                    visible: root.doctorRunning && root.doctorRows.length === 0
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 54

                                    Text {
                                        anchors.centerIn: parent
                                        text: I18n.t("onboarding.doc_checking")
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        renderType: Theme.textRenderType
                                    }
                                }

                                Repeater {
                                    model: root.doctorRows

                                    delegate: Rectangle {
                                        id: docRow
                                        required property var modelData
                                        required property int index

                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 54
                                        color: "transparent"

                                        readonly property color dotColor: {
                                            const st = String(docRow.modelData.status || "OK")
                                            if (st === "OK") return Theme.accentGreen
                                            if (st === "FAIL") return Theme.accentRed
                                            return Theme.accentYellow
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 16
                                            anchors.rightMargin: 16
                                            anchors.topMargin: 12
                                            anchors.bottomMargin: 12
                                            spacing: 12

                                            Rectangle {
                                                Layout.preferredWidth: 8
                                                Layout.preferredHeight: 8
                                                Layout.alignment: Qt.AlignVCenter
                                                radius: 4
                                                color: docRow.dotColor
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.alignment: Qt.AlignVCenter
                                                spacing: 2

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: docRow.modelData.title
                                                    color: Theme.text
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: 12
                                                    font.weight: Theme.fontWeightMedium
                                                    renderType: Theme.textRenderType
                                                    elide: Text.ElideRight
                                                }

                                                Text {
                                                    visible: String(docRow.modelData.detail || "") !== ""
                                                    Layout.fillWidth: true
                                                    text: docRow.modelData.detail
                                                    color: Theme.textMuted
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 10
                                                    renderType: Theme.textRenderType
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            InlineActionButton {
                                                visible: docRow.modelData.actionKind === "build_fast" && !Paths.immutable
                                                Layout.alignment: Qt.AlignVCenter
                                                label: root.buildingFast
                                                    ? "…"
                                                    : I18n.t("onboarding.doc_build_btn")
                                                enabled: !root.buildingFast
                                                onClicked: root.triggerBuildQsuaFast()
                                            }

                                            InlineActionButton {
                                                visible: docRow.modelData.actionKind === "copy"
                                                Layout.alignment: Qt.AlignVCenter
                                                label: root.copiedId === docRow.modelData.id
                                                    ? I18n.t("onboarding.doc_copied")
                                                    : I18n.t("onboarding.doc_copy_fix")
                                                onClicked: root.copyFixCommand(docRow.modelData.id, docRow.modelData.fixCmd)
                                            }
                                        }

                                        Rectangle {
                                            visible: docRow.index < root.doctorRows.length - 1
                                            anchors.left: parent.left
                                            anchors.leftMargin: 16
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            height: root.hairline
                                            color: Theme.softBorder
                                            opacity: 0.65
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }
                }
            }

            // 1px hairline-розділювач над футером
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: root.hairline
                color: Theme.softBorder
                opacity: 0.75
            }

            // =================================================================
            // FOOTER (Назад / Далі / Готово — 24px по краях, висота кнопок 36px)
            // =================================================================
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: root.padH
                Layout.rightMargin: root.padH
                Layout.topMargin: 14
                Layout.bottomMargin: 16
                spacing: 10

                FooterButton {
                    visible: root.currentStep > 0
                    label: I18n.t("onboarding.back")
                    primary: false
                    onClicked: root.currentStep = Math.max(0, root.currentStep - 1)
                }

                Item { Layout.fillWidth: true }

                FooterButton {
                    visible: root.currentStep < 2
                    label: I18n.t("onboarding.next")
                    primary: true
                    onClicked: root.currentStep = Math.min(2, root.currentStep + 1)
                }

                FooterButton {
                    visible: root.currentStep === 2
                    label: I18n.t("onboarding.finish")
                    primary: true
                    onClicked: root.finishOnboarding()
                }
            }
        }
    }
}
