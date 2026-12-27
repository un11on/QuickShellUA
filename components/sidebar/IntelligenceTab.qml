import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import ".."

// ============================================================================
// IntelligenceTab — мультипровайдерний ІІ-чат (OpenRouter / Gemini / Local /
// Custom). Уся логіка, ключі та стан чату живуть у синглтоні AiService, тому
// вкладку можна вивантажувати/завантажувати без втрати розмови.
// Кольори, поверхні, радіуси й шрифти — лише токени активної теми (Theme.*).
// ============================================================================
Item {
    id: tab

    property bool showSettings: false
    property bool showPicker: false
    property bool followTail: true
    property bool addingCustom: false
    property bool freeOnly: false
    property bool revealKey: false

    readonly property bool slashHint: input.text.length > 0 && input.text.charAt(0) === "/"
        && input.text.indexOf(" ") < 0

    Component.onCompleted: AiService.fetchModels(AiService.providerKey, false)

    Connections {
        target: AiService
        function onOpenModelPicker() { tab.showSettings = false; tab.showPicker = true }
        function onOpenKeySettings() { tab.showPicker = false; tab.showSettings = true }
    }

    function openKeySettings() {
        tab.showPicker = false
        tab.showSettings = true
    }

    function focusInput() { input.forceActiveFocus() }

    function send() {
        var t = input.text
        if (t.trim() === "")
            return
        tab.followTail = true
        input.text = ""
        AiService.submit(t)
    }

    function shortModel() {
        var m = AiService.model
        if (m === "")
            return I18n.t("sidepanel.ai.select_model")
        var slash = m.lastIndexOf("/")
        var s = slash >= 0 ? m.slice(slash + 1) : m
        return s.length > 24 ? s.slice(0, 23) + "…" : s
    }

    readonly property var shownModels: {
        var all = AiService.modelLists[AiService.providerKey] || []
        var q = pickerSearch.text.trim().toLowerCase()
        var favs = []
        var rest = []
        for (var i = 0; i < all.length; ++i) {
            var m = all[i]
            if (tab.freeOnly && AiService.provider === "openrouter" && !m.free)
                continue
            if (q !== "" && m.id.toLowerCase().indexOf(q) < 0 && m.name.toLowerCase().indexOf(q) < 0)
                continue
            if (AiService.favorites.indexOf(AiService.providerKey + "|" + m.id) >= 0)
                favs.push(m)
            else
                rest.push(m)
        }
        return favs.concat(rest)
    }

    // ------------------------------------------------------------------ helpers
    component Chip: Rectangle {
        id: chip
        property string text: ""
        property string icon: ""
        property bool active: false
        property color tint: Theme.accent
        signal clicked()
        implicitHeight: 28
        implicitWidth: chipRow.implicitWidth + 18
        radius: Theme.radiusSm
        color: chip.active
            ? Qt.rgba(chip.tint.r, chip.tint.g, chip.tint.b, 0.22)
            : (chipMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
        border.color: chip.active ? chip.tint : Theme.softBorder
        border.width: 1

        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 5
            Text {
                visible: chip.icon !== ""
                text: chip.icon
                color: chip.active ? chip.tint : Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 13
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                visible: chip.text !== ""
                text: chip.text
                color: chip.active ? Theme.text : Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.bold: chip.active
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        MouseArea {
            id: chipMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    component Field: Rectangle {
        id: fld
        property alias text: ti.text
        property string placeholder: ""
        property bool password: false
        property bool reveal: false
        signal accepted()
        function focusField() { ti.forceActiveFocus() }
        implicitHeight: 34
        radius: Theme.radiusSm
        color: Theme.glassCard
        border.color: ti.activeFocus ? Theme.borderFocus : Theme.glassBorder
        border.width: 1

        TextInput {
            id: ti
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: Theme.textDark
            font.family: Theme.fontUi
            font.pixelSize: 12
            clip: true
            selectByMouse: true
            echoMode: fld.password && !fld.reveal ? TextInput.Password : TextInput.Normal
            onAccepted: fld.accepted()
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 10
            visible: ti.text.length === 0 && !ti.activeFocus
            text: fld.placeholder
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 12
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // ---------------------------------------------------------------- status capsule
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 38
            radius: Theme.radiusMd
            color: Theme.glassCard
            border.color: Theme.softBorder
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 6
                anchors.rightMargin: 10
                spacing: 8

                Chip {
                    icon: "󰌆"
                    active: tab.showSettings
                    tint: (AiService.needsKey && !AiService.hasKey) ? Theme.accentYellow : Theme.accent
                    onClicked: { tab.showPicker = false; tab.showSettings = !tab.showSettings }
                }

                Row {
                    spacing: 4
                    Layout.alignment: Qt.AlignVCenter
                    Rectangle {
                        width: 22; height: 22; radius: 11
                        color: tMinus.containsMouse ? Theme.glassCardHover : "transparent"
                        Text { anchors.centerIn: parent; text: "−"; color: Theme.textSub; font.pixelSize: 14; font.family: Theme.fontUi }
                        MouseArea { id: tMinus; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: AiService.setTemperature(AiService.temperature - 0.1) }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰔏 " + AiService.temperature.toFixed(1)
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                    Rectangle {
                        width: 22; height: 22; radius: 11
                        color: tPlus.containsMouse ? Theme.glassCardHover : "transparent"
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.textSub; font.pixelSize: 14; font.family: Theme.fontUi }
                        MouseArea { id: tPlus; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: AiService.setTemperature(AiService.temperature + 0.1) }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: I18n.t("sidepanel.ai.tokens_count", { count: AiService.sessionTokens })
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    Layout.alignment: Qt.AlignVCenter
                }
            }
        }

        // ---------------------------------------------------------------- provider settings
        Rectangle {
            id: settingsCard
            visible: tab.showSettings
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(settingsCol.implicitHeight + 24, tab.height * 0.62)
            radius: Theme.radiusMd
            color: Theme.glassPopup
            border.color: Theme.glassBorder
            border.width: 1
            clip: true

            Flickable {
                anchors.fill: parent
                anchors.margins: 12
                contentWidth: width
                contentHeight: settingsCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: settingsCol
                    width: parent.width
                    spacing: 9

                    Text {
                        text: I18n.t("sidepanel.ai.settings_title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.bold: true
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        Chip { text: "OpenRouter"; active: AiService.provider === "openrouter"; onClicked: AiService.setProvider("openrouter") }
                        Chip { text: "Gemini"; active: AiService.provider === "gemini"; onClicked: AiService.setProvider("gemini") }
                        Chip { text: I18n.t("sidepanel.ai.provider_local"); active: AiService.provider === "local"; onClicked: AiService.setProvider("local") }
                        Chip {
                            text: I18n.t("sidepanel.ai.provider_custom")
                            active: AiService.provider === "custom"
                            onClicked: {
                                if (AiService.customProviders.length > 0)
                                    AiService.selectCustom(AiService.customActive !== "" ? AiService.customActive : AiService.customProviders[0].id)
                                else {
                                    Config.setProp("Ai.provider", "custom")
                                    tab.addingCustom = true
                                }
                            }
                        }
                    }

                    // ---- Local presets
                    ColumnLayout {
                        visible: AiService.provider === "local"
                        Layout.fillWidth: true
                        spacing: 6
                        Flow {
                            Layout.fillWidth: true
                            spacing: 6
                            Chip { text: "LM Studio"; active: AiService.localBaseUrl.indexOf(":1234") >= 0
                                onClicked: { localUrl.text = "http://127.0.0.1:1234/v1"; AiService.setLocalBaseUrl(localUrl.text) } }
                            Chip { text: "Ollama"; active: AiService.localBaseUrl.indexOf(":11434") >= 0
                                onClicked: { localUrl.text = "http://127.0.0.1:11434/v1"; AiService.setLocalBaseUrl(localUrl.text) } }
                        }
                        Field {
                            id: localUrl
                            Layout.fillWidth: true
                            placeholder: "http://127.0.0.1:1234/v1"
                            Component.onCompleted: text = AiService.localBaseUrl
                            onAccepted: AiService.setLocalBaseUrl(text)
                        }
                    }

                    // ---- Custom providers
                    ColumnLayout {
                        visible: AiService.provider === "custom"
                        Layout.fillWidth: true
                        spacing: 6

                        Flow {
                            Layout.fillWidth: true
                            spacing: 6
                            Repeater {
                                model: AiService.customProviders
                                delegate: Chip {
                                    required property var modelData
                                    text: String(modelData.name)
                                    active: AiService.customActive === modelData.id
                                    onClicked: { tab.addingCustom = false; AiService.selectCustom(modelData.id) }
                                }
                            }
                            Chip { icon: "+"; text: I18n.t("sidepanel.ai.add_provider"); active: tab.addingCustom
                                onClicked: tab.addingCustom = !tab.addingCustom }
                        }

                        ColumnLayout {
                            visible: tab.addingCustom
                            Layout.fillWidth: true
                            spacing: 6
                            Field { id: customName; Layout.fillWidth: true; placeholder: I18n.t("sidepanel.ai.provider_name") }
                            Field { id: customUrl; Layout.fillWidth: true; placeholder: "https://api.deepseek.com/v1" }
                            Chip {
                                icon: "󰐕"
                                text: I18n.t("sidepanel.ai.add_provider")
                                active: true
                                onClicked: {
                                    var id = AiService.addCustomProvider(customName.text, customUrl.text)
                                    if (id !== "") {
                                        customName.text = ""
                                        customUrl.text = ""
                                        tab.addingCustom = false
                                        AiService.fetchModels("custom:" + id, true)
                                    }
                                }
                            }
                        }

                        RowLayout {
                            visible: !tab.addingCustom && AiService.activeCustom !== null
                            Layout.fillWidth: true
                            spacing: 6
                            Field {
                                id: customEditUrl
                                Layout.fillWidth: true
                                placeholder: "https://…/v1"
                                text: AiService.activeCustom ? String(AiService.activeCustom.baseUrl) : ""
                                onAccepted: AiService.updateCustomUrl(AiService.customActive, text)
                            }
                            Chip {
                                icon: "󰆴"
                                tint: Theme.accentRed
                                onClicked: AiService.removeCustom(AiService.customActive)
                            }
                        }
                    }

                    // ---- API key
                    ColumnLayout {
                        visible: AiService.provider !== "local" && !(AiService.provider === "custom" && AiService.activeCustom === null)
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: I18n.t("sidepanel.ai.api_key_label", { provider: AiService.providerTitle })
                                + (AiService.hasKey ? "  ✓" : "")
                            color: AiService.hasKey ? Theme.accentGreen : Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Field {
                                id: keyField
                                Layout.fillWidth: true
                                password: true
                                reveal: tab.revealKey
                                placeholder: AiService.hasKey ? I18n.t("sidepanel.ai.key_saved_placeholder")
                                                              : I18n.t("sidepanel.ai.key_placeholder")
                                onAccepted: keySave.clicked()
                            }
                            Chip {
                                icon: tab.revealKey ? "󰈉" : "󰈈"
                                onClicked: tab.revealKey = !tab.revealKey
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Chip {
                            id: keySave
                            icon: "󰄬"
                            text: I18n.t("sidepanel.ai.verify_load")
                            active: true
                            onClicked: {
                                if (keyField.text.trim() !== "") {
                                    AiService.setApiKey(AiService.providerKey, keyField.text)
                                    keyField.text = ""
                                }
                                AiService.fetchModels(AiService.providerKey, true)
                            }
                        }
                        Chip {
                            visible: AiService.hasKey
                            icon: "󰆴"
                            text: I18n.t("sidepanel.ai.remove_key")
                            tint: Theme.accentRed
                            onClicked: AiService.setApiKey(AiService.providerKey, "")
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: text !== ""
                        wrapMode: Text.WordWrap
                        text: AiService.modelsLoading ? I18n.t("sidepanel.ai.loading_models")
                            : (AiService.modelsError !== "" ? AiService.modelsError
                               : ((AiService.modelLists[AiService.providerKey] || []).length > 0
                                  ? I18n.t("sidepanel.ai.models_loaded", { count: (AiService.modelLists[AiService.providerKey] || []).length })
                                  : ""))
                        color: AiService.modelsError !== "" ? Theme.accentRed : Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                    }

                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: I18n.t("sidepanel.ai.keys_note")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        font.italic: true
                    }
                }
            }
        }

        // ---------------------------------------------------------------- message list
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 60

            ListView {
                id: list
                anchors.fill: parent
                clip: true
                spacing: 8
                model: AiService.messages
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

                onContentHeightChanged: if (tab.followTail) Qt.callLater(list.positionViewAtEnd)
                onMovementEnded: tab.followTail = list.atYEnd

                delegate: Item {
                    id: del
                    required property int index
                    required property string role
                    required property string content
                    required property bool isError
                    required property string errorKind
                    required property bool streaming

                    width: list.width
                    height: bubbleHost.height

                    Item {
                        id: bubbleHost
                        width: parent.width
                        height: del.role === "user" ? userBubble.height
                              : (del.role === "info" ? infoText.height + 4 : assistantCard.height)

                        // -------- user
                        Rectangle {
                            id: userBubble
                            visible: del.role === "user"
                            anchors.right: parent.right
                            width: Math.min(list.width * 0.88, userMeasure.implicitWidth + 28)
                            height: userText.implicitHeight + 20
                            radius: Theme.radiusMd
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)
                            border.width: 1
                            Text {
                                id: userMeasure
                                visible: false
                                text: del.content
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 13
                            }
                            TextEdit {
                                id: userText
                                x: 14; y: 10
                                width: parent.width - 28
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.Wrap
                                text: del.content
                                color: Theme.text
                                selectionColor: Theme.accent
                                selectedTextColor: Theme.textDark
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                            }
                        }

                        // -------- info
                        Text {
                            id: infoText
                            visible: del.role === "info"
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: del.content
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            font.italic: true
                        }

                        // -------- assistant / error
                        Rectangle {
                            id: assistantCard
                            visible: del.role === "assistant"
                            width: parent.width
                            height: assistantCol.implicitHeight + 20
                            radius: Theme.radiusMd
                            color: del.isError ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.10)
                                               : Theme.glassCard
                            border.color: del.isError ? Theme.accentRed : Theme.softBorder
                            border.width: 1

                            ColumnLayout {
                                id: assistantCol
                                x: 12; y: 10
                                width: parent.width - 24
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Text {
                                        text: del.isError ? "󰀦" : "✦"
                                        color: del.isError ? Theme.accentRed : Theme.accentSecondary
                                        font.family: Theme.fontMono
                                        font.pixelSize: 13
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: del.isError ? I18n.t("sidepanel.ai.error_title") : tab.shortModel()
                                        color: del.isError ? Theme.accentRed : Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        font.bold: true
                                        elide: Text.ElideRight
                                    }
                                    Rectangle {
                                        visible: !del.isError && !del.streaming && del.content !== ""
                                        implicitWidth: copyRow.implicitWidth + 12
                                        implicitHeight: 22
                                        radius: 11
                                        color: copyMa.containsMouse ? Theme.glassCardHover : "transparent"
                                        property bool copied: false
                                        Row {
                                            id: copyRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Text { text: parent.parent.copied ? "󰄬" : "󰆏"; color: Theme.textSub; font.family: Theme.fontMono; font.pixelSize: 11 }
                                            Text { text: parent.parent.copied ? I18n.t("sidepanel.ai.copied") : I18n.t("sidepanel.ai.copy"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10 }
                                        }
                                        Timer { id: copiedReset; interval: 1400; onTriggered: parent.copied = false }
                                        MouseArea {
                                            id: copyMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                Quickshell.clipboardText = del.content
                                                parent.copied = true
                                                copiedReset.restart()
                                            }
                                        }
                                    }
                                }

                                TextEdit {
                                    Layout.fillWidth: true
                                    visible: del.content !== ""
                                    readOnly: true
                                    selectByMouse: true
                                    wrapMode: TextEdit.Wrap
                                    textFormat: del.isError ? TextEdit.PlainText : TextEdit.MarkdownText
                                    text: del.content
                                    color: del.isError ? Theme.text : Theme.text
                                    selectionColor: Theme.accent
                                    selectedTextColor: Theme.textDark
                                    font.family: Theme.fontUi
                                    font.pixelSize: 13
                                    onLinkActivated: function(link) { Qt.openUrlExternally(link) }
                                }

                                Text {
                                    visible: del.streaming && del.content === ""
                                    text: "…"
                                    color: Theme.accent
                                    font.pixelSize: 18
                                    SequentialAnimation on opacity {
                                        running: del.streaming && del.content === ""
                                        loops: Animation.Infinite
                                        NumberAnimation { to: 0.25; duration: 500 }
                                        NumberAnimation { to: 1.0; duration: 500 }
                                    }
                                }

                                Flow {
                                    visible: del.isError && (del.errorKind === "nokey" || del.errorKind === "auth" || del.errorKind === "nomodel")
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Chip {
                                        visible: del.errorKind === "nokey" || del.errorKind === "auth"
                                        icon: "󰌆"
                                        text: I18n.t("sidepanel.ai.enter_key")
                                        active: true
                                        onClicked: tab.openKeySettings()
                                    }
                                    Chip {
                                        visible: del.errorKind === "nomodel"
                                        icon: "✦"
                                        text: I18n.t("sidepanel.ai.select_model")
                                        active: true
                                        onClicked: { tab.showSettings = false; tab.showPicker = true }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // empty state
            ColumnLayout {
                anchors.centerIn: parent
                visible: AiService.messages.count === 0
                spacing: 8
                width: parent.width - 40
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: "✦"
                    color: Theme.accentSecondary
                    font.pixelSize: 34
                    font.family: Theme.fontUi
                }
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: I18n.t("sidepanel.ai.empty_hint")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 12
                }
            }
        }

        // ---------------------------------------------------------------- slash hints
        Rectangle {
            visible: tab.slashHint
            Layout.fillWidth: true
            implicitHeight: slashCol.implicitHeight + 12
            radius: Theme.radiusSm
            color: Theme.glassPopup
            border.color: Theme.glassBorder
            border.width: 1
            ColumnLayout {
                id: slashCol
                anchors.fill: parent
                anchors.margins: 6
                spacing: 2
                Repeater {
                    model: [
                        { cmd: "/clear", hint: I18n.t("sidepanel.ai.cmd_clear_hint") },
                        { cmd: "/temp ", hint: I18n.t("sidepanel.ai.cmd_temp_hint") },
                        { cmd: "/system ", hint: I18n.t("sidepanel.ai.cmd_system_hint") },
                        { cmd: "/model", hint: I18n.t("sidepanel.ai.cmd_model_hint") }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 24
                        radius: 6
                        color: hintMa.containsMouse ? Theme.glassCardHover : "transparent"
                        visible: modelData.cmd.indexOf(input.text.toLowerCase()) === 0
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            Text { text: modelData.cmd.trim(); color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 11; font.bold: true }
                            Text { Layout.fillWidth: true; text: modelData.hint; color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 10; elide: Text.ElideRight }
                        }
                        MouseArea {
                            id: hintMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                input.text = modelData.cmd
                                input.cursorPosition = input.text.length
                                input.forceActiveFocus()
                            }
                        }
                    }
                }
            }
        }

        // ---------------------------------------------------------------- input
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.max(48, Math.min(140, inputFlick.contentHeight + 16))
            radius: Theme.radiusMd
            color: Theme.glassCard
            border.color: input.activeFocus ? Theme.borderFocus : Theme.glassBorder
            border.width: 1

            Flickable {
                id: inputFlick
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 48
                anchors.topMargin: 8
                anchors.bottomMargin: 8
                contentWidth: width
                contentHeight: input.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                function ensureVisible(r) {
                    if (contentY >= r.y) contentY = r.y
                    else if (contentY + height <= r.y + r.height) contentY = r.y + r.height - height
                }

                TextArea.flickable: TextArea {
                    id: input
                    wrapMode: TextArea.Wrap
                    background: null
                    padding: 0
                    color: Theme.text
                    selectionColor: Theme.accent
                    selectedTextColor: Theme.textDark
                    placeholderText: I18n.t("sidepanel.ai.input_placeholder")
                    placeholderTextColor: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                    selectByMouse: true
                    onCursorRectangleChanged: inputFlick.ensureVisible(cursorRectangle)
                    Keys.onPressed: function(event) {
                        if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                && !(event.modifiers & Qt.ShiftModifier)) {
                            tab.send()
                            event.accepted = true
                        }
                    }
                }
            }

            Rectangle {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 8
                width: 32
                height: 32
                radius: 16
                color: sendMa.containsMouse
                    ? Theme.accent
                    : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, AiService.streaming || input.text.trim() !== "" ? 0.85 : 0.28)
                Text {
                    anchors.centerIn: parent
                    text: AiService.streaming ? "■" : "↑"
                    color: Theme.textDark
                    font.family: Theme.fontUi
                    font.pixelSize: AiService.streaming ? 12 : 17
                    font.bold: true
                }
                MouseArea {
                    id: sendMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: AiService.streaming ? AiService.stop() : tab.send()
                }
            }
        }

        // ---------------------------------------------------------------- bottom bar
        RowLayout {
            id: bottomBar
            Layout.fillWidth: true
            spacing: 6

            Chip {
                icon: "✦"
                text: tab.shortModel()
                active: tab.showPicker
                tint: Theme.accentSecondary
                onClicked: { tab.showSettings = false; tab.showPicker = !tab.showPicker
                    if (tab.showPicker) AiService.fetchModels(AiService.providerKey, false) }
            }
            Item { Layout.fillWidth: true }
            Chip {
                text: "/"
                onClicked: { input.text = "/"; input.cursorPosition = 1; input.forceActiveFocus() }
            }
            Chip {
                text: "/clear"
                onClicked: AiService.clearChat()
            }
        }
    }

    // -------------------------------------------------------------------- model picker
    Rectangle {
        id: picker
        visible: tab.showPicker
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 38
        height: Math.min(440, tab.height - 100)
        radius: Theme.radiusMd
        color: Theme.glassPopupSolid
        border.color: Theme.glassBorderFocus
        border.width: 1
        z: 5

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8

            Flow {
                Layout.fillWidth: true
                spacing: 6
                Chip { text: "OpenRouter"; active: AiService.provider === "openrouter"; onClicked: AiService.setProvider("openrouter") }
                Chip { text: "Gemini"; active: AiService.provider === "gemini"; onClicked: AiService.setProvider("gemini") }
                Chip { text: I18n.t("sidepanel.ai.provider_local"); active: AiService.provider === "local"; onClicked: AiService.setProvider("local") }
                Chip {
                    text: AiService.provider === "custom" ? AiService.providerTitle : I18n.t("sidepanel.ai.provider_custom")
                    active: AiService.provider === "custom"
                    onClicked: {
                        if (AiService.customProviders.length > 0)
                            AiService.selectCustom(AiService.customActive !== "" ? AiService.customActive : AiService.customProviders[0].id)
                        else
                            tab.openKeySettings()
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Field {
                    id: pickerSearch
                    Layout.fillWidth: true
                    placeholder: I18n.t("sidepanel.ai.search_models")
                }
                Chip {
                    visible: AiService.provider === "openrouter"
                    text: I18n.t("sidepanel.ai.free")
                    active: tab.freeOnly
                    tint: Theme.accentGreen
                    onClicked: tab.freeOnly = !tab.freeOnly
                }
                Chip {
                    icon: "󰑓"
                    onClicked: AiService.fetchModels(AiService.providerKey, true)
                }
            }

            Text {
                Layout.fillWidth: true
                visible: AiService.modelsLoading || AiService.modelsError !== ""
                wrapMode: Text.WordWrap
                text: AiService.modelsLoading ? I18n.t("sidepanel.ai.loading_models") : AiService.modelsError
                color: AiService.modelsError !== "" ? Theme.accentRed : Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
            }

            ListView {
                id: modelList
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 2
                model: tab.shownModels
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

                delegate: Rectangle {
                    id: mrow
                    required property var modelData
                    readonly property bool selected: modelData.id === AiService.model
                    readonly property bool fav: AiService.favorites.indexOf(AiService.providerKey + "|" + modelData.id) >= 0
                    width: modelList.width
                    height: 38
                    radius: Theme.radiusSm
                    color: mrow.selected
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                        : (mrowMa.containsMouse ? Theme.glassCardHover : "transparent")
                    border.color: mrow.selected ? Theme.accent : "transparent"
                    border.width: 1

                    MouseArea {
                        id: mrowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { AiService.setModel(mrow.modelData.id); tab.showPicker = false }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 8
                        spacing: 6

                        Rectangle {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            radius: 13
                            color: starMa.containsMouse ? Theme.glassCardHover : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: mrow.fav ? "★" : "☆"
                                color: mrow.fav ? Theme.accentYellow : Theme.textMuted
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 14
                                font.family: Theme.fontUi
                            }
                            MouseArea {
                                id: starMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: AiService.toggleFavorite(AiService.providerKey, mrow.modelData.id)
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0
                            Text {
                                Layout.fillWidth: true
                                text: mrow.modelData.name
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.bold: mrow.selected
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: mrow.modelData.id
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                elide: Text.ElideMiddle
                            }
                        }

                        Rectangle {
                            visible: mrow.modelData.free === true
                            implicitWidth: freeLbl.implicitWidth + 10
                            implicitHeight: 16
                            radius: 8
                            color: Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.20)
                            border.color: Theme.accentGreen
                            border.width: 1
                            Text {
                                id: freeLbl
                                anchors.centerIn: parent
                                text: I18n.t("sidepanel.ai.free")
                                color: Theme.accentGreen
                                font.family: Theme.fontUi
                                font.pixelSize: 8
                                font.bold: true
                            }
                        }

                        Text {
                            visible: mrow.modelData.context > 0
                            text: mrow.modelData.context >= 1000000
                                ? (mrow.modelData.context / 1000000).toFixed(1) + "M"
                                : Math.round(mrow.modelData.context / 1000) + "k"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                        }
                    }
                }
            }

            // manual model id (custom / local providers with no /models endpoint)
            RowLayout {
                Layout.fillWidth: true
                visible: AiService.provider === "custom" || AiService.provider === "local"
                spacing: 6
                Field {
                    id: manualModel
                    Layout.fillWidth: true
                    placeholder: I18n.t("sidepanel.ai.manual_model")
                    onAccepted: manualUse.clicked()
                }
                Chip {
                    id: manualUse
                    icon: "󰄬"
                    onClicked: {
                        if (manualModel.text.trim() !== "") {
                            AiService.setModel(manualModel.text.trim())
                            manualModel.text = ""
                            tab.showPicker = false
                        }
                    }
                }
            }
        }
    }
}
