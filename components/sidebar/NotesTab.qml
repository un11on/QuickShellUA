import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."

// ============================================================================
// NotesTab — вкладка «Нотатки» у стилі міні-Word із 2-рядною стрічкою
// форматування (Ribbon), перемикачем «Редактор | Перегляд» та кнопкою ←
// для висувної панелі шаблонів MarkdownTemplatesDrawer.
// ============================================================================
Item {
    id: tab

    property bool templatesOpen: false
    signal toggleTemplatesRequested()

    property bool showList: false
    property bool showStyleMenu: false
    property bool previewMode: false
    property bool confirmDelete: false
    property string toastText: ""
    property bool _syncingFromService: false

    Timer {
        id: confirmResetTimer
        interval: 3500
        repeat: false
        onTriggered: tab.confirmDelete = false
    }

    Timer {
        id: toastTimer
        interval: 2000
        repeat: false
        onTriggered: tab.toastText = ""
    }

    function showToast(msg) {
        tab.toastText = msg
        toastTimer.restart()
    }

    Component.onDestruction: NotesService.flushSave()

    Connections {
        target: NotesService
        function onActiveIdChanged() { tab._syncEditor() }
        function onActiveContentChanged() {
            if (editor.text !== NotesService.activeContent)
                tab._syncEditor()
        }
    }

    function _syncEditor() {
        tab._syncingFromService = true
        var cur = editor.cursorPosition
        titleInput.text = NotesService.activeTitle
        editor.text = NotesService.activeContent
        editor.cursorPosition = Math.min(cur, editor.text.length)
        tab._syncingFromService = false
    }

    Component.onCompleted: _syncEditor()

    // ---------------- Public API for MarkdownTemplatesDrawer ----------------
    function insertSnippetAtCursor(snippet) {
        if (tab.previewMode)
            tab.previewMode = false
        var full = editor.text
        var pos = editor.cursorPosition
        var before = full.slice(0, pos)
        var after = full.slice(pos)
        var needLead = before.length > 0 && before.charAt(before.length - 1) !== "\n" ? "\n\n" : ""
        var needTrail = after.length > 0 && after.charAt(0) !== "\n" ? "\n\n" : "\n"
        var ins = needLead + String(snippet || "") + needTrail
        var next = before + ins + after
        editor.text = next
        NotesService.updateContent(next)
        editor.forceActiveFocus()
        editor.cursorPosition = pos + ins.length
        tab.showToast(I18n.t("sidepanel.notes.tpl_inserted"))
    }

    function applyDocumentTemplate(docTitle, body, asNewNote) {
        if (tab.previewMode)
            tab.previewMode = false
        if (asNewNote) {
            NotesService.createNote()
            NotesService.updateTitle(docTitle)
            titleInput.text = docTitle
            editor.text = body
            NotesService.updateContent(body)
            editor.forceActiveFocus()
            editor.cursorPosition = 0
            tab.showToast(I18n.t("sidepanel.notes.tpl_inserted"))
            return
        }
        var curText = editor.text.trim()
        var isDefaultTitle = titleInput.text.trim() === ""
            || titleInput.text === I18n.t("sidepanel.notes.untitled")
        if (curText === "") {
            if (isDefaultTitle) {
                titleInput.text = docTitle
                NotesService.updateTitle(docTitle)
            }
            editor.text = body
            NotesService.updateContent(body)
            editor.forceActiveFocus()
            editor.cursorPosition = 0
            tab.showToast(I18n.t("sidepanel.notes.tpl_inserted"))
        } else {
            tab.insertSnippetAtCursor(body)
        }
    }

    // ---------------- Formatting helpers (selectionStart / selectionEnd) ----------------
    function wrapSelection(prefix, suffix, placeholder) {
        if (tab.previewMode)
            tab.previewMode = false
        var full = editor.text
        var s = Math.min(editor.selectionStart, editor.selectionEnd)
        var e = Math.max(editor.selectionStart, editor.selectionEnd)
        var sel = s < e ? full.slice(s, e) : (placeholder || I18n.t("sidepanel.notes.sample_text"))
        var rep = prefix + sel + suffix
        var next = full.slice(0, s) + rep + full.slice(e)
        editor.text = next
        NotesService.updateContent(next)
        editor.forceActiveFocus()
        editor.select(s + prefix.length, s + prefix.length + sel.length)
    }

    function applyBlockStyle(prefix) {
        if (tab.previewMode)
            tab.previewMode = false
        var full = editor.text
        var s = Math.min(editor.selectionStart, editor.selectionEnd)
        var e = Math.max(editor.selectionStart, editor.selectionEnd)
        var lineStart = full.lastIndexOf("\n", Math.max(0, s - 1)) + 1
        var lineEndIdx = full.indexOf("\n", e)
        var lineEnd = lineEndIdx < 0 ? full.length : lineEndIdx
        var line = full.slice(lineStart, lineEnd)
        // Strip existing heading/quote prefix cleanly
        var clean = line.replace(/^(#{1,3}\s+|>\s+)/, "")
        var rep = prefix + clean
        var next = full.slice(0, lineStart) + rep + full.slice(lineEnd)
        editor.text = next
        NotesService.updateContent(next)
        editor.forceActiveFocus()
        editor.cursorPosition = lineStart + rep.length
    }

    function prefixLines(prefix, numbered) {
        if (tab.previewMode)
            tab.previewMode = false
        var full = editor.text
        var s = Math.min(editor.selectionStart, editor.selectionEnd)
        var e = Math.max(editor.selectionStart, editor.selectionEnd)
        var lineStart = full.lastIndexOf("\n", Math.max(0, s - 1)) + 1
        var lineEndIdx = full.indexOf("\n", e)
        var lineEnd = lineEndIdx < 0 ? full.length : lineEndIdx
        var block = full.slice(lineStart, lineEnd)
        var lines = block.split("\n")
        for (var i = 0; i < lines.length; ++i) {
            var p = numbered ? ((i + 1) + ". ") : prefix
            if (lines[i].indexOf(p) === 0)
                lines[i] = lines[i].slice(p.length)
            else
                lines[i] = p + lines[i]
        }
        var rep = lines.join("\n")
        var next = full.slice(0, lineStart) + rep + full.slice(lineEnd)
        editor.text = next
        NotesService.updateContent(next)
        editor.forceActiveFocus()
        editor.cursorPosition = lineStart + rep.length
    }

    function insertCode() {
        var s = Math.min(editor.selectionStart, editor.selectionEnd)
        var e = Math.max(editor.selectionStart, editor.selectionEnd)
        var sel = editor.text.slice(s, e)
        if (sel.indexOf("\n") >= 0 || sel.length === 0)
            wrapSelection("\n```\n", "\n```\n", "code")
        else
            wrapSelection("`", "`", "code")
    }

    function insertQuickTable() {
        tab.insertSnippetAtCursor(I18n.t("sidepanel.notes.quick_table_body"))
    }

    function insertLink() {
        wrapSelection("[", "](https://)", I18n.t("sidepanel.notes.link_label"))
    }

    function insertDivider() {
        tab.insertSnippetAtCursor("---")
    }

    function formatTimeAgo(ts) {
        var n = Number(ts || 0)
        if (n <= 0) return ""
        var d = new Date(n)
        var now = new Date()
        if (d.toDateString() === now.toDateString())
            return Qt.formatTime(d, "HH:mm")
        return Qt.formatDateTime(d, "dd.MM HH:mm")
    }

    // Parse activeContent into structured preview blocks
    readonly property var previewBlocks: {
        if (!tab.previewMode)
            return []
        var lines = NotesService.activeContent.split("\n")
        var out = []
        var mdBuf = []
        function flushMd() {
            if (mdBuf.length > 0) {
                var joined = mdBuf.join("\n").trim()
                if (joined !== "")
                    out.push({ kind: "md", text: joined, checked: false, lineIdx: -1, lang: "" })
                mdBuf = []
            }
        }
        var i = 0
        while (i < lines.length) {
            var line = lines[i]
            var fence = /^```(.*)$/.exec(line.trim())
            if (fence) {
                flushMd()
                var lang = String(fence[1] || "").trim()
                var codeLines = []
                i++
                while (i < lines.length && !/^```/.test(lines[i].trim())) {
                    codeLines.push(lines[i])
                    i++
                }
                out.push({ kind: "code", text: codeLines.join("\n"), checked: false, lineIdx: -1, lang: lang })
                i++
                continue
            }
            var task = /^(\s*)[-*]\s+\[([ xX])\]\s*(.*)$/.exec(line)
            if (task) {
                flushMd()
                out.push({
                    kind: "task",
                    text: String(task[3] || ""),
                    checked: task[2].toLowerCase() === "x",
                    lineIdx: i,
                    lang: ""
                })
                i++
                continue
            }
            if (/^\s*(---+|\*\*\*+)\s*$/.test(line)) {
                flushMd()
                out.push({ kind: "hr", text: "", checked: false, lineIdx: -1, lang: "" })
                i++
                continue
            }
            if (/^\s*>\s?/.test(line)) {
                flushMd()
                var qLines = []
                while (i < lines.length && /^\s*>\s?/.test(lines[i])) {
                    qLines.push(lines[i].replace(/^\s*>\s?/, ""))
                    i++
                }
                out.push({ kind: "quote", text: qLines.join("\n"), checked: false, lineIdx: -1, lang: "" })
                continue
            }
            mdBuf.push(line)
            i++
        }
        flushMd()
        return out
    }

    readonly property var filteredNotes: {
        var all = NotesService.notes || []
        var q = searchInput.text.trim().toLowerCase()
        if (q === "") return all
        var res = []
        for (var i = 0; i < all.length; ++i) {
            if (String(all[i].title || "").toLowerCase().indexOf(q) >= 0)
                res.push(all[i])
        }
        return res
    }

    property bool _exportInFlight: false

    component RibbonBtn: Rectangle {
        id: rb
        property string label: ""
        property string icon: ""
        property bool active: false
        property bool enabledBtn: true
        property bool boldLabel: false
        property bool italicLabel: false
        property bool underlineLabel: false
        property bool strikeLabel: false
        property string tip: ""
        property color tint: Theme.accent
        signal clicked()

        implicitHeight: 28
        implicitWidth: (rb.label !== "" && rb.icon !== "")
            ? (rbRow.implicitWidth + 14)
            : Math.max(28, rbRow.implicitWidth + 10)
        radius: Theme.radiusSm
        opacity: rb.enabledBtn ? 1.0 : 0.38
        color: rb.active
            ? Qt.rgba(rb.tint.r, rb.tint.g, rb.tint.b, 0.22)
            : (rbMa.containsMouse && rb.enabledBtn ? Theme.glassCardHover : "transparent")
        border.color: rb.active ? rb.tint : (rbMa.containsMouse && rb.enabledBtn ? Theme.softBorder : "transparent")
        border.width: 1

        Row {
            id: rbRow
            anchors.centerIn: parent
            spacing: 4
            Text {
                visible: rb.icon !== ""
                text: rb.icon
                color: rb.active ? rb.tint : Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 13
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                visible: rb.label !== ""
                text: rb.label
                color: rb.active ? Theme.text : Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.bold: rb.boldLabel || rb.active
                font.italic: rb.italicLabel
                font.underline: rb.underlineLabel
                font.strikeout: rb.strikeLabel
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        MouseArea {
            id: rbMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: rb.enabledBtn
            cursorShape: rb.enabledBtn ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: rb.clicked()
        }

        ToolTip.visible: rbMa.containsMouse && rb.tip !== ""
        ToolTip.delay: 420
        ToolTip.text: rb.tip
    }

    component RibbonSep: Rectangle {
        implicitWidth: 1
        implicitHeight: 18
        color: Theme.softBorder
        Layout.alignment: Qt.AlignVCenter
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // ================================================================
        // 1. Compact File Management Row
        // ================================================================
        RowLayout {
            Layout.fillWidth: true
            spacing: 5

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: Theme.radiusSm
                color: listMa.containsMouse || tab.showList ? Theme.glassCardHover : Theme.glassCard
                border.color: tab.showList ? Theme.accent : Theme.softBorder
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    spacing: 6

                    Text {
                        text: NotesService.isPinned(NotesService.activeId) ? "󰐃" : "󰈙"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                    }
                    Text {
                        Layout.fillWidth: true
                        text: {
                            var t = String(NotesService.activeTitle || "").trim()
                            return (t !== "" ? t : I18n.t("sidepanel.notes.new_note"))
                                + (NotesService.notes.length > 1 ? (" · " + NotesService.notes.length) : "")
                        }
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.bold: true
                        elide: Text.ElideRight
                    }
                    Text {
                        text: tab.showList ? "▴" : "▾"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                    }
                }

                MouseArea {
                    id: listMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: tab.showList = !tab.showList
                }
            }

            RibbonBtn {
                icon: "+"
                tip: I18n.t("sidepanel.notes.new_note")
                onClicked: {
                    tab.showList = false
                    tab.previewMode = false
                    NotesService.createNote()
                    titleInput.forceActiveFocus()
                    titleInput.selectAll()
                }
            }
            RibbonBtn {
                icon: "󰐃"
                active: NotesService.isPinned(NotesService.activeId)
                tip: I18n.t("sidepanel.notes.pin_note")
                onClicked: NotesService.togglePin(NotesService.activeId)
            }
            RibbonBtn {
                icon: "󰆴"
                label: tab.confirmDelete ? "!" : ""
                active: tab.confirmDelete
                tint: Theme.accentRed
                tip: tab.confirmDelete ? I18n.t("sidepanel.notes.confirm_delete") : I18n.t("sidepanel.notes.delete_note")
                onClicked: {
                    if (tab.confirmDelete) {
                        tab.confirmDelete = false
                        confirmResetTimer.stop()
                        NotesService.deleteNote(NotesService.activeId)
                    } else {
                        tab.confirmDelete = true
                        confirmResetTimer.restart()
                    }
                }
            }
        }

        // Expandable Notes List Drawer
        Rectangle {
            visible: tab.showList
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(210, notesListView.contentHeight + 52)
            radius: Theme.radiusMd
            color: Theme.glassPopup
            border.color: Theme.glassBorder
            border.width: 1
            clip: true

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.radiusSm
                    color: Theme.glassCard
                    border.color: searchInput.activeFocus ? Theme.borderFocus : Theme.softBorder
                    border.width: 1

                    TextInput {
                        id: searchInput
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.textDark
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        clip: true
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        visible: searchInput.text.length === 0 && !searchInput.activeFocus
                        text: I18n.t("sidepanel.notes.search_placeholder")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                    }
                }

                ListView {
                    id: notesListView
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 2
                    model: tab.filteredNotes
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

                    delegate: Rectangle {
                        id: nrow
                        required property var modelData
                        readonly property bool current: modelData.id === NotesService.activeId
                        width: notesListView.width
                        height: 30
                        radius: Theme.radiusSm
                        color: current
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                            : (nrowMa.containsMouse ? Theme.glassCardHover : "transparent")
                        border.color: current ? Theme.accent : "transparent"
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 6

                            Text {
                                visible: nrow.modelData.pinned === true
                                text: "󰐃"
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                            Text {
                                Layout.fillWidth: true
                                text: String(nrow.modelData.title || I18n.t("sidepanel.notes.new_note"))
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.bold: nrow.current
                                elide: Text.ElideRight
                            }
                            Text {
                                text: tab.formatTimeAgo(nrow.modelData.updatedAt)
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                        }

                        MouseArea {
                            id: nrowMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                NotesService.selectNote(nrow.modelData.id)
                                tab.showList = false
                            }
                        }
                    }
                }
            }
        }

        // ================================================================
        // 2. Document Title Row: [← Templates]  [Title Input]  [Edit | Preview]
        // ================================================================
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            // Left-docked Templates Drawer Toggle Button (← / →)
            Rectangle {
                implicitWidth: 34
                implicitHeight: 34
                radius: Theme.radiusSm
                color: tab.templatesOpen
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                    : (tplBtnMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                border.color: tab.templatesOpen ? Theme.accent : Theme.softBorder
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "←"
                    color: tab.templatesOpen ? Theme.accent : Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 15
                    font.bold: true
                    rotation: tab.templatesOpen ? 180 : 0
                    Behavior on rotation {
                        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                    }
                }

                MouseArea {
                    id: tplBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: tab.toggleTemplatesRequested()
                }

                ToolTip.visible: tplBtnMa.containsMouse
                ToolTip.delay: 400
                ToolTip.text: I18n.t("sidepanel.notes.templates_tooltip")
            }

            // Clean Document Title Input
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 34
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.color: titleInput.activeFocus ? Theme.borderFocus : Theme.softBorder
                border.width: 1

                TextInput {
                    id: titleInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    selectionColor: Theme.accent
                    selectedTextColor: Theme.textDark
                    font.family: Theme.fontUi
                    font.pixelSize: 14
                    font.bold: true
                    clip: true
                    selectByMouse: true
                    onTextEdited: {
                        if (!tab._syncingFromService)
                            NotesService.updateTitle(text)
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    visible: titleInput.text.length === 0 && !titleInput.activeFocus
                    text: I18n.t("sidepanel.notes.doc_title_placeholder")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 13
                }
            }

            // Segmented Mode Switch: Edit | Preview
            Rectangle {
                implicitHeight: 34
                implicitWidth: segRow.implicitWidth + 6
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                Row {
                    id: segRow
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        model: [
                            { preview: false, label: I18n.t("sidepanel.notes.mode_edit") },
                            { preview: true,  label: I18n.t("sidepanel.notes.mode_preview") }
                        ]
                        delegate: Rectangle {
                            id: segBtn
                            required property var modelData
                            readonly property bool active: tab.previewMode === modelData.preview
                            height: 28
                            width: segLbl.implicitWidth + 14
                            radius: 6
                            color: active
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                                : (segMa.containsMouse ? Theme.glassCardHover : "transparent")
                            border.color: active ? Theme.accent : "transparent"
                            border.width: 1

                            Text {
                                id: segLbl
                                anchors.centerIn: parent
                                text: segBtn.modelData.label
                                color: segBtn.active ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.bold: segBtn.active
                            }

                            MouseArea {
                                id: segMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: tab.previewMode = segBtn.modelData.preview
                            }
                        }
                    }
                }
            }
        }

        // ================================================================
        // 3. Word-Style Ribbon (2 Clean Grouped Rows inside a Themed Card)
        // ================================================================
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: ribbonCol.implicitHeight + 12
            radius: Theme.radiusMd
            color: Theme.glassCard
            border.color: Theme.softBorder
            border.width: 1

            ColumnLayout {
                id: ribbonCol
                x: 6; y: 6
                width: parent.width - 12
                spacing: 5

                // ---- Row 1: Style Dropdown | Font Size (- 14 +) | B I U S ----
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    // Style dropdown button
                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: styleRow.implicitWidth + 14
                        radius: Theme.radiusSm
                        color: tab.showStyleMenu
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                            : (styleMa.containsMouse ? Theme.glassCardHover : Theme.glassPopup)
                        border.color: tab.showStyleMenu ? Theme.accent : Theme.softBorder
                        border.width: 1

                        Row {
                            id: styleRow
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                text: I18n.t("sidepanel.notes.style_normal")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Text {
                                text: "▾"
                                color: Theme.textMuted
                                font.pixelSize: 10
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                        MouseArea {
                            id: styleMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: tab.showStyleMenu = !tab.showStyleMenu
                        }
                    }

                    // Font size stepper (- 13 +)
                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: szRow.implicitWidth + 6
                        radius: Theme.radiusSm
                        color: Theme.glassPopup
                        border.color: Theme.softBorder
                        border.width: 1

                        Row {
                            id: szRow
                            anchors.centerIn: parent
                            spacing: 2

                            Rectangle {
                                width: 22; height: 22; radius: 5
                                color: szDecMa.containsMouse ? Theme.glassCardHover : "transparent"
                                Text { anchors.centerIn: parent; text: "−"; color: Theme.textSub; font.pixelSize: 13; font.family: Theme.fontUi }
                                MouseArea { id: szDecMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: NotesService.setFontSize(NotesService.fontSize - 1) }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 22
                                horizontalAlignment: Text.AlignHCenter
                                text: String(NotesService.fontSize)
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.bold: true
                            }
                            Rectangle {
                                width: 22; height: 22; radius: 5
                                color: szIncMa.containsMouse ? Theme.glassCardHover : "transparent"
                                Text { anchors.centerIn: parent; text: "+"; color: Theme.textSub; font.pixelSize: 13; font.family: Theme.fontUi }
                                MouseArea { id: szIncMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: NotesService.setFontSize(NotesService.fontSize + 1) }
                            }
                        }
                    }

                    RibbonSep {}

                    // Classic B I U S
                    RibbonBtn { label: "B"; boldLabel: true;      tip: I18n.t("sidepanel.notes.tip_bold");      onClicked: tab.wrapSelection("**", "**") }
                    RibbonBtn { label: "I"; italicLabel: true;    tip: I18n.t("sidepanel.notes.tip_italic");    onClicked: tab.wrapSelection("*", "*") }
                    RibbonBtn { label: "U"; underlineLabel: true; tip: I18n.t("sidepanel.notes.tip_underline"); onClicked: tab.wrapSelection("<u>", "</u>") }
                    RibbonBtn { label: "S"; strikeLabel: true;    tip: I18n.t("sidepanel.notes.fmt_strike");    onClicked: tab.wrapSelection("~~", "~~") }

                    Item { Layout.fillWidth: true }
                }

                // Inline Style Picker Dropdown (Normal / H1 / H2 / H3 / Quote)
                Flow {
                    visible: tab.showStyleMenu
                    Layout.fillWidth: true
                    spacing: 4

                    Repeater {
                        model: [
                            { label: I18n.t("sidepanel.notes.style_normal"), prefix: "" },
                            { label: I18n.t("sidepanel.notes.style_h1"),     prefix: "# " },
                            { label: I18n.t("sidepanel.notes.style_h2"),     prefix: "## " },
                            { label: I18n.t("sidepanel.notes.style_h3"),     prefix: "### " },
                            { label: I18n.t("sidepanel.notes.fmt_quote"),    prefix: "> " }
                        ]
                        delegate: Rectangle {
                            id: stOpt
                            required property var modelData
                            height: 24
                            width: stOptTxt.implicitWidth + 14
                            radius: 6
                            color: stOptMa.containsMouse ? Theme.glassCardHover : Theme.glassPopup
                            border.color: Theme.softBorder
                            border.width: 1
                            Text {
                                id: stOptTxt
                                anchors.centerIn: parent
                                text: stOpt.modelData.label
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                            }
                            MouseArea {
                                id: stOptMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    tab.applyBlockStyle(stOpt.modelData.prefix)
                                    tab.showStyleMenu = false
                                }
                            }
                        }
                    }
                }

                // Thin horizontal separator between Ribbon rows
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Theme.softBorder
                    opacity: 0.6
                }

                // ---- Row 2: Lists | Insert (Table/Code/Link/Line) | Undo/Redo/Copy/Export ----
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    // Lists group
                    RibbonBtn { icon: "󰉹"; tip: I18n.t("sidepanel.notes.fmt_list"); onClicked: tab.prefixLines("- ", false) }
                    RibbonBtn { label: "1."; tip: I18n.t("sidepanel.notes.fmt_num"); onClicked: tab.prefixLines("", true) }
                    RibbonBtn { icon: "󰄲"; tip: I18n.t("sidepanel.notes.fmt_task"); onClicked: tab.prefixLines("- [ ] ", false) }

                    RibbonSep {}

                    // Insert group
                    RibbonBtn { icon: "󰓫"; tip: I18n.t("sidepanel.notes.fmt_table"); onClicked: tab.insertQuickTable() }
                    RibbonBtn { icon: "󰅩"; tip: I18n.t("sidepanel.notes.fmt_code");  onClicked: tab.insertCode() }
                    RibbonBtn { icon: "󰌷"; tip: I18n.t("sidepanel.notes.fmt_link");  onClicked: tab.insertLink() }
                    RibbonBtn { label: "―"; tip: I18n.t("sidepanel.notes.fmt_hr");    onClicked: tab.insertDivider() }

                    Item { Layout.fillWidth: true }

                    RibbonSep {}

                    // Undo / Redo / Copy / Export
                    RibbonBtn {
                        icon: "󰕌"
                        enabledBtn: !tab.previewMode && editor.canUndo
                        tip: I18n.t("sidepanel.notes.tip_undo")
                        onClicked: editor.undo()
                    }
                    RibbonBtn {
                        icon: "󰑎"
                        enabledBtn: !tab.previewMode && editor.canRedo
                        tip: I18n.t("sidepanel.notes.tip_redo")
                        onClicked: editor.redo()
                    }
                    RibbonBtn {
                        icon: "󰆏"
                        tip: I18n.t("sidepanel.notes.copy_md")
                        onClicked: {
                            Quickshell.clipboardText = NotesService.activeContent
                            tab.showToast(I18n.t("sidepanel.ai.copied"))
                        }
                    }
                    RibbonBtn {
                        icon: "󰈇"
                        tip: I18n.t("sidepanel.notes.export_md")
                        onClicked: {
                            if (!tab._exportInFlight) {
                                tab._exportInFlight = true
                                var payload = JSON.stringify({
                                    title: NotesService.activeTitle || "note",
                                    content: NotesService.activeContent
                                }) + "\n"
                                DaemonService.request("notes", "export", { stdin: payload }, function(ok, resp) {
                                    tab._exportInFlight = false
                                    if (ok && (!resp || Number(resp.code || 0) === 0))
                                        tab.showToast(I18n.t("sidepanel.notes.exported"))
                                }, 5000)
                            }
                        }
                    }
                }
            }
        }

        // ================================================================
        // 4. Document Sheet (Editor / Interactive Preview)
        // ================================================================
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMd
            color: Theme.glassCard
            border.color: (!tab.previewMode && editor.activeFocus) ? Theme.borderFocus : Theme.glassBorder
            border.width: 1
            clip: true

            // ---------------- EDITOR MODE ----------------
            Flickable {
                id: editorFlick
                visible: !tab.previewMode
                anchors.fill: parent
                anchors.margins: 15
                contentWidth: width
                contentHeight: Math.max(height, editor.implicitHeight + 16)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

                function ensureVisible(r) {
                    if (contentY >= r.y)
                        contentY = r.y
                    else if (contentY + height <= r.y + r.height)
                        contentY = r.y + r.height - height
                }

                TextArea.flickable: TextArea {
                    id: editor
                    wrapMode: TextArea.Wrap
                    background: null
                    padding: 0
                    color: Theme.text
                    selectionColor: Theme.accent
                    selectedTextColor: Theme.textDark
                    placeholderText: I18n.t("sidepanel.notes.sheet_placeholder")
                    placeholderTextColor: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: NotesService.fontSize
                    selectByMouse: true
                    tabStopDistance: 24

                    onCursorRectangleChanged: editorFlick.ensureVisible(cursorRectangle)
                    onTextChanged: {
                        if (!tab._syncingFromService)
                            NotesService.updateContent(text)
                    }

                    Keys.onPressed: function(event) {
                        if (event.modifiers & Qt.ControlModifier) {
                            if (event.key === Qt.Key_B) {
                                tab.wrapSelection("**", "**")
                                event.accepted = true
                                return
                            }
                            if (event.key === Qt.Key_I) {
                                tab.wrapSelection("*", "*")
                                event.accepted = true
                                return
                            }
                            if (event.key === Qt.Key_U) {
                                tab.wrapSelection("<u>", "</u>")
                                event.accepted = true
                                return
                            }
                        }
                        if (event.key === Qt.Key_Tab) {
                            var pos = editor.cursorPosition
                            editor.insert(pos, "  ")
                            event.accepted = true
                        }
                    }
                }
            }

            // ---------------- PREVIEW MODE (Interactive Checkboxes + Rich Markdown) ----------------
            Flickable {
                id: previewFlick
                visible: tab.previewMode
                anchors.fill: parent
                anchors.margins: 15
                contentWidth: width
                contentHeight: previewCol.implicitHeight + 14
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

                ColumnLayout {
                    id: previewCol
                    width: previewFlick.width
                    spacing: 9

                    Text {
                        visible: tab.previewBlocks.length === 0
                        text: I18n.t("sidepanel.notes.empty_preview")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: NotesService.fontSize
                        font.italic: true
                    }

                    Repeater {
                        model: tab.previewBlocks
                        delegate: Item {
                            id: blk
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: blk.modelData.kind === "task" ? taskRow.implicitHeight
                                          : blk.modelData.kind === "code" ? codeBox.implicitHeight
                                          : blk.modelData.kind === "quote" ? quoteBox.implicitHeight
                                          : blk.modelData.kind === "hr" ? 14
                                          : mdText.implicitHeight

                            // Interactive clickable checkbox row
                            RowLayout {
                                id: taskRow
                                visible: blk.modelData.kind === "task"
                                width: parent.width
                                spacing: 8

                                Rectangle {
                                    width: 18
                                    height: 18
                                    radius: 5
                                    color: blk.modelData.checked ? Theme.accent : "transparent"
                                    border.color: blk.modelData.checked ? Theme.accent : Theme.glassBorderHover
                                    border.width: 1.5
                                    Layout.alignment: Qt.AlignTop
                                    Layout.topMargin: 2

                                    Text {
                                        visible: blk.modelData.checked
                                        anchors.centerIn: parent
                                        text: "󰄬"
                                        color: Theme.textDark
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: NotesService.toggleTaskLine(blk.modelData.lineIdx)
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: blk.modelData.text
                                    color: blk.modelData.checked ? Theme.textMuted : Theme.text
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: NotesService.fontSize
                                    font.strikeout: blk.modelData.checked
                                    wrapMode: Text.WordWrap

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: NotesService.toggleTaskLine(blk.modelData.lineIdx)
                                    }
                                }
                            }

                            // Code block
                            Rectangle {
                                id: codeBox
                                visible: blk.modelData.kind === "code"
                                width: parent.width
                                implicitHeight: codeTxt.implicitHeight + 20
                                radius: Theme.radiusSm
                                color: Theme.glassPopup
                                border.color: Theme.softBorder
                                border.width: 1

                                TextEdit {
                                    id: codeTxt
                                    x: 10; y: 10
                                    width: parent.width - 20
                                    readOnly: true
                                    selectByMouse: true
                                    wrapMode: TextEdit.Wrap
                                    text: blk.modelData.text
                                    color: Theme.accentSecondary
                                    selectionColor: Theme.accent
                                    selectedTextColor: Theme.textDark
                                    font.family: Theme.fontMono
                                    font.pixelSize: Math.max(11, NotesService.fontSize - 1)
                                }
                            }

                            // Blockquote
                            Rectangle {
                                id: quoteBox
                                visible: blk.modelData.kind === "quote"
                                width: parent.width
                                implicitHeight: quoteTxt.implicitHeight + 14
                                radius: 5
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.09)

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: 3
                                    radius: 1.5
                                    color: Theme.accent
                                }

                                Text {
                                    id: quoteTxt
                                    x: 12; y: 7
                                    width: parent.width - 20
                                    text: blk.modelData.text
                                    color: Theme.textSub
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: NotesService.fontSize
                                    font.italic: true
                                    wrapMode: Text.WordWrap
                                }
                            }

                            // Horizontal divider
                            Rectangle {
                                visible: blk.modelData.kind === "hr"
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: 1
                                color: Theme.glassBorder
                            }

                            // Rich Markdown block (headings, bold, italic, lists, tables, links)
                            TextEdit {
                                id: mdText
                                visible: blk.modelData.kind === "md"
                                width: parent.width
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.Wrap
                                textFormat: TextEdit.MarkdownText
                                text: blk.modelData.kind === "md" ? blk.modelData.text : ""
                                color: Theme.text
                                selectionColor: Theme.accent
                                selectedTextColor: Theme.textDark
                                font.family: Theme.fontUi
                                font.pixelSize: NotesService.fontSize
                                onLinkActivated: function(link) { Qt.openUrlExternally(link) }
                            }
                        }
                    }
                }
            }
        }

        // ================================================================
        // 5. Status Bar
        // ================================================================
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Text {
                text: I18n.t("sidepanel.notes.words_chars", {
                    words: NotesService.wordCount,
                    chars: NotesService.charCount
                })
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
            }

            Text {
                visible: NotesService.taskStats.total > 0
                text: "󰄲 " + NotesService.taskStats.done + "/" + NotesService.taskStats.total
                color: NotesService.taskStats.done === NotesService.taskStats.total
                    ? Theme.accentGreen : Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.bold: true
            }

            Item { Layout.fillWidth: true }

            Text {
                text: tab.toastText !== ""
                    ? tab.toastText
                    : (NotesService.saving
                        ? I18n.t("sidepanel.notes.saving")
                        : I18n.t("sidepanel.notes.saved"))
                color: tab.toastText !== "" ? Theme.accent : (NotesService.saving ? Theme.accentYellow : Theme.textMuted)
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
            }
        }
    }
}
