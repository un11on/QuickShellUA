import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import ".."

// NotesTab — clean, fast plain-text notebook.
// Debounced autosave goes through NotesService; no formatting, previews or
// template drawers — only a TextArea plus Copy / Clear actions.
Item {
    id: tab

    property bool _syncing: false
    property bool copied: false

    Timer {
        id: copyResetTimer
        interval: 1400
        repeat: false
        onTriggered: tab.copied = false
    }

    function _syncEditor() {
        tab._syncing = true
        var cur = editor.cursorPosition
        editor.text = NotesService.activeContent
        editor.cursorPosition = Math.min(cur, editor.text.length)
        tab._syncing = false
    }

    function clearEditor() {
        if (editor.text.length === 0)
            return
        editor.text = ""
        NotesService.updateContent("")
        editor.forceActiveFocus()
    }

    function copyEditor() {
        if (editor.text.length === 0)
            return
        Quickshell.clipboardText = editor.text
        tab.copied = true
        copyResetTimer.restart()
    }

    Component.onCompleted: _syncEditor()
    Component.onDestruction: {
        if (VoiceDictationService.recording)
            VoiceDictationService.cancel()
        NotesService.flushSave()
    }

    function insertDictatedText(spoken) {
        var clean = String(spoken || "").trim()
        if (!clean) return
        var pos = editor.cursorPosition
        var cur = editor.text || ""
        if (pos < 0 || pos > cur.length)
            pos = cur.length
        var before = cur.slice(0, pos)
        var after = cur.slice(pos)
        var prefix = (before.length > 0 && !/[\s\n]$/.test(before)) ? " " : ""
        var suffix = (after.length > 0 && !/^[\s\n]/.test(after)) ? " " : ""
        var nextText = before + prefix + clean + suffix + after
        tab._syncing = true
        editor.text = nextText
        editor.cursorPosition = (before + prefix + clean).length
        tab._syncing = false
        NotesService.updateContent(nextText)
        editor.forceActiveFocus()
    }

    Connections {
        target: VoiceDictationService
        function onTranscriptReady(text, target) {
            if (target === "notes")
                tab.insertDictatedText(text)
        }
    }

    Connections {
        target: NotesService
        function onActiveIdChanged() { tab._syncEditor() }
        function onActiveContentChanged() {
            if (editor.text !== NotesService.activeContent)
                tab._syncEditor()
        }
    }

    component ToolBtn: Rectangle {
        id: tb
        property string icon: ""
        property string label: ""
        signal clicked()

        implicitWidth: tbRow.implicitWidth + 18
        implicitHeight: 28
        radius: Theme.radiusSm
        color: tbMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
        border.color: tbMa.containsMouse ? Theme.accent : Theme.softBorder
        border.width: 1

        RowLayout {
            id: tbRow
            anchors.centerIn: parent
            spacing: 5
            Text {
                text: tb.icon
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 12
            }
            Text {
                text: tb.label
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 10
                font.bold: true
            }
        }

        MouseArea {
            id: tbMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tb.clicked()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 5

            Text {
                text: NotesService.saving
                    ? I18n.t("sidepanel.notes.saving")
                    : I18n.t("sidepanel.notes.saved")
                color: NotesService.saving ? Theme.accent : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: 10
            }

            Item { Layout.fillWidth: true }

            // Кнопка локального голосового вводу (whisper-cli)
            Rectangle {
                id: micBtn
                implicitWidth: micRow.implicitWidth + 16
                implicitHeight: 28
                radius: Theme.radiusSm
                color: VoiceDictationService.recording
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                    : (VoiceDictationService.transcribing
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                        : (micMa.containsMouse ? Theme.glassCardHover : Theme.glassCard))
                border.color: VoiceDictationService.recording
                    ? Theme.accentRed
                    : (VoiceDictationService.transcribing || micMa.containsMouse ? Theme.accent : Theme.softBorder)
                border.width: 1

                RowLayout {
                    id: micRow
                    anchors.centerIn: parent
                    spacing: 5

                    Rectangle {
                        visible: VoiceDictationService.recording
                        width: 6; height: 6; radius: 3
                        color: Theme.accentRed
                    }

                    Text {
                        visible: !VoiceDictationService.recording
                        text: "󰍬"
                        color: VoiceDictationService.transcribing ? Theme.accent : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }

                    Text {
                        text: VoiceDictationService.recording
                            ? VoiceDictationService.elapsedFormatted
                            : (VoiceDictationService.transcribing
                                ? I18n.t("voice.transcribing")
                                : I18n.t("voice.dictate"))
                        color: VoiceDictationService.recording ? Theme.accentRed : Theme.text
                        font.family: VoiceDictationService.recording ? Theme.fontMono : Theme.fontUi
                        font.pixelSize: 10
                        font.bold: true
                    }
                }

                MouseArea {
                    id: micMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: VoiceDictationService.toggle("notes")
                }
            }

            ToolBtn {
                icon: "󰆏"
                label: tab.copied
                    ? I18n.t("sidepanel.notes.copied")
                    : I18n.t("sidepanel.notes.copy")
                onClicked: tab.copyEditor()
            }

            ToolBtn {
                icon: "󰃢"
                label: I18n.t("sidepanel.notes.clear")
                onClicked: tab.clearEditor()
            }
        }

        // Компактна підказка, якщо whisper-cli або модель не встановлені (+ кнопка «Встановити»)
        Rectangle {
            visible: VoiceDictationService.statusHint !== "" || VoiceDictationService.installing
            Layout.fillWidth: true
            implicitHeight: voiceHintRow.implicitHeight + 12
            radius: Theme.radiusSm
            color: Theme.glassCard
            border.color: VoiceDictationService.installing ? Theme.accent : Theme.accentYellow
            border.width: Theme.hairline

            RowLayout {
                id: voiceHintRow
                anchors.fill: parent
                anchors.margins: 6
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: VoiceDictationService.installing
                        ? I18n.t("voice.installing_progress", { percent: VoiceDictationService.installProgress })
                        : VoiceDictationService.statusHint
                    color: VoiceDictationService.installing ? Theme.text : Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    renderType: Theme.textRenderType
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    visible: VoiceDictationService.needsInstall || VoiceDictationService.installing
                    implicitWidth: instTxt.implicitWidth + 14
                    implicitHeight: 24
                    radius: 6
                    color: VoiceDictationService.installing
                        ? Theme.bgSurface
                        : (instMa.containsMouse
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18))
                    border.width: Theme.hairline
                    border.color: VoiceDictationService.installing ? Theme.softBorder : Theme.accent
                    opacity: VoiceDictationService.installing ? 0.7 : 1.0

                    Text {
                        id: instTxt
                        anchors.centerIn: parent
                        text: VoiceDictationService.installing
                            ? (VoiceDictationService.installProgress + "%")
                            : I18n.t("voice.install_button")
                        color: VoiceDictationService.installing ? Theme.textMuted : Theme.accent
                        font.family: VoiceDictationService.installing ? Theme.fontMono : Theme.fontUi
                        font.pixelSize: 10
                        font.bold: true
                        renderType: Theme.textRenderType
                    }

                    MouseArea {
                        id: instMa
                        anchors.fill: parent
                        enabled: !VoiceDictationService.installing
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: VoiceDictationService.installWhisper()
                    }
                }

                Text {
                    visible: !VoiceDictationService.installing
                    text: "✕"
                    color: Theme.textMuted
                    font.pixelSize: 10
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: VoiceDictationService.dismissHint()
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMd
            color: Theme.glassCard
            border.color: editor.activeFocus ? Theme.accent : Theme.softBorder
            border.width: 1
            clip: true

            ScrollView {
                id: editorScroll
                anchors.fill: parent
                anchors.margins: 2
                clip: true
                ScrollBar.vertical.policy: ScrollBar.AsNeeded
                ScrollBar.vertical.width: 4

                TextArea {
                    id: editor
                    width: editorScroll.availableWidth
                    padding: 9
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    color: Theme.text
                    placeholderTextColor: Theme.textMuted
                    selectionColor: Theme.accent
                    selectedTextColor: Theme.textDark
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                    selectByMouse: true
                    background: null
                    placeholderText: I18n.t("sidepanel.notes.editor_placeholder")
                    onTextChanged: {
                        if (tab._syncing)
                            return
                        NotesService.updateContent(text)
                    }
                }
            }
        }
    }
}
