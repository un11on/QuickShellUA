import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."
import "../widgets"

// CursorPage — settings tab for cursor theme discovery, preview, applying,
// safe local installation and the optional 10-theme collection.
Item {
    id: root

    property string selectedTheme: ""
    property int selectedSize: 24
    property string installPath: ""

    readonly property var themeList: CursorManager.themes
    readonly property var selectedThemeObj: CursorManager.themeById(root.selectedTheme)
    readonly property string selectedThemeName: {
        if (root.selectedTheme === "")
            return I18n.t("cursor.no_selection")
        if (root.selectedThemeObj)
            return String(root.selectedThemeObj.name || root.selectedThemeObj.id)
        return root.selectedTheme === "default" ? "Default" : root.selectedTheme
    }
    readonly property bool hasThemes: root.themeList.length > 0
    readonly property bool lowThemes: root.themeList.length < 3
    readonly property string statusLine: {
        if (CursorManager.applying)
            return I18n.t("cursor.applying")
        if (CursorManager.applyError !== "")
            return CursorManager.applyError
        return CursorManager.applyStatus
    }
    readonly property bool statusIsError: CursorManager.applyError !== ""
    readonly property string noteLine: CursorManager.applyWarning !== ""
        ? CursorManager.applyWarning + " · " + I18n.t("cursor.restart_note")
        : I18n.t("cursor.restart_note")
    readonly property real cardWidth: {
        var inner = Math.max(240, contentCol.width - 30)
        var cols = inner >= 660 ? 3 : (inner >= 420 ? 2 : 1)
        return Math.max(160, Math.floor((inner - 12 * (cols - 1)) / cols))
    }

    function syncSelection(preferConfig) {
        var wanted = preferConfig ? String(Config.cursorTheme || "") : root.selectedTheme
        if (wanted !== "" && (CursorManager.themeById(wanted) || wanted === "default")) {
            root.selectedTheme = wanted
        } else if (root.selectedTheme === "" || (!CursorManager.themeById(root.selectedTheme) && root.selectedTheme !== "default")) {
            root.selectedTheme = root.themeList.length > 0 ? String(root.themeList[0].id) : ""
        }
        var n = CursorManager.normalizeSize(Config.cursorSize)
        root.selectedSize = n > 0 ? n : 24
    }

    function themeTint(theme) {
        var palette = [Theme.accent, Theme.accentSecondary, Theme.accentSapphire, Theme.accentTeal,
                       Theme.accentPeach, Theme.accentPink]
        var text = String(theme && theme.id ? theme.id : "cursor")
        var h = 0
        for (var i = 0; i < text.length; ++i)
            h = (h * 31 + text.charCodeAt(i)) % palette.length
        return palette[Math.abs(h) % palette.length]
    }

    function collectionState(item) {
        if (CursorManager.isCollectionInstalled(item))
            return { status: "installed", progress: 1, message: "" }
        var st = CursorManager.collectionStateFor(item.key)
        if (st)
            return st
        return { status: "missing", progress: 0, message: "" }
    }

    function collectionStatusText(state) {
        if (!state)
            return I18n.t("cursor.status_missing")
        switch (state.status) {
        case "pending": return I18n.t("cursor.status_pending")
        case "checking": return I18n.t("cursor.status_checking")
        case "downloading": return I18n.t("cursor.status_downloading", { percent: Math.round((Number(state.progress) || 0) * 100) })
        case "verifying": return I18n.t("cursor.status_verifying")
        case "installing": return I18n.t("cursor.status_installing")
        case "done": return I18n.t("cursor.status_done")
        case "skipped": return I18n.t("cursor.status_skipped")
        case "failed": return I18n.t("cursor.status_failed")
        case "installed": return I18n.t("cursor.status_installed")
        default: return I18n.t("cursor.status_missing")
        }
    }

    function collectionStatusColor(state) {
        if (!state)
            return Theme.textMuted
        if (state.status === "done" || state.status === "installed")
            return Theme.accentGreen
        if (state.status === "skipped")
            return Theme.accentSapphire
        if (state.status === "failed")
            return Theme.accentRed
        if (state.status === "downloading" || state.status === "checking"
                || state.status === "verifying" || state.status === "installing")
            return Theme.accentYellow
        return Theme.textMuted
    }

    // ---------- Reusable visuals (same style as other settings pages) ----------
    component SectionTitle: Text {
        color: Theme.textMuted
        font.family: Theme.fontMono
        font.pixelSize: 10
        font.bold: true
        font.letterSpacing: 0.5
    }

    component InfoCard: Rectangle {
        id: card
        default property alias content: cardColumn.data
        property string title: ""

        Layout.fillWidth: true
        implicitHeight: cardColumn.implicitHeight + 30
        radius: Theme.radiusLg
        color: Theme.glassCard
        border.color: Theme.softBorder
        border.width: 1

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: parent.radius
            anchors.rightMargin: parent.radius
            height: 1
            color: Theme.topHighlight
        }

        ColumnLayout {
            id: cardColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 15
            spacing: 11

            SectionTitle {
                visible: card.title !== ""
                text: card.title
            }
        }
    }

    component SizePill: Rectangle {
        id: pill
        property int value: 24
        property bool selected: false
        signal picked()

        Layout.preferredWidth: 38
        Layout.preferredHeight: 28
        radius: 9
        color: pill.selected
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            : (pillMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface)
        border.color: pill.selected ? Theme.accent : (pillMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
        border.width: pill.selected ? 1.5 : 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        Text {
            anchors.centerIn: parent
            text: String(pill.value)
            color: pill.selected ? Theme.accent : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 10
            font.bold: pill.selected
        }

        MouseArea {
            id: pillMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.picked()
        }
    }

    component FormatBadge: Rectangle {
        id: badge
        property string label: ""
        property color tone: Theme.accent

        implicitWidth: badgeText.implicitWidth + 12
        implicitHeight: 17
        radius: 6
        color: Qt.rgba(badge.tone.r, badge.tone.g, badge.tone.b, 0.12)
        border.color: Qt.rgba(badge.tone.r, badge.tone.g, badge.tone.b, 0.30)
        border.width: 1

        Text {
            id: badgeText
            anchors.centerIn: parent
            text: badge.label
            color: badge.tone
            font.family: Theme.fontMono
            font.pixelSize: 8
            font.bold: true
        }
    }

    // ---------- State hooks ----------
    Component.onCompleted: root.syncSelection(true)

    Connections {
        target: CursorManager
        function onThemesChanged() { root.syncSelection(true) }
        function onPathPicked(path) { root.installPath = path }
    }

    Connections {
        target: Config
        function onCursorThemeChanged() {
            var value = String(Config.cursorTheme || "")
            if (value !== "" && (CursorManager.themeById(value) || value === "default"))
                root.selectedTheme = value
        }
        function onCursorSizeChanged() {
            var n = CursorManager.normalizeSize(Config.cursorSize)
            if (n > 0)
                root.selectedSize = n
        }
    }

    // ---------- Scrollable content ----------
    Flickable {
        id: pageScroll
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: actionBar.top
        anchors.bottomMargin: 8
        contentWidth: width
        contentHeight: contentCol.implicitHeight + 30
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
            width: Math.min(pageScroll.width - 48, 680)
            x: Math.round((pageScroll.width - width) * 0.5)
            y: 12
            spacing: Theme.spaceLg

            SettingsPageHeader {
                title: I18n.t("cursor.title")
                subtitle: I18n.t("cursor.description")
            }

            // ===== Low-theme offer =====
            Rectangle {
                Layout.fillWidth: true
                visible: root.lowThemes
                implicitHeight: offerRow.implicitHeight + 26
                radius: Theme.radiusLg
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42)
                border.width: 1

                RowLayout {
                    id: offerRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 13
                    spacing: 12

                    Text {
                        text: "󰍽"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 26
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3
                        Text {
                            text: I18n.t("cursor.low_themes_title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.bold: true
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("cursor.low_themes_text")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                    }
                    WidgetButton {
                        text: CursorManager.downloading
                            ? I18n.t("cursor.downloading_button")
                            : I18n.t("cursor.download_collection")
                        tone: "accent"
                        controlHeight: 34
                        enabled: !CursorManager.downloading && !CursorManager.applying && !CursorManager.installing
                        onClicked: CursorManager.downloadCollection()
                    }
                }
            }

            // ===== Installed themes =====
            InfoCard {
                id: themesCard
                SettingsSearchAnchor { settingId: "cursor.themes,cursor.size" }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.t("cursor.themes_section")
                        Layout.fillWidth: true
                    }
                    Text {
                        visible: CursorManager.scanning
                        text: I18n.t("cursor.scanning")
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                    Text {
                        visible: !CursorManager.scanning
                        text: I18n.t("cursor.found_count", { count: root.themeList.length })
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                    WidgetButton {
                        text: I18n.t("cursor.refresh")
                        controlHeight: 28
                        enabled: !CursorManager.scanning
                        onClicked: CursorManager.scan()
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: CursorManager.scanError !== ""
                    text: CursorManager.scanError
                    color: Theme.accentRed
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                Text {
                    Layout.fillWidth: true
                    visible: !root.hasThemes && !CursorManager.scanning && CursorManager.scanError === ""
                    text: I18n.t("cursor.empty_list")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 12
                    visible: root.themeList.length > 0

                    Repeater {
                        model: root.themeList

                        delegate: Rectangle {
                            id: themeCard
                            required property var modelData
                            readonly property bool selected: root.selectedTheme === modelData.id
                            readonly property bool previewReady: previewImage.status === Image.Ready && String(modelData.previewUrl || "") !== ""
                            readonly property color tint: root.themeTint(modelData)

                            width: root.cardWidth
                            height: 166
                            radius: Theme.radiusMd
                            color: selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                : (cardMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface)
                            border.color: selected ? Theme.accent : (cardMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
                            border.width: selected ? 1.5 : 1

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 9
                                spacing: 5

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 86
                                    radius: Theme.radiusSm
                                    color: Theme.bgMantle
                                    clip: true

                                    Image {
                                        id: previewImage
                                        anchors.fill: parent
                                        anchors.margins: 7
                                        source: String(themeCard.modelData.previewUrl || "")
                                        sourceSize.width: 96
                                        sourceSize.height: 96
                                        fillMode: Image.PreserveAspectFit
                                        asynchronous: true
                                        cache: false
                                        visible: status === Image.Ready
                                        mipmap: true
                                    }

                                    Canvas {
                                        id: fallbackCursor
                                        anchors.centerIn: parent
                                        width: 54
                                        height: 54
                                        visible: !themeCard.previewReady
                                        property color tint: themeCard.tint
                                        onTintChanged: requestPaint()
                                        onPaint: {
                                            var ctx = getContext("2d")
                                            ctx.clearRect(0, 0, width, height)
                                            ctx.save()
                                            ctx.translate(10, 3)
                                            ctx.beginPath()
                                            ctx.moveTo(0, 0)
                                            ctx.lineTo(0, 36)
                                            ctx.lineTo(9, 28)
                                            ctx.lineTo(15, 42)
                                            ctx.lineTo(22, 39)
                                            ctx.lineTo(16, 25)
                                            ctx.lineTo(28, 25)
                                            ctx.closePath()
                                            ctx.shadowColor = "rgba(0,0,0,0.35)"
                                            ctx.shadowBlur = 5
                                            ctx.shadowOffsetY = 2
                                            ctx.fillStyle = tint
                                            ctx.fill()
                                            ctx.shadowBlur = 0
                                            ctx.lineWidth = 1.5
                                            ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.55)
                                            ctx.stroke()
                                            ctx.restore()
                                        }
                                    }

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 6
                                        visible: themeCard.selected
                                        width: 20
                                        height: 20
                                        radius: 10
                                        color: Theme.accent
                                        Text {
                                            anchors.centerIn: parent
                                            text: "✓"
                                            color: Theme.textDark
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: String(themeCard.modelData.name || themeCard.modelData.id)
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.bold: true
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Repeater {
                                        model: Array.isArray(themeCard.modelData.formats) ? themeCard.modelData.formats : []

                                        delegate: FormatBadge {
                                            required property var modelData
                                            label: modelData === "hyprcursor" ? "Hyprcursor" : "XCursor"
                                            tone: modelData === "hyprcursor" ? Theme.accentSecondary : Theme.accentSapphire
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    Text {
                                        text: themeCard.modelData.source === "system"
                                            ? I18n.t("cursor.source_system") : I18n.t("cursor.source_user")
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 8
                                    }
                                }
                            }

                            MouseArea {
                                id: cardMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectedTheme = String(themeCard.modelData.id)
                            }
                        }
                    }
                }
            }

            // ===== Local install =====
            InfoCard {
                title: I18n.t("cursor.install_title")
                SettingsSearchAnchor { settingId: "cursor.install" }

                Text {
                    Layout.fillWidth: true
                    text: I18n.t("cursor.install_hint")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    WidgetTextField {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 36
                        placeholderText: I18n.t("cursor.install_placeholder")
                        text: root.installPath
                        onTextEdited: root.installPath = text
                    }
                    WidgetButton {
                        text: I18n.t("cursor.choose_archive")
                        controlHeight: 36
                        enabled: !CursorManager.picking && !CursorManager.installing && !CursorManager.downloading
                        onClicked: CursorManager.choosePath("archive")
                    }
                    WidgetButton {
                        text: I18n.t("cursor.choose_folder")
                        controlHeight: 36
                        enabled: !CursorManager.picking && !CursorManager.installing && !CursorManager.downloading
                        onClicked: CursorManager.choosePath("folder")
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    WidgetButton {
                        text: CursorManager.installing
                            ? I18n.t("cursor.installing")
                            : I18n.t("cursor.install_button")
                        tone: "accent"
                        controlHeight: 34
                        enabled: root.installPath.trim() !== "" && !CursorManager.installing
                                && !CursorManager.applying && !CursorManager.downloading
                        onClicked: CursorManager.installLocal(root.installPath)
                    }
                    Text {
                        Layout.fillWidth: true
                        text: CursorManager.installError !== "" ? CursorManager.installError : CursorManager.installStatus
                        color: CursorManager.installError !== "" ? Theme.accentRed : Theme.accentGreen
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        visible: text !== ""
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: CursorManager.pickError !== ""
                    text: CursorManager.pickError
                    color: Theme.accentRed
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }
            }

            // ===== Collection =====
            InfoCard {
                title: I18n.t("cursor.collection_title")

                Text {
                    Layout.fillWidth: true
                    text: I18n.t("cursor.collection_description")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: CursorManager.collectionMissingCount === 0
                            ? I18n.t("cursor.collection_all_installed")
                            : I18n.t("cursor.collection_missing", { count: CursorManager.collectionMissingCount })
                        color: CursorManager.collectionMissingCount === 0 ? Theme.accentGreen : Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.bold: true
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                    WidgetButton {
                        visible: CursorManager.collectionMissingCount > 0
                        text: CursorManager.downloading
                            ? I18n.t("cursor.downloading_button")
                            : I18n.t("cursor.download_collection")
                        tone: "accent"
                        controlHeight: 34
                        enabled: !CursorManager.downloading && !CursorManager.applying && !CursorManager.installing
                        onClicked: CursorManager.downloadCollection()
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    visible: CursorManager.downloading || CursorManager.downloadSummary !== ""
                    Layout.preferredHeight: 6
                    radius: 3
                    color: Theme.bgSurface
                    Rectangle {
                        width: Math.max(0, Math.min(1, CursorManager.downloadProgress)) * parent.width
                        height: parent.height
                        radius: parent.radius
                        color: CursorManager.downloadError !== "" ? Theme.accentRed : Theme.accent
                        Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: CursorManager.downloadSummary !== "" || CursorManager.downloadError !== ""
                    text: CursorManager.downloadError !== "" ? CursorManager.downloadError : CursorManager.downloadSummary
                    color: CursorManager.downloadError !== "" ? Theme.accentRed : Theme.textSub
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    Repeater {
                        model: CursorManager.collection

                        delegate: Rectangle {
                            id: collectionRow
                            required property var modelData
                            readonly property var itemState: root.collectionState(modelData)
                            readonly property color stateColor: root.collectionStatusColor(itemState)
                            readonly property bool activeDownload: !CursorManager.isCollectionInstalled(modelData)
                                && itemState && (itemState.status === "downloading" || itemState.status === "checking"
                                             || itemState.status === "verifying" || itemState.status === "installing")

                            Layout.fillWidth: true
                            implicitHeight: collectionCol.implicitHeight + 12
                            radius: Theme.radiusSm
                            color: Theme.bgSurface
                            border.color: Theme.softBorder
                            border.width: 1

                            ColumnLayout {
                                id: collectionCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 8
                                spacing: 3

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Text {
                                        Layout.fillWidth: true
                                        text: collectionRow.modelData.name
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.bold: true
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: root.collectionStatusText(collectionRow.itemState)
                                        color: collectionRow.stateColor
                                        font.family: Theme.fontMono
                                        font.pixelSize: 9
                                        font.bold: true
                                        horizontalAlignment: Text.AlignRight
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    visible: collectionRow.activeDownload
                                    Layout.preferredHeight: 3
                                    radius: 1.5
                                    color: Theme.bgMantle
                                    Rectangle {
                                        width: Math.max(0, Math.min(1, Number(collectionRow.itemState.progress) || 0)) * parent.width
                                        height: parent.height
                                        radius: parent.radius
                                        color: collectionRow.stateColor
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: collectionRow.itemState && collectionRow.itemState.status === "failed"
                                            && String(collectionRow.itemState.message || "") !== ""
                                    text: collectionRow.itemState && collectionRow.itemState.message ? String(collectionRow.itemState.message) : ""
                                    color: Theme.accentRed
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 9
                                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.preferredHeight: 8 }
        }
    }

    // ---------- Sticky action bar ----------
    Rectangle {
        id: actionBar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 12
        height: 92
        radius: Theme.radiusLg
        color: Theme.glassPopupSolid
        border.color: Theme.glassBorder
        border.width: 1

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: parent.radius
            anchors.rightMargin: parent.radius
            height: 1
            color: Theme.topHighlight
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 130
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: root.selectedThemeName
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                    font.bold: true
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
                Text {
                    Layout.fillWidth: true
                    visible: root.statusLine !== ""
                    text: root.statusLine
                    color: root.statusIsError ? Theme.accentRed : Theme.accent
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 10
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
                Text {
                    Layout.fillWidth: true
                    text: root.noteLine
                    color: CursorManager.applyWarning !== "" ? Theme.accentYellow : Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 9
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }
            }

            Row {
                spacing: 4
                Layout.alignment: Qt.AlignVCenter

                Repeater {
                    model: CursorManager.sizes
                    delegate: SizePill {
                        required property var modelData
                        value: modelData
                        selected: root.selectedSize === modelData
                        onPicked: root.selectedSize = modelData
                    }
                }
            }

            WidgetButton {
                text: CursorManager.applying ? I18n.t("cursor.applying_button") : I18n.t("cursor.apply_button")
                tone: "accent"
                controlHeight: 36
                enabled: root.selectedTheme !== "" && !CursorManager.applying
                        && !CursorManager.downloading && !CursorManager.installing
                onClicked: CursorManager.applyTheme(root.selectedTheme, root.selectedSize)
            }

            WidgetButton {
                text: I18n.t("cursor.reset_button")
                controlHeight: 36
                enabled: !CursorManager.applying && !CursorManager.installing && !CursorManager.downloading
                onClicked: CursorManager.resetToDefault()
            }
        }
    }
}
