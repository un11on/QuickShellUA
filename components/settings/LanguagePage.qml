import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."

Item {
    id: languageRoot

    readonly property string currentLanguage: Config.interfaceLanguage
    readonly property string currentLabel: currentLanguage === "en"
        ? I18n.t("language.native_en") : I18n.t("language.native_uk")

    readonly property var options: [
        {
            code: "uk",
            codeLabel: I18n.t("language.uk_code"),
            label: I18n.t("language.native_uk"),
            description: I18n.t("language.uk_description")
        },
        {
            code: "en",
            codeLabel: I18n.t("language.en_code"),
            label: I18n.t("language.native_en"),
            description: I18n.t("language.en_description")
        }
    ]

    Flickable {
        id: pageScroll
        anchors.fill: parent
        contentHeight: contentCol.implicitHeight + 40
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
            id: contentCol
            x: 20
            y: 20
            width: pageScroll.width - 40
            spacing: 16

            Text {
                text: I18n.t("language.title")
                color: Theme.text
                font.pixelSize: 22
                font.bold: true
                font.family: Theme.fontMono
            }

            Text {
                Layout.fillWidth: true
                text: I18n.t("language.description")
                color: Theme.textSub
                font.pixelSize: 12
                font.family: Theme.fontUi
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: currentRow.implicitHeight + 24
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                RowLayout {
                    id: currentRow
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 10

                    Text {
                        text: "󰗊"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 20
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            text: I18n.t("language.available")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.bold: true
                        }
                        Text {
                            text: I18n.t("language.saved_hint", {
                                language: languageRoot.currentLabel
                            })
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                        }
                    }
                }
            }

            Repeater {
                model: languageRoot.options

                delegate: Rectangle {
                    id: optionCard
                    required property var modelData
                    readonly property bool selected: languageRoot.currentLanguage === modelData.code
                    Layout.fillWidth: true
                    Layout.preferredHeight: optionRow.implicitHeight + 28
                    radius: Theme.radiusLg
                    color: selected
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (optionMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                    border.color: selected ? Theme.accent : Theme.softBorder
                    border.width: selected ? 1.5 : 1

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                    RowLayout {
                        id: optionRow
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 14

                        Rectangle {
                            Layout.preferredWidth: 42
                            Layout.preferredHeight: 42
                            radius: 12
                            color: optionCard.selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : Theme.glassSurface
                            border.color: optionCard.selected ? Theme.accent : Theme.softBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: optionCard.modelData.codeLabel
                                color: optionCard.selected ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                                font.bold: true
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            Text {
                                text: optionCard.modelData.label
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 15
                                font.bold: true
                            }
                            Text {
                                Layout.fillWidth: true
                                text: optionCard.modelData.description
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                        }

                        Rectangle {
                            visible: optionCard.selected
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            radius: 13
                            color: Theme.accent

                            Text {
                                anchors.centerIn: parent
                                text: "✓"
                                color: Theme.textDark
                                font.pixelSize: 13
                                font.bold: true
                            }
                        }
                    }

                    MouseArea {
                        id: optionMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Config.setInterfaceLanguage(optionCard.modelData.code)
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: notesCol.implicitHeight + 24
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                ColumnLayout {
                    id: notesCol
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 6

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("language.restart_note")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("language.keyboard_note")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                }
            }

            Item { Layout.preferredHeight: 8 }
        }
    }
}
