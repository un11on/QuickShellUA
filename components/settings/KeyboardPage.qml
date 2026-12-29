import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "../keyboard"
import "../keyboard/KeyboardLayoutLogic.js" as KbLogic

// ============================================================================
// KeyboardPage — розділ «Настройки → Клавіатура та розкладки».
//
// Керує розкладками, гарячою клавішею та індикатором мови. Усі зміни
// накопичуються в чернетці й застосовуються одним натисканням через
// KeyboardLayout (перевірка → Hyprland IPC → перевірка → збереження).
// Поточна розкладка береться з того самого сервісу, що й індикатор панелі.
// ============================================================================
Item {
    id: kbRoot
    anchors.fill: parent
    Layout.fillWidth: true
    Layout.fillHeight: true

    // ---------------- Чернетка налаштувань ----------------
    property var draftLayouts: []
    property string draftHotkey: "alt_shift"
    property string draftCustomShortcut: ""
    property bool draftIndicatorEnabled: true
    property bool draftPanelVisible: true

    property bool dirty: false
    property string errorKey: ""
    property var errorParams: ({})
    property bool errorFromValidation: false
    property bool errorFromLayout: false
    readonly property string errorText: {
        if (kbRoot.errorFromLayout)
            return KeyboardLayout.lastError
        if (kbRoot.errorFromValidation)
            return kbRoot.validationMessage
        return kbRoot.errorKey === ""
            ? "" : I18n.t(kbRoot.errorKey, kbRoot.errorParams)
    }
    property string statusKey: ""
    readonly property string statusText: statusKey === ""
        ? "" : I18n.t(statusKey)
    property bool statusIsError: false

    property bool addOpen: false
    property string addQuery: ""

    property bool recording: false
    property string recordingMods: ""
    readonly property string recordingHint: {
        if (!kbRoot.recording)
            return ""
        return kbRoot.recordingMods.length > 0
            ? I18n.t("settings.keyboardpage.modifier_combo_with_ellipsis", {
                  combo: kbRoot.recordingMods
              })
            : I18n.t("settings.keyboardpage.press_a_combination")
    }
    property string recordErrorKey: ""
    property var recordErrorParams: ({})
    readonly property string recordError: recordErrorKey === ""
        ? "" : I18n.t(recordErrorKey, recordErrorParams)

    function clearError() {
        kbRoot.errorKey = ""
        kbRoot.errorParams = ({})
        kbRoot.errorFromValidation = false
        kbRoot.errorFromLayout = false
    }

    function setError(key, params) {
        kbRoot.errorFromValidation = false
        kbRoot.errorFromLayout = false
        kbRoot.errorKey = String(key || "")
        kbRoot.errorParams = params && typeof params === "object" ? params : ({})
    }

    function clearRecordError() {
        kbRoot.recordErrorKey = ""
        kbRoot.recordErrorParams = ({})
    }

    function setRecordError(key, params) {
        kbRoot.recordErrorKey = String(key || "")
        kbRoot.recordErrorParams = params && typeof params === "object" ? params : ({})
    }

    readonly property var resolvedHotkey: {
        var _lang = I18n.language
        return KbLogic.resolveHotkey(kbRoot.draftHotkey, kbRoot.draftCustomShortcut)
    }
    readonly property var layoutCheck: {
        var _lang = I18n.language
        return KbLogic.validateLayouts(kbRoot.draftLayouts, KeyboardLayout.catalogMap)
    }
    readonly property var draftConflict: {
        if (!kbRoot.resolvedHotkey.ok || !KeyboardLayout.bindsLoaded)
            return null
        return KbLogic.findBindConflict(kbRoot.resolvedHotkey, KeyboardLayout.hyprBinds,
            KeyboardLayout.managedBindDescription)
    }
    readonly property string conflictMessage: {
        if (!kbRoot.resolvedHotkey.ok)
            return ""
        if (!KeyboardLayout.bindsLoaded)
            return ""
        if (kbRoot.draftConflict) {
            return I18n.t("settings.keyboardpage.conflict_message",
                          { combination: KbLogic.conflictLabel(kbRoot.draftConflict) })
        }
        return ""
    }
    readonly property string validationMessage: {
        if (!kbRoot.layoutCheck.ok)
            return kbRoot.layoutCheck.error
        if (!kbRoot.resolvedHotkey.ok)
            return kbRoot.resolvedHotkey.error
        if (kbRoot.conflictMessage !== "")
            return kbRoot.conflictMessage
        return ""
    }
    readonly property bool canApply: kbRoot.dirty && kbRoot.validationMessage === ""
        && !KeyboardLayout.applyBusy
    readonly property var availableLayouts: {
        var _lang = I18n.language
        var _catalogRev = KeyboardLayout.catalog
        return KbLogic.filterCatalog(_catalogRev, kbRoot.draftLayouts, kbRoot.addQuery)
    }

    function presetDescription(preset) {
        var _lang = I18n.language
        return KbLogic.presetDescription(preset)
    }


    // ------------------------------------------------------------------
    // Перевикористовувані контроли у стилі QuickShellUA
    // ------------------------------------------------------------------
    component SectionTitle: Text {
        color: Theme.textMuted
        font.pixelSize: 11
        font.bold: true
        font.family: Theme.fontMono
    }

    component ActionButton: Rectangle {
        id: btn

        property string label: ""
        property string glyph: ""
        property bool primary: false
        property bool danger: false
        signal clicked()

        implicitWidth: btnRow.implicitWidth + 24
        implicitHeight: 32
        radius: Theme.radiusSm
        opacity: enabled ? 1 : 0.42

        color: {
            if (!enabled)
                return Theme.glassCard
            if (primary)
                return btnMouse.containsMouse ? Theme.accentHover : Theme.accent
            if (danger)
                return btnMouse.containsMouse
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                    : Theme.glassCard
            return btnMouse.containsMouse ? Theme.glassCardHover : Theme.glassCard
        }
        border.width: 1
        border.color: {
            if (primary)
                return Theme.accent
            if (danger)
                return Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.38)
            return Theme.softBorder
        }

        Behavior on color { ColorAnimation { duration: Theme.animFast } }

        Row {
            id: btnRow
            anchors.centerIn: parent
            spacing: 6

            Text {
                visible: btn.glyph !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: btn.glyph
                color: btn.primary ? Theme.textDark : (btn.danger ? Theme.accentRed : Theme.textSub)
                font.family: Theme.fontMono
                font.pixelSize: 12
            }

            Text {
                font.family: Theme.fontUi
                anchors.verticalCenter: parent.verticalCenter
                text: btn.label
                color: btn.primary ? Theme.textDark : (btn.danger ? Theme.accentRed : Theme.textSub)
                font.pixelSize: 11
                font.bold: btn.primary || btn.danger
            }
        }

        MouseArea {
            id: btnMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: btn.enabled
            cursorShape: btn.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: btn.clicked()
        }
    }

    component MiniButton: Rectangle {
        id: mb

        property string glyph: "↑"
        property bool danger: false
        signal clicked()

        implicitWidth: 30
        implicitHeight: 30
        radius: Theme.radiusSm
        opacity: enabled ? 1 : 0.32

        color: mbMouse.containsMouse && enabled
            ? (danger
                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                : Theme.glassCardHover)
            : Theme.glassCard
        border.width: 1
        border.color: danger && enabled
            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.32)
            : Theme.softBorder

        Behavior on color { ColorAnimation { duration: Theme.animFast } }

        Text {
            anchors.centerIn: parent
            text: mb.glyph
            color: mb.danger && mb.enabled ? Theme.accentRed : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 13
            font.bold: true
        }

        MouseArea {
            id: mbMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: mb.enabled
            cursorShape: mb.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: mb.clicked()
        }
    }

    // ------------------------------------------------------------------
    // Синхронізація з Config та дії з чернеткою
    // ------------------------------------------------------------------
    function panelModuleActive() {
        if (!Config.panelLayout)
            return false
        var cur = Config.normalizeLayout(Config.panelLayout)
        var zones = ["left", "center", "right"]
        for (var z = 0; z < zones.length; ++z) {
            var list = cur[zones[z]] || []
            for (var i = 0; i < list.length; ++i) {
                if (list[i] && list[i].id === "keyboardlayout")
                    return true
            }
        }
        return false
    }

    function syncFromConfig(clearMessages) {
        kbRoot.draftLayouts = (Config.keyboardLayouts || ["us", "ua"]).slice()
        kbRoot.draftHotkey = Config.keyboardHotkey || "alt_shift"
        kbRoot.draftCustomShortcut = Config.keyboardCustomShortcut || ""
        kbRoot.draftIndicatorEnabled = Config.keyboardIndicatorEnabled !== false
        kbRoot.draftPanelVisible = kbRoot.panelModuleActive()
        kbRoot.dirty = false
        kbRoot.recording = false
        kbRoot.recordingMods = ""
        kbRoot.clearRecordError()
        kbRoot.addOpen = false
        kbRoot.addQuery = ""
        if (clearMessages) {
            kbRoot.clearError()
            kbRoot.statusKey = ""
            kbRoot.statusIsError = false
        }
    }

    function markDirty() {
        kbRoot.dirty = true
        kbRoot.clearError()
        kbRoot.statusKey = ""
        kbRoot.statusIsError = false
    }

    // ---------------- Розкладки ----------------
    function addLayout(code) {
        var norm = KbLogic.normalizeLayoutCode(code)
        if (norm === "" || !KbLogic.isKnownLayout(norm, KeyboardLayout.catalogMap)) {
            kbRoot.setError("settings.keyboardpage.layout_not_supported", { code: String(code) })
            return
        }
        if (kbRoot.draftLayouts.indexOf(norm) >= 0) {
            kbRoot.setError("keyboard.keyboardlayoutlogic.duplicate_layout", { code: norm.toUpperCase() })
            return
        }
        if (kbRoot.draftLayouts.length >= KbLogic.MAX_LAYOUTS) {
            kbRoot.setError("settings.keyboardpage.max_layouts_reached", { max: KbLogic.MAX_LAYOUTS })
            return
        }
        var next = kbRoot.draftLayouts.slice()
        next.push(norm)
        kbRoot.draftLayouts = next
        kbRoot.addQuery = ""
        kbRoot.clearRecordError()
        kbRoot.markDirty()
    }

    function removeLayout(index) {
        if (index < 0 || index >= kbRoot.draftLayouts.length)
            return
        if (kbRoot.draftLayouts.length <= 1) {
            kbRoot.setError("settings.keyboardpage.cannot_remove_the_only_active_layout")
            return
        }
        var next = kbRoot.draftLayouts.slice()
        next.splice(index, 1)
        kbRoot.draftLayouts = next
        kbRoot.markDirty()
    }

    function moveLayout(index, delta) {
        var target = index + delta
        if (index < 0 || index >= kbRoot.draftLayouts.length
                || target < 0 || target >= kbRoot.draftLayouts.length)
            return
        var next = kbRoot.draftLayouts.slice()
        var tmp = next[index]
        next[index] = next[target]
        next[target] = tmp
        kbRoot.draftLayouts = next
        kbRoot.markDirty()
    }

    function makePrimary(index) {
        if (index <= 0 || index >= kbRoot.draftLayouts.length)
            return
        var next = kbRoot.draftLayouts.slice()
        var item = next.splice(index, 1)[0]
        next.unshift(item)
        kbRoot.draftLayouts = next
        kbRoot.markDirty()
    }

    // ---------------- Гаряча клавіша ----------------
    function selectPreset(key) {
        kbRoot.draftHotkey = key
        kbRoot.recording = false
        kbRoot.recordingMods = ""
        kbRoot.clearRecordError()
        kbRoot.markDirty()
        KeyboardLayout.refreshBinds()
    }

    function selectCustom() {
        kbRoot.draftHotkey = "custom"
        kbRoot.recording = false
        kbRoot.recordingMods = ""
        kbRoot.markDirty()
    }

    function startRecording() {
        kbRoot.draftHotkey = "custom"
        kbRoot.recording = true
        kbRoot.recordingMods = ""
        kbRoot.clearRecordError()
        kbRoot.markDirty()
        Qt.callLater(function() {
            if (kbRoot.recording)
                recorder.forceActiveFocus()
        })
    }

    function stopRecording() {
        kbRoot.recording = false
        kbRoot.recordingMods = ""
    }

    function clearCustomShortcut() {
        kbRoot.draftCustomShortcut = ""
        kbRoot.recording = false
        kbRoot.recordingMods = ""
        kbRoot.clearRecordError()
        kbRoot.markDirty()
    }

    function isModifierKey(key) {
        return key === Qt.Key_Shift || key === Qt.Key_Control
            || key === Qt.Key_Alt || key === Qt.Key_Meta
            || key === Qt.Key_AltGr
    }

    function modifierCombo(modifiers) {
        var parts = []
        if (modifiers & Qt.ControlModifier) parts.push("Ctrl")
        if (modifiers & Qt.AltModifier) parts.push("Alt")
        if (modifiers & Qt.MetaModifier) parts.push("Super")
        if (modifiers & Qt.ShiftModifier) parts.push("Shift")
        return parts.join(" + ")
    }

    function keyNameFromEvent(event) {
        var k = event.key
        if (k >= Qt.Key_A && k <= Qt.Key_Z)
            return String.fromCharCode(k)
        if (k >= Qt.Key_0 && k <= Qt.Key_9)
            return String.fromCharCode(k)
        if (k >= Qt.Key_F1 && k <= Qt.Key_F12)
            return "F" + (k - Qt.Key_F1 + 1)
        switch (k) {
        case Qt.Key_Space: return "SPACE"
        case Qt.Key_Return:
        case Qt.Key_Enter: return "RETURN"
        case Qt.Key_Tab: return "TAB"
        case Qt.Key_Backspace: return "BACKSPACE"
        case Qt.Key_Delete: return "DELETE"
        case Qt.Key_Insert: return "INSERT"
        case Qt.Key_Home: return "HOME"
        case Qt.Key_End: return "END"
        case Qt.Key_PageUp: return "PAGE_UP"
        case Qt.Key_PageDown: return "PAGE_DOWN"
        case Qt.Key_Left: return "LEFT"
        case Qt.Key_Right: return "RIGHT"
        case Qt.Key_Up: return "UP"
        case Qt.Key_Down: return "DOWN"
        case Qt.Key_CapsLock: return "CAPS_LOCK"
        case Qt.Key_Print: return "PRINT"
        case Qt.Key_Pause: return "PAUSE"
        case Qt.Key_Menu: return "MENU"
        }
        return ""
    }

    function onRecorderPressed(event) {
        if (!kbRoot.recording)
            return
        if (event.key === Qt.Key_Escape) {
            kbRoot.stopRecording()
            event.accepted = true
            return
        }
        if (kbRoot.isModifierKey(event.key)) {
            kbRoot.recordingMods = kbRoot.modifierCombo(event.modifiers)
            event.accepted = true
            return
        }
        var keyName = kbRoot.keyNameFromEvent(event)
        event.accepted = true
        if (keyName === "") {
            kbRoot.setRecordError("settings.keyboardpage.this_key_is_not_supported_for_a_custom_short")
            return
        }
        var mods = []
        if (event.modifiers & Qt.ControlModifier) mods.push("CTRL")
        if (event.modifiers & Qt.AltModifier) mods.push("ALT")
        if (event.modifiers & Qt.MetaModifier) mods.push("SUPER")
        if (event.modifiers & Qt.ShiftModifier) mods.push("SHIFT")
        var parsed = KbLogic.comboFromParts(mods, keyName)
        if (!parsed.ok) {
            kbRoot.setRecordError(parsed.errorKey, parsed.errorParams)
            return
        }
        var resolved = KbLogic.resolveHotkey("custom", parsed.canonical)
        if (!resolved.ok) {
            kbRoot.setRecordError(resolved.errorKey, resolved.errorParams)
            return
        }
        kbRoot.draftHotkey = "custom"
        kbRoot.draftCustomShortcut = resolved.customShortcut || parsed.canonical
        kbRoot.recording = false
        kbRoot.recordingMods = ""
        kbRoot.clearRecordError()
        kbRoot.markDirty()
        KeyboardLayout.refreshBinds()
    }

    function applyDraft() {
        kbRoot.clearError()
        kbRoot.statusKey = ""
        kbRoot.statusIsError = false
        if (KeyboardLayout.applyBusy)
            return
        if (kbRoot.validationMessage !== "") {
            kbRoot.errorFromValidation = true
            return
        }
        kbRoot.recording = false
        kbRoot.recordingMods = ""
        KeyboardLayout.applyDraft({
            layouts: kbRoot.draftLayouts,
            hotkey: kbRoot.draftHotkey,
            customShortcut: kbRoot.draftCustomShortcut,
            indicatorEnabled: kbRoot.draftIndicatorEnabled,
            panelVisible: kbRoot.draftPanelVisible
        })
    }

    function resetDraft() {
        kbRoot.syncFromConfig(true)
    }

    Component.onCompleted: {
        kbRoot.syncFromConfig(true)
        KeyboardLayout.refreshNow()
    }

    Connections {
        target: KeyboardLayout
        function onApplyFinished(ok) {
            if (ok) {
                kbRoot.syncFromConfig(false)
                kbRoot.statusKey = String(KeyboardLayout.lastSuccessKey || "")
                kbRoot.statusIsError = false
                kbRoot.clearError()
            } else {
                kbRoot.statusKey = ""
                kbRoot.statusIsError = true
                kbRoot.clearError()
                kbRoot.errorFromLayout = true
            }
        }
    }

    // ====================================================================
    // UI
    // ====================================================================
    Flickable {
        id: page
        anchors.fill: parent
        contentWidth: width
        contentHeight: content.implicitHeight + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
            contentItem: Rectangle {
                implicitWidth: 4
                radius: 2
                color: Theme.textMuted
                opacity: 0.4
            }
        }

        ColumnLayout {
            id: content
            width: Math.min(page.width - 48, 680)
            x: Math.round((page.width - width) * 0.5)
            y: 12
            spacing: Theme.spaceLg

            SettingsPageHeader {
                title: I18n.t("palette.palettedata.keyboard_layouts")
                subtitle: I18n.t("settings.keyboardpage.manage_languages_switching_order_and_the_pan")
            }

            // ---------------- Поточна розкладка ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: activeRow.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                RowLayout {
                    id: activeRow
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 14

                    Rectangle {
                        Layout.preferredWidth: 58
                        Layout.preferredHeight: 58
                        radius: Theme.radiusMd
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        border.width: 1
                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.38)

                        Text {
                            anchors.centerIn: parent
                            text: KeyboardLayout.activeDisplay
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 22
                            font.bold: true
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        SectionTitle {
                            text: I18n.t("settings.keyboardpage.current_layout")
                            SettingsSearchAnchor { settingId: "keyboard.current" }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                font.family: Theme.fontUi
                                text: KeyboardLayout.layoutLabel(KeyboardLayout.activeCode)
                                color: Theme.text
                                font.pixelSize: 15
                                font.bold: true
                                elide: Text.ElideRight
                                Layout.maximumWidth: 260
                            }

                            Rectangle {
                                implicitWidth: codeChip.implicitWidth + 12
                                implicitHeight: 18
                                radius: 9
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                Text {
                                    id: codeChip
                                    anchors.centerIn: parent
                                    text: String(KeyboardLayout.activeCode || "—").toUpperCase()
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }
                        }

                        Text {
                            font.family: Theme.fontUi
                            Layout.fillWidth: true
                            text: KeyboardLayout.activeKeymap.length > 0
                                ? I18n.t("settings.keyboardpage.hyprland_keymap_value", { value: KeyboardLayout.activeKeymap })
                                : I18n.t("settings.keyboardpage.hyprland_keymap_determining")
                            color: Theme.textMuted
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    ColumnLayout {
                        spacing: 4
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter

                        Text {
                            font.family: Theme.fontUi
                            Layout.alignment: Qt.AlignRight
                            text: I18n.t("settings.keyboardpage.active_layouts_count",
                                         { count: KeyboardLayout.activeLayouts ? KeyboardLayout.activeLayouts.length : 0 })
                            color: Theme.textSub
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                        Text {
                            font.family: Theme.fontUi
                            Layout.alignment: Qt.AlignRight
                            text: KeyboardLayout.keyboards.length > 0
                                ? I18n.t("settings.keyboardpage.keyboards_in_hyprland_count",
                                         { count: KeyboardLayout.keyboards.length })
                                : I18n.t("settings.keyboardpage.hyprland_keyboards")
                            color: Theme.textMuted
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                    }
                }
            }

            // ---------------- Розкладки ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: layoutsCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: layoutsCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        SectionTitle {
                            text: I18n.t("settings.keyboardpage.layouts_2")
                            SettingsSearchAnchor { settingId: "keyboard.layouts" }
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: kbRoot.draftLayouts.length + " / " + KbLogic.MAX_LAYOUTS
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.bold: true
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("settings.keyboardpage.the_first_layout_in_the_list_is_primary_the")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: kbRoot.draftLayouts

                            delegate: Rectangle {
                                id: layoutRow
                                required property var modelData
                                required property int index

                                readonly property bool isPrimary: index === 0
                                readonly property bool isActiveNow: String(modelData).toLowerCase()
                                    === String(KeyboardLayout.activeCode || "").toLowerCase()

                                Layout.fillWidth: true
                                Layout.preferredHeight: 54
                                radius: Theme.radiusSm
                                color: isPrimary
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                                    : Theme.glassCardHover
                                border.width: 1
                                border.color: isPrimary
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.34)
                                    : Theme.softBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 8
                                    spacing: 8

                                    Text {
                                        text: String(layoutRow.index + 1)
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                        Layout.preferredWidth: 14
                                        horizontalAlignment: Text.AlignHCenter
                                    }

                                    Rectangle {
                                        Layout.preferredWidth: 36
                                        Layout.preferredHeight: 30
                                        radius: Theme.radiusSm
                                        color: layoutRow.isActiveNow
                                            ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.16)
                                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                        border.width: 1
                                        border.color: layoutRow.isActiveNow
                                            ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.40)
                                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.30)

                                        Text {
                                            anchors.centerIn: parent
                                            text: KbLogic.displayCode(layoutRow.modelData)
                                            color: layoutRow.isActiveNow ? Theme.accentGreen : Theme.accent
                                            font.family: Theme.fontMono
                                            font.pixelSize: 11
                                            font.bold: true
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                font.family: Theme.fontUi
                                                Layout.fillWidth: true
                                                text: KeyboardLayout.layoutLabel(layoutRow.modelData)
                                                color: Theme.text
                                                font.pixelSize: 12
                                                font.bold: true
                                                elide: Text.ElideRight
                                            }

                                            Rectangle {
                                                visible: layoutRow.isPrimary
                                                implicitWidth: primaryLabel.implicitWidth + 12
                                                implicitHeight: 18
                                                radius: 9
                                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)

                                                Text {
                                                    font.family: Theme.fontUi
                                                    id: primaryLabel
                                                    anchors.centerIn: parent
                                                    text: I18n.t("settings.keyboardpage.primary")
                                                    color: Theme.accent
                                                    font.pixelSize: 8
                                                    font.bold: true
                                                }
                                            }

                                            Rectangle {
                                                visible: layoutRow.isActiveNow
                                                implicitWidth: activeNowLabel.implicitWidth + 12
                                                implicitHeight: 18
                                                radius: 9
                                                color: Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.14)

                                                Text {
                                                    font.family: Theme.fontUi
                                                    id: activeNowLabel
                                                    anchors.centerIn: parent
                                                    text: I18n.t("settings.keyboardpage.now")
                                                    color: Theme.accentGreen
                                                    font.pixelSize: 8
                                                    font.bold: true
                                                }
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: I18n.t("settings.keyboardpage.xkb_code_value", {
                                                code: String(layoutRow.modelData)
                                            })
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            elide: Text.ElideRight
                                        }
                                    }

                                    MiniButton {
                                        glyph: "★"
                                        enabled: layoutRow.index > 0
                                        onClicked: kbRoot.makePrimary(layoutRow.index)
                                    }
                                    MiniButton {
                                        glyph: "↑"
                                        enabled: layoutRow.index > 0
                                        onClicked: kbRoot.moveLayout(layoutRow.index, -1)
                                    }
                                    MiniButton {
                                        glyph: "↓"
                                        enabled: layoutRow.index < kbRoot.draftLayouts.length - 1
                                        onClicked: kbRoot.moveLayout(layoutRow.index, 1)
                                    }
                                    MiniButton {
                                        glyph: "󰩹"
                                        danger: true
                                        enabled: kbRoot.draftLayouts.length > 1
                                        onClicked: kbRoot.removeLayout(layoutRow.index)
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- Додавання розкладки ----------------
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        ActionButton {
                            label: kbRoot.addOpen ? I18n.t("settings.keyboardpage.close_list") : I18n.t("settings.keyboardpage.add_layout")
                            glyph: kbRoot.addOpen ? "󰅖" : "󰐕"
                            enabled: kbRoot.addOpen || kbRoot.draftLayouts.length < KbLogic.MAX_LAYOUTS
                            onClicked: {
                                if (!kbRoot.addOpen && kbRoot.draftLayouts.length >= KbLogic.MAX_LAYOUTS) {
                                    kbRoot.setError("settings.keyboardpage.max_layouts_reached", { max: KbLogic.MAX_LAYOUTS })
                                    return
                                }
                                kbRoot.addOpen = !kbRoot.addOpen
                                kbRoot.addQuery = ""
                                if (kbRoot.addOpen)
                                    Qt.callLater(function() { addSearch.forceActiveFocus() })
                            }
                        }

                        Text {
                            font.family: Theme.fontUi
                            Layout.fillWidth: true
                            text: kbRoot.draftLayouts.length >= KbLogic.MAX_LAYOUTS
                                ? I18n.t("settings.keyboardpage.maximum_number_of_xkb_layouts_reached")
                                : I18n.t("settings.keyboardpage.available_xkb_count",
                                         { count: KeyboardLayout.catalog.length })
                            color: Theme.textMuted
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 9
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        visible: kbRoot.addOpen
                        Layout.fillWidth: true
                        Layout.preferredHeight: addCol.implicitHeight + 20
                        radius: Theme.radiusSm
                        color: Theme.glassCardHover
                        border.width: 1
                        border.color: Theme.softBorder

                        ColumnLayout {
                            id: addCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 8

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 36
                                radius: Theme.radiusSm
                                color: Theme.glassCard
                                border.width: 1
                                border.color: addSearch.activeFocus ? Theme.glassBorderFocus : Theme.softBorder

                                Text {
                                    id: addSearchIcon
                                    anchors.left: parent.left
                                    anchors.leftMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰍉"
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                Text {
                                    font.family: Theme.fontUi
                                    anchors.left: addSearchIcon.right
                                    anchors.leftMargin: 8
                                    anchors.right: parent.right
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: addSearch.text.length === 0
                                    text: I18n.t("settings.keyboardpage.search_layout_or_code_for_example_cz_de_ukra")
                                    color: Theme.textMuted
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }

                                TextInput {
                                    id: addSearch
                                    anchors.left: addSearchIcon.right
                                    anchors.leftMargin: 8
                                    anchors.right: parent.right
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: parent.height
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: Theme.text
                                    selectionColor: Theme.accent
                                    selectedTextColor: Theme.textDark
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 11
                                    clip: true
                                    selectByMouse: true
                                    activeFocusOnTab: false
                                    onTextChanged: kbRoot.addQuery = addSearch.text
                                }
                            }

                            ListView {
                                id: addList
                                Layout.fillWidth: true
                                Layout.preferredHeight: Math.min(214, Math.max(0,
                                    kbRoot.availableLayouts.length * 40))
                                visible: kbRoot.availableLayouts.length > 0
                                clip: true
                                model: kbRoot.availableLayouts
                                spacing: 2
                                boundsBehavior: Flickable.StopAtBounds
                                cacheBuffer: 80

                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Rectangle {
                                    id: addRow
                                    required property var modelData
                                    required property int index

                                    width: addList.width
                                    height: 38
                                    radius: Theme.radiusSm
                                    color: addRowMouse.containsMouse ? Theme.glassCard : "transparent"

                                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 8

                                        Rectangle {
                                            Layout.preferredWidth: 32
                                            Layout.preferredHeight: 24
                                            radius: Theme.radiusSm
                                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)

                                            Text {
                                                anchors.centerIn: parent
                                                text: KbLogic.displayCode(addRow.modelData.code)
                                                color: Theme.accent
                                                font.family: Theme.fontMono
                                                font.pixelSize: 9
                                                font.bold: true
                                            }
                                        }

                                        Text {
                                            font.family: Theme.fontUi
                                            Layout.fillWidth: true
                                            text: addRow.modelData.label
                                            color: Theme.textSub
                                            font.weight: Theme.fontWeightRegular
                                            font.pixelSize: 11
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            text: addRow.modelData.code
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                        }

                                        Text {
                                            text: "󰐕"
                                            color: Theme.accent
                                            font.family: Theme.fontMono
                                            font.pixelSize: 13
                                        }
                                    }

                                    MouseArea {
                                        id: addRowMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: kbRoot.addLayout(addRow.modelData.code)
                                    }
                                }
                            }

                            Text {
                                font.family: Theme.fontUi
                                visible: kbRoot.availableLayouts.length === 0
                                Layout.fillWidth: true
                                text: kbRoot.addQuery.length > 0
                                    ? I18n.t("settings.keyboardpage.nothing_found_check_the_layout_code")
                                    : I18n.t("settings.keyboardpage.all_available_layouts_are_already_added")
                                color: Theme.textMuted
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }
            }

            // ---------------- Гаряча клавіша ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: hotkeyCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: hotkeyCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    SectionTitle {
                        text: I18n.t("settings.keyboardpage.switching_hotkey")
                        SettingsSearchAnchor { settingId: "keyboard.hotkey" }
                    }

                    Text {
                        font.family: Theme.fontUi
                        Layout.fillWidth: true
                        text: I18n.t("settings.keyboardpage.choose_a_preset_or_enter_a_custom_combinatio")
                        color: Theme.textMuted
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 8
                        rowSpacing: 8

                        Repeater {
                            model: KbLogic.PRESETS

                            delegate: Rectangle {
                                id: presetCard
                                required property var modelData
                                readonly property bool active: kbRoot.draftHotkey === modelData.key

                                Layout.fillWidth: true
                                Layout.preferredHeight: 64
                                radius: Theme.radiusSm
                                color: active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                                    : (presetMouse.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                                border.width: 1
                                border.color: active ? Theme.glassBorderFocus : Theme.softBorder

                                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 10

                                    Rectangle {
                                        Layout.preferredWidth: 16
                                        Layout.preferredHeight: 16
                                        radius: 8
                                        color: "transparent"
                                        border.width: 1
                                        border.color: presetCard.active ? Theme.accent : Theme.textMuted

                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: 8
                                            height: 8
                                            radius: 4
                                            visible: presetCard.active
                                            color: Theme.accent
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Text {
                                            font.family: Theme.fontUi
                                            Layout.fillWidth: true
                                            text: presetCard.modelData.label
                                            color: presetCard.active ? Theme.text : Theme.textSub
                                            font.pixelSize: 12
                                            font.bold: true
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            font.family: Theme.fontUi
                                            Layout.fillWidth: true
                                            text: kbRoot.presetDescription(presetCard.modelData)
                                            color: Theme.textMuted
                                            font.weight: Theme.fontWeightRegular
                                            font.pixelSize: 9
                                            elide: Text.ElideRight
                                        }
                                    }
                                }

                                MouseArea {
                                    id: presetMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: kbRoot.selectPreset(presetCard.modelData.key)
                                }
                            }
                        }
                    }

                    // Власна комбінація
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: customCol.implicitHeight + 20
                        radius: Theme.radiusSm
                        color: kbRoot.draftHotkey === "custom"
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                            : Theme.glassCard
                        border.width: 1
                        border.color: kbRoot.draftHotkey === "custom"
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.34)
                            : Theme.softBorder

                        ColumnLayout {
                            id: customCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: 16
                                    Layout.preferredHeight: 16
                                    radius: 8
                                    color: "transparent"
                                    border.width: 1
                                    border.color: kbRoot.draftHotkey === "custom" ? Theme.accent : Theme.textMuted
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 8
                                        height: 8
                                        radius: 4
                                        visible: kbRoot.draftHotkey === "custom"
                                        color: Theme.accent
                                    }
                                }

                                Text {
                                    font.family: Theme.fontUi
                                    text: I18n.t("settings.keyboardpage.custom_combination")
                                    color: kbRoot.draftHotkey === "custom" ? Theme.text : Theme.textSub
                                    font.pixelSize: 12
                                    font.bold: true
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    font.family: Theme.fontUi
                                    visible: kbRoot.draftHotkey === "custom" && !kbRoot.recording
                                    text: I18n.t("settings.keyboardpage.change")
                                    color: Theme.accent
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }

                            Text {
                                font.family: Theme.fontUi
                                Layout.fillWidth: true
                                text: I18n.t("settings.keyboardpage.hold_the_modifier_s_and_press_a_key_combinat")
                                color: Theme.textMuted
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 9
                                wrapMode: Text.WordWrap
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    id: recorder
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 42
                                    radius: Theme.radiusSm
                                    color: Theme.glassCard
                                    border.width: 1
                                    border.color: kbRoot.recording ? Theme.accent : Theme.softBorder
                                    focus: kbRoot.recording
                                    activeFocusOnTab: false

                                    Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                                    Keys.onPressed: function(event) {
                                        kbRoot.onRecorderPressed(event)
                                    }
                                    onActiveFocusChanged: {
                                        if (!activeFocus && kbRoot.recording) {
                                            kbRoot.recording = false
                                            kbRoot.recordingMods = ""
                                        }
                                    }

                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 12
                                        anchors.right: parent.right
                                        anchors.rightMargin: 12
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: kbRoot.recording
                                            ? (kbRoot.recordingHint.length > 0
                                                ? kbRoot.recordingHint : I18n.t("settings.keyboardpage.press_a_combination"))
                                            : (kbRoot.resolvedHotkey.ok && kbRoot.draftHotkey === "custom"
                                                ? kbRoot.resolvedHotkey.display
                                                : I18n.t("settings.keyboardpage.click_to_record_a_combination"))
                                        color: kbRoot.recording ? Theme.accent
                                            : (kbRoot.resolvedHotkey.ok && kbRoot.draftHotkey === "custom"
                                                ? Theme.text : Theme.textMuted)
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                        font.bold: kbRoot.recording
                                        elide: Text.ElideRight
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!kbRoot.recording)
                                                kbRoot.startRecording()
                                            else
                                                recorder.forceActiveFocus()
                                        }
                                    }
                                }

                                ActionButton {
                                    label: kbRoot.recording ? I18n.t("wifimenu.cancel") : I18n.t("settings.keyboardpage.record")
                                    glyph: kbRoot.recording ? "󰅖" : "󰌌"
                                    danger: kbRoot.recording
                                    onClicked: {
                                        if (kbRoot.recording)
                                            kbRoot.stopRecording()
                                        else
                                            kbRoot.startRecording()
                                    }
                                }

                                MiniButton {
                                    glyph: "󰩹"
                                    danger: true
                                    enabled: kbRoot.draftHotkey === "custom" && kbRoot.draftCustomShortcut !== "" && !kbRoot.recording
                                    onClicked: kbRoot.clearCustomShortcut()
                                }
                            }

                            Text {
                                font.family: Theme.fontUi
                                visible: kbRoot.recordError !== ""
                                Layout.fillWidth: true
                                text: kbRoot.recordError
                                color: Theme.accentRed
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    // Обрана комбінація окремо
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: summaryCol.implicitHeight + 20
                        radius: Theme.radiusSm
                        color: Theme.glassCardHover
                        border.width: 1
                        border.color: Theme.softBorder

                        ColumnLayout {
                            id: summaryCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 5

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                SectionTitle { text: I18n.t("settings.keyboardpage.selected_shortcut") }
                                Item { Layout.fillWidth: true }

                                Rectangle {
                                    visible: kbRoot.resolvedHotkey.ok
                                    implicitWidth: methodLabel.implicitWidth + 14
                                    implicitHeight: 19
                                    radius: 9
                                    color: kbRoot.resolvedHotkey.method === "xkb"
                                        ? Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.16)
                                        : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)

                                    Text {
                                        id: methodLabel
                                        anchors.centerIn: parent
                                        text: kbRoot.resolvedHotkey.method === "xkb" ? "XKB" : I18n.t("settings.keyboardpage.hyprland_bind")
                                        color: kbRoot.resolvedHotkey.method === "xkb"
                                            ? Theme.accentSecondary : Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 8
                                        font.bold: true
                                    }
                                }
                            }

                            Text {
                                text: kbRoot.resolvedHotkey.ok
                                    ? kbRoot.resolvedHotkey.display
                                    : (kbRoot.draftHotkey === "custom" ? I18n.t("settings.keyboardpage.combination_not_set") : "—")
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 16
                                font.bold: true
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: kbRoot.resolvedHotkey.ok
                                text: kbRoot.resolvedHotkey.method === "xkb"
                                    ? I18n.t("settings.keyboardpage.xkb_option_value",
                                             { option: kbRoot.resolvedHotkey.xkbOption })
                                    : I18n.t("settings.keyboardpage.dynamic_bind_value",
                                             { bind: kbRoot.resolvedHotkey.bindCombo })
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                font.family: Theme.fontUi
                                Layout.fillWidth: true
                                text: {
                                    if (!kbRoot.resolvedHotkey.ok)
                                        return kbRoot.resolvedHotkey.error
                                    if (!KeyboardLayout.bindsLoaded)
                                        return I18n.t("settings.keyboardpage.checking_for_conflicts_with_hyprland_binds")
                                    if (kbRoot.conflictMessage !== "")
                                        return kbRoot.conflictMessage
                                    return I18n.t("settings.keyboardpage.no_conflicts_with_hyprland_binds_found")
                                }
                                color: {
                                    if (!kbRoot.resolvedHotkey.ok || kbRoot.conflictMessage !== "")
                                        return Theme.accentRed
                                    if (!KeyboardLayout.bindsLoaded)
                                        return Theme.textMuted
                                    return Theme.accentGreen
                                }
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }
            }

            // ---------------- Індикатор ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: indicatorCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: indicatorCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    SectionTitle {
                        text: I18n.t("settings.keyboardpage.language_indicator")
                        SettingsSearchAnchor { settingId: "keyboard.indicator" }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                font.family: Theme.fontUi
                                text: I18n.t("settings.keyboardpage.show_indicator")
                                color: Theme.text
                                font.pixelSize: 12
                                font.bold: true
                            }
                            Text {
                                font.family: Theme.fontUi
                                Layout.fillWidth: true
                                text: I18n.t("settings.keyboardpage.displays_the_current_layout_en_ua_ru_on_the")
                                color: Theme.textMuted
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }

                        // Живий передпросмотр індикатора
                        Rectangle {
                            implicitWidth: previewRow.implicitWidth + 20
                            implicitHeight: 30
                            radius: 15
                            opacity: kbRoot.draftIndicatorEnabled ? 1 : 0.35
                            color: Theme.glassCardHover
                            border.width: 1
                            border.color: Theme.softBorder

                            Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

                            Row {
                                id: previewRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰌌"
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: KeyboardLayout.activeDisplay
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                            }
                        }

                        SolarSwitch {
                            checked: kbRoot.draftIndicatorEnabled
                            onToggled: {
                                kbRoot.draftIndicatorEnabled = !kbRoot.draftIndicatorEnabled
                                kbRoot.markDirty()
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.softBorder
                        opacity: 0.6
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                font.family: Theme.fontUi
                                text: I18n.t("settings.keyboardpage.panel_placement")
                                color: Theme.text
                                font.pixelSize: 12
                                font.bold: true
                            }
                            Text {
                                font.family: Theme.fontUi
                                Layout.fillWidth: true
                                text: kbRoot.draftPanelVisible
                                    ? I18n.t("settings.keyboardpage.the_language_layout_module_is_enabled_in_pan")
                                    : I18n.t("settings.keyboardpage.the_module_is_disabled_and_available_in_the")
                                color: Theme.textMuted
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }

                        ActionButton {
                            label: kbRoot.draftPanelVisible ? I18n.t("settings.keyboardpage.remove_from_panel") : I18n.t("settings.keyboardpage.add_to_panel")
                            glyph: kbRoot.draftPanelVisible ? "󰅖" : "󰐕"
                            onClicked: {
                                kbRoot.draftPanelVisible = !kbRoot.draftPanelVisible
                                kbRoot.markDirty()
                            }
                        }
                    }

                    Text {
                        font.family: Theme.fontUi
                        Layout.fillWidth: true
                        text: I18n.t("settings.keyboardpage.the_module_is_also_available_in_settings_pan")
                        color: Theme.textMuted
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // ---------------- Застосування ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: actionCol.implicitHeight + 24
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: (kbRoot.errorText !== "" || kbRoot.validationMessage !== "") && kbRoot.dirty
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.42)
                    : (kbRoot.statusText !== "" ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.36)
                                              : Theme.softBorder)

                Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                ColumnLayout {
                    id: actionCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            Text {
                                font.family: Theme.fontUi
                                text: {
                                    if (KeyboardLayout.applyBusy)
                                        return I18n.t("wallpaperservice.applying")
                                    if (kbRoot.errorText !== "")
                                        return I18n.t("settings.keyboardpage.error")
                                    if (kbRoot.statusText !== "" && !kbRoot.dirty)
                                        return I18n.t("settings.keyboardpage.done")
                                    if (kbRoot.validationMessage !== "" && kbRoot.dirty)
                                        return I18n.t("settings.keyboardpage.fix_required")
                                    if (kbRoot.dirty)
                                        return I18n.t("settings.keyboardpage.unsaved_changes")
                                    return I18n.t("settings.keyboardpage.settings_saved")
                                }
                                color: {
                                    if (kbRoot.errorText !== "" || (kbRoot.dirty && kbRoot.validationMessage !== ""))
                                        return Theme.accentRed
                                    if (kbRoot.statusText !== "" && !kbRoot.dirty)
                                        return Theme.accentGreen
                                    if (KeyboardLayout.applyBusy)
                                        return Theme.accent
                                    return Theme.textSub
                                }
                                font.pixelSize: 12
                                font.bold: true
                            }

                            Text {
                                font.family: Theme.fontUi
                                Layout.fillWidth: true
                                text: {
                                    if (kbRoot.errorText !== "")
                                        return kbRoot.errorText
                                    if (KeyboardLayout.applyBusy)
                                        return KeyboardLayout.applyStage.length > 0
                                            ? KeyboardLayout.applyStage : I18n.t("settings.keyboardpage.applying")
                                    if (kbRoot.dirty && kbRoot.validationMessage !== "")
                                        return kbRoot.validationMessage
                                    if (kbRoot.statusText !== "")
                                        return kbRoot.statusText
                                    return I18n.t("settings.keyboardpage.changes_are_applied_to_hyprland_with_one_cli")
                                }
                                color: Theme.textMuted
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }

                        ActionButton {
                            label: I18n.t("settings.appearancepage.reset")
                            glyph: "󰑓"
                            enabled: kbRoot.dirty && !KeyboardLayout.applyBusy
                            onClicked: kbRoot.resetDraft()
                        }

                        ActionButton {
                            label: I18n.t("settings.colorpickerpopup.apply")
                            glyph: "󰄬"
                            primary: true
                            enabled: kbRoot.canApply
                            onClicked: kbRoot.applyDraft()
                        }
                    }
                }
            }

            Item { Layout.preferredHeight: 8 }
        }
    }
}
