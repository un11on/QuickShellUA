import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import ".."
import "../DevToolsLogic.js" as DevLogic

// ============================================================================
// DevToolbox — offline Dev/Sec tools inside SidePanel's QR tab:
//   • codec: Base64 / URL / Hex / JWT decoder
//   • gen:   Password generator (8–64, entropy bits) + UUID v4
//   • regex: Regex tester (g/i/m + match highlight) + Line Diff (A vs B)
//   • net:   chmod calculator (755 <-> rwxr-xr-x <-> checkboxes) + IPv4 CIDR
// Zero external processes, zero network, 0.0% idle CPU.
// ============================================================================
Flickable {
    id: root

    property string mode: "codec" // "codec" | "gen" | "regex" | "net"

    clip: true
    contentWidth: width
    contentHeight: mainCol.implicitHeight + 12
    boundsBehavior: Flickable.StopAtBounds

    property string copiedBadge: ""
    Timer {
        id: copiedTimer
        interval: 1200
        repeat: false
        onTriggered: root.copiedBadge = ""
    }

    function copyText(val, tag) {
        var s = String(val || "")
        if (s.length === 0) return
        Quickshell.clipboardText = s
        root.copiedBadge = String(tag || "ok")
        copiedTimer.restart()
    }

    // ---- Shared compact pill button ----
    component MiniChip: Rectangle {
        id: chip
        property string label: ""
        property bool active: false
        property bool fill: false
        signal clicked()

        Layout.fillWidth: chip.fill
        implicitHeight: 26
        implicitWidth: Math.max(36, chipLbl.implicitWidth + 14)
        radius: 7
        color: chip.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
            : (chipMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
        border.width: Theme.hairline
        border.color: chip.active ? Theme.accent : Theme.softBorder

        Text {
            id: chipLbl
            anchors.centerIn: parent
            text: chip.label
            color: chip.active ? Theme.accent : Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 10
            font.weight: chip.active ? Font.DemiBold : Font.Medium
        }

        MouseArea {
            id: chipMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    ColumnLayout {
        id: mainCol
        width: root.width
        spacing: 8

        // =====================================================================
        // 1. CODEC (Base64 / URL / Hex / JWT)
        // =====================================================================
        ColumnLayout {
            id: codecPane
            visible: root.mode === "codec"
            Layout.fillWidth: true
            spacing: 7

            property string codecKind: "base64" // "base64" | "url" | "hex" | "jwt"
            property string codecResult: ""
            property string codecError: ""
            property var jwtInfo: null

            function runCodec(direction) {
                codecError = ""
                jwtInfo = null
                var src = codecInput.text
                if (codecKind === "base64") {
                    if (direction === "enc") {
                        codecResult = DevLogic.base64Encode(src)
                    } else {
                        var b = DevLogic.base64Decode(src)
                        if (b.ok) codecResult = b.text
                        else { codecResult = ""; codecError = I18n.t("devtools.invalid_input") }
                    }
                } else if (codecKind === "url") {
                    var u = direction === "enc" ? DevLogic.urlEncode(src) : DevLogic.urlDecode(src)
                    if (u.ok) codecResult = u.text
                    else { codecResult = ""; codecError = I18n.t("devtools.invalid_input") }
                } else if (codecKind === "hex") {
                    if (direction === "enc") {
                        codecResult = DevLogic.hexEncode(src)
                    } else {
                        var h = DevLogic.hexDecode(src)
                        if (h.ok) codecResult = h.text
                        else { codecResult = ""; codecError = I18n.t("devtools.invalid_input") }
                    }
                } else if (codecKind === "jwt") {
                    var j = DevLogic.decodeJwt(src)
                    if (j.ok) {
                        jwtInfo = j
                        codecResult = "// Header\n" + j.headerJson + "\n\n// Payload\n" + j.payloadJson
                    } else {
                        codecResult = ""
                        codecError = I18n.t("devtools.invalid_jwt")
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                MiniChip { fill: true; label: "Base64"; active: codecPane.codecKind === "base64"; onClicked: { codecPane.codecKind = "base64"; codecPane.runCodec("enc") } }
                MiniChip { fill: true; label: "URL";    active: codecPane.codecKind === "url";    onClicked: { codecPane.codecKind = "url";    codecPane.runCodec("enc") } }
                MiniChip { fill: true; label: "Hex";    active: codecPane.codecKind === "hex";    onClicked: { codecPane.codecKind = "hex";    codecPane.runCodec("enc") } }
                MiniChip { fill: true; label: "JWT";    active: codecPane.codecKind === "jwt";    onClicked: { codecPane.codecKind = "jwt";    codecPane.runCodec("dec") } }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 82
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.width: Theme.hairline
                border.color: codecInput.activeFocus ? Theme.accent : Theme.softBorder
                clip: true

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 6
                    contentWidth: width
                    contentHeight: codecInput.implicitHeight
                    clip: true

                    TextArea {
                        id: codecInput
                        width: parent.width
                        color: Theme.text
                        placeholderTextColor: Theme.textMuted
                        placeholderText: codecPane.codecKind === "jwt"
                            ? I18n.t("devtools.jwt_placeholder")
                            : I18n.t("devtools.input_placeholder")
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        wrapMode: TextArea.WrapAnywhere
                        selectByMouse: true
                        background: null
                        onTextChanged: {
                            if (codecPane.codecKind === "jwt" && text.indexOf(".") > 0)
                                codecPane.runCodec("dec")
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 5
                MiniChip {
                    visible: codecPane.codecKind !== "jwt"
                    fill: true
                    label: I18n.t("devtools.encode")
                    active: true
                    onClicked: codecPane.runCodec("enc")
                }
                MiniChip {
                    fill: true
                    label: I18n.t("devtools.decode")
                    active: codecPane.codecKind === "jwt"
                    onClicked: codecPane.runCodec("dec")
                }
                MiniChip {
                    label: I18n.t("devtools.paste")
                    onClicked: {
                        var clip = String(Quickshell.clipboardText || "")
                        if (clip.length > 0) {
                            codecInput.text = clip
                            codecPane.runCodec(codecPane.codecKind === "jwt" ? "dec" : "enc")
                        }
                    }
                }
            }

            // JWT expiry banner
            Rectangle {
                visible: codecPane.jwtInfo !== null
                Layout.fillWidth: true
                implicitHeight: 26
                radius: 7
                color: {
                    var info = codecPane.jwtInfo
                    if (!info) return "transparent"
                    if (info.expStatus === "valid") return Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.16)
                    if (info.expStatus === "expired") return Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                    return Theme.glassCard
                }
                border.width: Theme.hairline
                border.color: {
                    var info = codecPane.jwtInfo
                    if (!info) return Theme.softBorder
                    if (info.expStatus === "valid") return Theme.accentGreen
                    if (info.expStatus === "expired") return Theme.accentRed
                    return Theme.softBorder
                }

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 12
                    elide: Text.ElideRight
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                    horizontalAlignment: Text.AlignHCenter
                    color: {
                        var info = codecPane.jwtInfo
                        if (!info) return Theme.text
                        if (info.expStatus === "valid") return Theme.accentGreen
                        if (info.expStatus === "expired") return Theme.accentRed
                        return Theme.textSub
                    }
                    text: {
                        var info = codecPane.jwtInfo
                        if (!info) return ""
                        var alg = info.alg !== "" ? (info.alg + " · ") : ""
                        if (info.expStatus === "valid") return alg + I18n.t("devtools.jwt_valid") + " (" + info.expText + ")"
                        if (info.expStatus === "expired") return alg + I18n.t("devtools.jwt_expired") + " (" + info.expText + ")"
                        return alg + I18n.t("devtools.jwt_no_exp")
                    }
                }
            }

            Text {
                visible: codecPane.codecError.length > 0
                Layout.fillWidth: true
                text: codecPane.codecError
                color: Theme.accentRed
                font.family: Theme.fontUi
                font.pixelSize: 10
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 148
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.width: Theme.hairline
                border.color: Theme.softBorder
                clip: true

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 6
                    contentWidth: width
                    contentHeight: codecOut.implicitHeight
                    clip: true

                    TextEdit {
                        id: codecOut
                        width: parent.width
                        readOnly: true
                        selectByMouse: true
                        text: codecPane.codecResult
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        wrapMode: TextEdit.WrapAnywhere
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                MiniChip {
                    label: root.copiedBadge === "codec" ? I18n.t("devtools.copied") : I18n.t("devtools.copy_result")
                    active: root.copiedBadge === "codec"
                    onClicked: root.copyText(codecPane.codecResult, "codec")
                }
            }
        }

        // =====================================================================
        // 2. GENERATOR (Password 8-64 + Entropy + UUID v4)
        // =====================================================================
        ColumnLayout {
            id: genPane
            visible: root.mode === "gen"
            Layout.fillWidth: true
            spacing: 8

            property int pwdLen: 20
            property bool useUpper: true
            property bool useLower: true
            property bool useDigits: true
            property bool useSymbols: true
            property string pwdValue: DevLogic.generatePassword(20, { upper: true, lower: true, digits: true, symbols: true })
            property string uuidValue: DevLogic.generateUuidV4()

            readonly property int entropyBits: DevLogic.passwordEntropyBits(pwdLen, {
                upper: useUpper, lower: useLower, digits: useDigits, symbols: useSymbols
            })

            function regenPassword() {
                pwdValue = DevLogic.generatePassword(pwdLen, {
                    upper: useUpper, lower: useLower, digits: useDigits, symbols: useSymbols
                })
            }

            Text {
                text: I18n.t("devtools.password_title")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Math.max(44, pwdTxt.implicitHeight + 16)
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.width: Theme.hairline
                border.color: Theme.softBorder

                TextEdit {
                    id: pwdTxt
                    anchors.fill: parent
                    anchors.margins: 8
                    readOnly: true
                    selectByMouse: true
                    text: genPane.pwdValue
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    wrapMode: TextEdit.WrapAnywhere
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Text {
                    text: I18n.t("devtools.length") + ": " + genPane.pwdLen
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                }
                Slider {
                    Layout.fillWidth: true
                    from: 8; to: 64; stepSize: 1
                    value: genPane.pwdLen
                    onMoved: {
                        genPane.pwdLen = Math.round(value)
                        genPane.regenPassword()
                    }
                }
                Text {
                    text: genPane.entropyBits + " " + I18n.t("devtools.bits")
                    color: genPane.entropyBits >= 80 ? Theme.accentGreen
                        : (genPane.entropyBits >= 56 ? Theme.accent : Theme.accentRed)
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                MiniChip { fill: true; label: "A-Z"; active: genPane.useUpper;   onClicked: { genPane.useUpper = !genPane.useUpper; genPane.regenPassword() } }
                MiniChip { fill: true; label: "a-z"; active: genPane.useLower;   onClicked: { genPane.useLower = !genPane.useLower; genPane.regenPassword() } }
                MiniChip { fill: true; label: "0-9"; active: genPane.useDigits;  onClicked: { genPane.useDigits = !genPane.useDigits; genPane.regenPassword() } }
                MiniChip { fill: true; label: "!@#"; active: genPane.useSymbols; onClicked: { genPane.useSymbols = !genPane.useSymbols; genPane.regenPassword() } }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                MiniChip { fill: true; label: I18n.t("devtools.regenerate"); onClicked: genPane.regenPassword() }
                MiniChip {
                    fill: true
                    label: root.copiedBadge === "pwd" ? I18n.t("devtools.copied") : I18n.t("devtools.copy_result")
                    active: true
                    onClicked: root.copyText(genPane.pwdValue, "pwd")
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.hairline
                color: Theme.softBorder
            }

            Text {
                text: "UUID v4"
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 34
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.width: Theme.hairline
                border.color: Theme.softBorder

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 12
                    text: genPane.uuidValue
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                MiniChip { fill: true; label: I18n.t("devtools.new_uuid"); onClicked: genPane.uuidValue = DevLogic.generateUuidV4() }
                MiniChip {
                    fill: true
                    label: root.copiedBadge === "uuid" ? I18n.t("devtools.copied") : I18n.t("devtools.copy_result")
                    active: true
                    onClicked: root.copyText(genPane.uuidValue, "uuid")
                }
            }
        }

        // =====================================================================
        // 3. REGEX · DIFF
        // =====================================================================
        ColumnLayout {
            id: rdPane
            visible: root.mode === "regex"
            Layout.fillWidth: true
            spacing: 7

            property string subMode: "regex" // "regex" | "diff"
            property bool flagG: true
            property bool flagI: false
            property bool flagM: true

            readonly property string regexFlags: (flagG ? "g" : "") + (flagI ? "i" : "") + (flagM ? "m" : "")
            readonly property var regexResult: subMode === "regex"
                ? DevLogic.testRegex(rxPattern.text, regexFlags, rxInput.text, String(Theme.accent))
                : ({ ok: true, count: 0, matches: [], html: "", error: "" })
            readonly property var diffResult: subMode === "diff"
                ? DevLogic.diffLines(diffFieldA.text, diffFieldB.text)
                : ({ added: 0, removed: 0, unchanged: 0, lines: [] })

            RowLayout {
                Layout.fillWidth: true
                spacing: 5
                MiniChip { fill: true; label: "Regex"; active: rdPane.subMode === "regex"; onClicked: rdPane.subMode = "regex" }
                MiniChip { fill: true; label: "Diff";  active: rdPane.subMode === "diff";  onClicked: rdPane.subMode = "diff" }
            }

            // ---- Regex Sub-panel ----
            ColumnLayout {
                visible: rdPane.subMode === "regex"
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    TextField {
                        id: rxPattern
                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        color: Theme.text
                        placeholderTextColor: Theme.textMuted
                        placeholderText: I18n.t("devtools.regex_pattern")
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        selectByMouse: true
                        background: Rectangle {
                            radius: Theme.radiusSm
                            color: Theme.glassCard
                            border.width: Theme.hairline
                            border.color: rxPattern.activeFocus ? Theme.accent : Theme.softBorder
                        }
                    }
                    MiniChip { label: "g"; active: rdPane.flagG; onClicked: rdPane.flagG = !rdPane.flagG }
                    MiniChip { label: "i"; active: rdPane.flagI; onClicked: rdPane.flagI = !rdPane.flagI }
                    MiniChip { label: "m"; active: rdPane.flagM; onClicked: rdPane.flagM = !rdPane.flagM }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 84
                    radius: Theme.radiusSm
                    color: Theme.glassCard
                    border.width: Theme.hairline
                    border.color: rxInput.activeFocus ? Theme.accent : Theme.softBorder
                    clip: true

                    Flickable {
                        anchors.fill: parent
                        anchors.margins: 6
                        contentWidth: width
                        contentHeight: rxInput.implicitHeight
                        clip: true
                        TextArea {
                            id: rxInput
                            width: parent.width
                            color: Theme.text
                            placeholderTextColor: Theme.textMuted
                            placeholderText: I18n.t("devtools.regex_sample")
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            wrapMode: TextArea.WrapAnywhere
                            selectByMouse: true
                            background: null
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: rdPane.regexResult.ok
                        ? I18n.t("devtools.matches_count", { count: rdPane.regexResult.count })
                        : rdPane.regexResult.error
                    color: rdPane.regexResult.ok ? Theme.textSub : Theme.accentRed
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 112
                    radius: Theme.radiusSm
                    color: Theme.glassCard
                    border.width: Theme.hairline
                    border.color: Theme.softBorder
                    clip: true

                    Flickable {
                        anchors.fill: parent
                        anchors.margins: 6
                        contentWidth: width
                        contentHeight: rxPreview.implicitHeight
                        clip: true
                        Text {
                            id: rxPreview
                            width: parent.width
                            textFormat: Text.RichText
                            text: rdPane.regexResult.html
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            wrapMode: Text.WrapAnywhere
                        }
                    }
                }
            }

            // ---- Diff Sub-panel ----
            ColumnLayout {
                visible: rdPane.subMode === "diff"
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    MiniChip {
                        fill: true
                        label: I18n.t("devtools.paste_a")
                        onClicked: diffFieldA.text = String(Quickshell.clipboardText || "")
                    }
                    MiniChip {
                        fill: true
                        label: I18n.t("devtools.paste_b")
                        onClicked: diffFieldB.text = String(Quickshell.clipboardText || "")
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 72
                        radius: Theme.radiusSm
                        color: Theme.glassCard
                        border.width: Theme.hairline
                        border.color: diffFieldA.activeFocus ? Theme.accent : Theme.softBorder
                        clip: true
                        Flickable {
                            anchors.fill: parent; anchors.margins: 5
                            contentWidth: width; contentHeight: diffFieldA.implicitHeight; clip: true
                            TextArea {
                                id: diffFieldA
                                width: parent.width
                                color: Theme.text; placeholderTextColor: Theme.textMuted
                                placeholderText: "A"
                                font.family: Theme.fontMono; font.pixelSize: 10
                                wrapMode: TextArea.WrapAnywhere; selectByMouse: true; background: null
                            }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 72
                        radius: Theme.radiusSm
                        color: Theme.glassCard
                        border.width: Theme.hairline
                        border.color: diffFieldB.activeFocus ? Theme.accent : Theme.softBorder
                        clip: true
                        Flickable {
                            anchors.fill: parent; anchors.margins: 5
                            contentWidth: width; contentHeight: diffFieldB.implicitHeight; clip: true
                            TextArea {
                                id: diffFieldB
                                width: parent.width
                                color: Theme.text; placeholderTextColor: Theme.textMuted
                                placeholderText: "B"
                                font.family: Theme.fontMono; font.pixelSize: 10
                                wrapMode: TextArea.WrapAnywhere; selectByMouse: true; background: null
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: "+" + rdPane.diffResult.added + "  -" + rdPane.diffResult.removed + "  =" + rdPane.diffResult.unchanged
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 150
                    radius: Theme.radiusSm
                    color: Theme.glassCard
                    border.width: Theme.hairline
                    border.color: Theme.softBorder
                    clip: true

                    ListView {
                        anchors.fill: parent
                        anchors.margins: 4
                        clip: true
                        spacing: 1
                        model: rdPane.diffResult.lines
                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            height: Math.max(18, dTxt.implicitHeight + 2)
                            radius: 3
                            color: modelData.kind === "add"
                                ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.16)
                                : (modelData.kind === "del"
                                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                                    : "transparent")
                            Text {
                                id: dTxt
                                anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 4; anchors.rightMargin: 4
                                text: (modelData.kind === "add" ? "+ " : (modelData.kind === "del" ? "- " : "  ")) + modelData.text
                                color: modelData.kind === "add" ? Theme.accentGreen
                                    : (modelData.kind === "del" ? Theme.accentRed : Theme.textSub)
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                wrapMode: Text.WrapAnywhere
                            }
                        }
                    }
                }
            }
        }

        // =====================================================================
        // 4. CHMOD · CIDR
        // =====================================================================
        ColumnLayout {
            id: netPane
            visible: root.mode === "net"
            Layout.fillWidth: true
            spacing: 8

            property int chSp: 0
            property int chU: 7
            property int chG: 5
            property int chO: 5
            property bool _syncingChmod: false

            readonly property var chState: DevLogic.chmodFromBits(chSp, chU, chG, chO)
            readonly property var cidrInfo: DevLogic.calcCidr(cidrField.text)

            function syncChmodFields() {
                _syncingChmod = true
                var st = DevLogic.chmodFromBits(chSp, chU, chG, chO)
                octalField.text = st.octal
                symField.text = st.symbolic
                _syncingChmod = false
            }

            Text {
                text: "chmod"
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                TextField {
                    id: octalField
                    Layout.preferredWidth: 74
                    Layout.preferredHeight: 30
                    text: "755"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    font.bold: true
                    horizontalAlignment: Text.AlignHCenter
                    selectByMouse: true
                    background: Rectangle {
                        radius: Theme.radiusSm; color: Theme.glassCard
                        border.width: Theme.hairline
                        border.color: octalField.activeFocus ? Theme.accent : Theme.softBorder
                    }
                    onTextEdited: {
                        if (netPane._syncingChmod) return
                        var res = DevLogic.chmodFromOctal(text)
                        if (res.ok) {
                            netPane._syncingChmod = true
                            netPane.chSp = res.special; netPane.chU = res.u; netPane.chG = res.g; netPane.chO = res.o
                            symField.text = res.symbolic
                            netPane._syncingChmod = false
                        }
                    }
                }
                TextField {
                    id: symField
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    text: "rwxr-xr-x"
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    horizontalAlignment: Text.AlignHCenter
                    selectByMouse: true
                    background: Rectangle {
                        radius: Theme.radiusSm; color: Theme.glassCard
                        border.width: Theme.hairline
                        border.color: symField.activeFocus ? Theme.accent : Theme.softBorder
                    }
                    onTextEdited: {
                        if (netPane._syncingChmod) return
                        var res = DevLogic.chmodFromSymbolic(text)
                        if (res.ok) {
                            netPane._syncingChmod = true
                            netPane.chSp = res.special; netPane.chU = res.u; netPane.chG = res.g; netPane.chO = res.o
                            octalField.text = res.octal
                            netPane._syncingChmod = false
                        }
                    }
                }
                MiniChip {
                    label: root.copiedBadge === "chmod" ? I18n.t("devtools.copied") : "󰆏"
                    active: root.copiedBadge === "chmod"
                    onClicked: root.copyText("chmod " + netPane.chState.octal, "chmod")
                }
            }

            // 3x3 User/Group/Other permission toggles
            GridLayout {
                Layout.fillWidth: true
                columns: 4
                columnSpacing: 4
                rowSpacing: 4

                Text { text: I18n.t("devtools.chmod_user"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; Layout.preferredWidth: 52 }
                MiniChip { fill: true; label: "R"; active: (netPane.chU & 4) !== 0; onClicked: { netPane.chU ^= 4; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "W"; active: (netPane.chU & 2) !== 0; onClicked: { netPane.chU ^= 2; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "X"; active: (netPane.chU & 1) !== 0; onClicked: { netPane.chU ^= 1; netPane.syncChmodFields() } }

                Text { text: I18n.t("devtools.chmod_group"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; Layout.preferredWidth: 52 }
                MiniChip { fill: true; label: "R"; active: (netPane.chG & 4) !== 0; onClicked: { netPane.chG ^= 4; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "W"; active: (netPane.chG & 2) !== 0; onClicked: { netPane.chG ^= 2; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "X"; active: (netPane.chG & 1) !== 0; onClicked: { netPane.chG ^= 1; netPane.syncChmodFields() } }

                Text { text: I18n.t("devtools.chmod_other"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10; Layout.preferredWidth: 52 }
                MiniChip { fill: true; label: "R"; active: (netPane.chO & 4) !== 0; onClicked: { netPane.chO ^= 4; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "W"; active: (netPane.chO & 2) !== 0; onClicked: { netPane.chO ^= 2; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "X"; active: (netPane.chO & 1) !== 0; onClicked: { netPane.chO ^= 1; netPane.syncChmodFields() } }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                MiniChip { fill: true; label: "SUID";   active: (netPane.chSp & 4) !== 0; onClicked: { netPane.chSp ^= 4; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "SGID";   active: (netPane.chSp & 2) !== 0; onClicked: { netPane.chSp ^= 2; netPane.syncChmodFields() } }
                MiniChip { fill: true; label: "Sticky"; active: (netPane.chSp & 1) !== 0; onClicked: { netPane.chSp ^= 1; netPane.syncChmodFields() } }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.hairline
                color: Theme.softBorder
            }

            Text {
                text: "IPv4 CIDR"
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            TextField {
                id: cidrField
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                text: "192.168.1.10/24"
                color: Theme.text
                placeholderTextColor: Theme.textMuted
                placeholderText: "192.168.1.10/24"
                font.family: Theme.fontMono
                font.pixelSize: 11
                selectByMouse: true
                background: Rectangle {
                    radius: Theme.radiusSm; color: Theme.glassCard
                    border.width: Theme.hairline
                    border.color: cidrField.activeFocus ? Theme.accent : Theme.softBorder
                }
            }

            Text {
                visible: !netPane.cidrInfo.ok
                text: I18n.t("devtools.invalid_cidr")
                color: Theme.accentRed
                font.family: Theme.fontUi
                font.pixelSize: 10
            }

            Rectangle {
                visible: netPane.cidrInfo.ok
                Layout.fillWidth: true
                implicitHeight: cidrGrid.implicitHeight + 14
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.width: Theme.hairline
                border.color: Theme.softBorder

                GridLayout {
                    id: cidrGrid
                    anchors.fill: parent
                    anchors.margins: 7
                    columns: 2
                    columnSpacing: 8
                    rowSpacing: 4

                    Text { text: I18n.t("devtools.cidr_network"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10 }
                    Text { text: netPane.cidrInfo.ok ? netPane.cidrInfo.cidr : ""; color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 10; font.bold: true; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight }

                    Text { text: I18n.t("devtools.cidr_broadcast"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10 }
                    Text { text: netPane.cidrInfo.ok ? netPane.cidrInfo.broadcast : ""; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: 10; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight }

                    Text { text: I18n.t("devtools.cidr_mask"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10 }
                    Text { text: netPane.cidrInfo.ok ? netPane.cidrInfo.netmask : ""; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: 10; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight }

                    Text { text: I18n.t("devtools.cidr_wildcard"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10 }
                    Text { text: netPane.cidrInfo.ok ? netPane.cidrInfo.wildcard : ""; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: 10; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight }

                    Text { text: I18n.t("devtools.cidr_range"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10 }
                    Text { text: netPane.cidrInfo.ok ? (netPane.cidrInfo.firstHost + " – " + netPane.cidrInfo.lastHost) : ""; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: 10; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight; elide: Text.ElideMiddle }

                    Text { text: I18n.t("devtools.cidr_hosts"); color: Theme.textSub; font.family: Theme.fontUi; font.pixelSize: 10 }
                    Text { text: netPane.cidrInfo.ok ? String(netPane.cidrInfo.usableHosts) : ""; color: Theme.accentGreen; font.family: Theme.fontMono; font.pixelSize: 10; font.bold: true; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight }
                }
            }
        }
    }
}
