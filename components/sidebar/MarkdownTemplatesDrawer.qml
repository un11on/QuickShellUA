import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

// ============================================================================
// MarkdownTemplatesDrawer — висувна ліворуч панель готових шаблонів та блоків
// Markdown для вкладки «Нотатки». Пристикована ліворуч до SidePanel.
// ============================================================================
Rectangle {
    id: drawer

    signal insertBlock(string snippet)
    signal applyDocument(string title, string body, bool asNewNote)
    signal closeRequested()

    property string mode: "documents" // "documents" | "blocks"

    radius: Theme.radiusLg
    color: Theme.glassPopupSolid
    border.color: Theme.glassBorderFocus
    border.width: 1
    clip: true

    readonly property var docTemplates: [
        {
            icon: "󰃭",
            title: I18n.t("sidepanel.notes.tpl_daily_title"),
            preview: I18n.t("sidepanel.notes.tpl_daily_preview"),
            docTitle: I18n.t("sidepanel.notes.tpl_daily_title"),
            body: I18n.t("sidepanel.notes.tpl_daily_body")
        },
        {
            icon: "󰂺",
            title: I18n.t("sidepanel.notes.tpl_study_title"),
            preview: I18n.t("sidepanel.notes.tpl_study_preview"),
            docTitle: I18n.t("sidepanel.notes.tpl_study_title"),
            body: I18n.t("sidepanel.notes.tpl_study_body")
        },
        {
            icon: "󰀍",
            title: I18n.t("sidepanel.notes.tpl_meeting_title"),
            preview: I18n.t("sidepanel.notes.tpl_meeting_preview"),
            docTitle: I18n.t("sidepanel.notes.tpl_meeting_title"),
            body: I18n.t("sidepanel.notes.tpl_meeting_body")
        },
        {
            icon: "󰆍",
            title: I18n.t("sidepanel.notes.tpl_tech_title"),
            preview: I18n.t("sidepanel.notes.tpl_tech_preview"),
            docTitle: I18n.t("sidepanel.notes.tpl_tech_title"),
            body: I18n.t("sidepanel.notes.tpl_tech_body")
        }
    ]

    readonly property var blockTemplates: [
        {
            icon: "󰓫",
            title: I18n.t("sidepanel.notes.blk_table_title"),
            preview: I18n.t("sidepanel.notes.blk_table_preview"),
            snippet: I18n.t("sidepanel.notes.blk_table_body")
        },
        {
            icon: "󰄲",
            title: I18n.t("sidepanel.notes.blk_checklist_title"),
            preview: I18n.t("sidepanel.notes.blk_checklist_preview"),
            snippet: I18n.t("sidepanel.notes.blk_checklist_body")
        },
        {
            icon: "󰝗",
            title: I18n.t("sidepanel.notes.blk_quote_title"),
            preview: I18n.t("sidepanel.notes.blk_quote_preview"),
            snippet: I18n.t("sidepanel.notes.blk_quote_body")
        },
        {
            icon: "󰅩",
            title: I18n.t("sidepanel.notes.blk_code_title"),
            preview: I18n.t("sidepanel.notes.blk_code_preview"),
            snippet: "```bash\n# command\necho \"Hello\"\n```"
        },
        {
            icon: "󰉫",
            title: I18n.t("sidepanel.notes.blk_outline_title"),
            preview: I18n.t("sidepanel.notes.blk_outline_preview"),
            snippet: I18n.t("sidepanel.notes.blk_outline_body")
        },
        {
            icon: "󰌷",
            title: I18n.t("sidepanel.notes.blk_link_title"),
            preview: I18n.t("sidepanel.notes.blk_link_preview"),
            snippet: I18n.t("sidepanel.notes.blk_link_body")
        }
    ]

    // Subtle top highlight
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.topHighlight
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 10

        // ---------------- Header ----------------
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: "󰏬"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 15
            }
            Text {
                Layout.fillWidth: true
                text: I18n.t("sidepanel.notes.templates_title")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 13
                font.bold: true
            }
            Rectangle {
                implicitWidth: 26
                implicitHeight: 26
                radius: 13
                color: xMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1
                Text {
                    anchors.centerIn: parent
                    text: "󰅖"
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                }
                MouseArea {
                    id: xMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: drawer.closeRequested()
                }
            }
        }

        // ---------------- Mode Pills: Documents | Blocks ----------------
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 32
            radius: 16
            color: Theme.glassCard
            border.color: Theme.softBorder
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.margins: 3
                spacing: 4

                Repeater {
                    model: [
                        { id: "documents", label: I18n.t("sidepanel.notes.templates_docs") },
                        { id: "blocks",    label: I18n.t("sidepanel.notes.templates_blocks") }
                    ]
                    delegate: Rectangle {
                        id: mPill
                        required property var modelData
                        readonly property bool sel: drawer.mode === modelData.id
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 13
                        color: sel
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : (mMa.containsMouse ? Theme.glassCardHover : "transparent")
                        border.color: sel ? Theme.accent : "transparent"
                        border.width: 1

                        Text {
                            anchors.centerIn: parent
                            text: mPill.modelData.label
                            color: mPill.sel ? Theme.text : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.bold: mPill.sel
                        }

                        MouseArea {
                            id: mMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: drawer.mode = mPill.modelData.id
                        }
                    }
                }
            }
        }

        // ---------------- Cards List ----------------
        ListView {
            id: tplList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 8
            model: drawer.mode === "documents" ? drawer.docTemplates : drawer.blockTemplates
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

            delegate: Rectangle {
                id: card
                required property var modelData
                width: tplList.width
                height: cardCol.implicitHeight + 20
                radius: Theme.radiusMd
                color: cardMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                border.color: cardMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder
                border.width: 1

                MouseArea {
                    id: cardMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (drawer.mode === "documents")
                            drawer.applyDocument(card.modelData.docTitle, card.modelData.body, false)
                        else
                            drawer.insertBlock(card.modelData.snippet)
                    }
                }

                ColumnLayout {
                    id: cardCol
                    x: 11; y: 10
                    width: parent.width - 22
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Text {
                            text: card.modelData.icon
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 14
                        }
                        Text {
                            Layout.fillWidth: true
                            text: card.modelData.title
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.bold: true
                            elide: Text.ElideRight
                        }
                    }

                    // Readable structured preview box
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: prevTxt.implicitHeight + 10
                        radius: Theme.radiusSm
                        color: Theme.glassPopup
                        border.color: Theme.softBorder
                        border.width: 1

                        Text {
                            id: prevTxt
                            x: 8; y: 5
                            width: parent.width - 16
                            text: card.modelData.preview
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            lineHeight: 1.25
                            wrapMode: Text.WordWrap
                        }
                    }

                    // Action buttons
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            implicitHeight: 24
                            implicitWidth: insTxt.implicitWidth + 16
                            radius: 12
                            color: insMa.containsMouse
                                ? Theme.accent
                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                            border.color: Theme.accent
                            border.width: 1

                            Text {
                                id: insTxt
                                anchors.centerIn: parent
                                text: I18n.t("sidepanel.notes.tpl_insert")
                                color: insMa.containsMouse ? Theme.textDark : Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                font.bold: true
                            }
                            MouseArea {
                                id: insMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (drawer.mode === "documents")
                                        drawer.applyDocument(card.modelData.docTitle, card.modelData.body, false)
                                    else
                                        drawer.insertBlock(card.modelData.snippet)
                                }
                            }
                        }

                        Rectangle {
                            visible: drawer.mode === "documents"
                            implicitHeight: 24
                            implicitWidth: newTxt.implicitWidth + 16
                            radius: 12
                            color: newMa.containsMouse ? Theme.glassCardHover : "transparent"
                            border.color: Theme.softBorder
                            border.width: 1

                            Text {
                                id: newTxt
                                anchors.centerIn: parent
                                text: I18n.t("sidepanel.notes.tpl_new_from")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                            }
                            MouseArea {
                                id: newMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: drawer.applyDocument(card.modelData.docTitle, card.modelData.body, true)
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }
                }
            }
        }
    }
}
