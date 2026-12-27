import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."

// ============================================================================
// PanelPage — легка, сучасна й компактна сторінка налаштувань верхньої/бічної
// панелі QuickShellUA:
//   1. Заголовок із кнопкою «Скинути панель» у шапці.
//   2. Єдина компактна картка «Макет і вигляд» (Стиль, Щільність, Положення).
//   3. Інтерактивний конструктор «Live Bar Canvas + Inspector» (PanelConstructor).
//   4. Стиль індикатора робочих столів (5 візуальних міні-карток).
//   5. Геометрія у 2-колонковій сітці з pill-бейджами значень.
//   6. Компактне автоскриття та згортаний акордеон «Додаткові налаштування».
// ============================================================================
Item {
    id: panelRoot
    anchors.fill: parent
    Layout.fillWidth: true
    Layout.fillHeight: true

    readonly property int animMs: Theme.animEnabled ? 150 : 0
    property bool advExpanded: false

    // ============ Режими щільності (тільки геометрія/інтервали) ============
    function applyDensity(key) {
        var map = {
            "compact":  { height: 32, marginTop: 4,  marginLeft: 6,  marginRight: 6,  islandPadH: 8,  islandSpacing: 4,  blockSpacing: 6 },
            "normal":   { height: 40, marginTop: 6,  marginLeft: 10, marginRight: 10, islandPadH: 10, islandSpacing: 6,  blockSpacing: 8 },
            "spacious": { height: 48, marginTop: 10, marginLeft: 16, marginRight: 16, islandPadH: 14, islandSpacing: 10, blockSpacing: 12 }
        }
        var v = map[key]
        if (!v) return
        for (var k in v)
            Config.setProp("Panel." + k, v[k])
        Config.setProp("Panel.density", key)
    }

    // Скидання параметрів панелі до значень за замовчуванням (100% сумісно з Config)
    function resetPanel() {
        var d = Config.defaults.Panel
        var keys = [
            "height", "marginTop", "marginLeft", "marginRight",
            "maxWidth", "density", "workspaceStyle",
            "position", "barStyle",
            "autoHide", "autoHideDelay", "autoHideShowDelay", "autoHideEdgeZone",
            "blockSpacing", "islandPadH", "islandSpacing"
        ]
        for (var i = 0; i < keys.length; ++i) {
            if (d[keys[i]] !== undefined)
                Config.setProp("Panel." + keys[i], d[keys[i]])
        }
        Config.setPanelLayout(Config.defaults.Panel.layout)
    }

    // ============ Компактний 2-рядковий слайдер для 2-колонкової сітки ============
    component CompactSlider: ColumnLayout {
        id: csRoot

        property string label: ""
        property real from: 0
        property real to: 100
        property real value: 0
        property string prop: ""
        property real step: 1
        property string unit: "px"
        property var format: null

        Layout.fillWidth: true
        spacing: 5

        onValueChanged: Qt.callLater(function() { csCtrl.value = csRoot.value })

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                Layout.fillWidth: true
                text: csRoot.label
                color: Theme.textSub
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
                elide: Text.ElideRight
            }

            Rectangle {
                height: 20
                width: Math.max(44, valTxt.implicitWidth + 14)
                radius: 10
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)

                Text {
                    id: valTxt
                    anchors.centerIn: parent
                    text: csRoot.format
                        ? String(csRoot.format(csRoot.value))
                        : (String(Math.round(csRoot.value)) + (csRoot.unit ? (" " + csRoot.unit) : ""))
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                }
            }
        }

        Slider {
            id: csCtrl
            Layout.fillWidth: true
            Layout.preferredHeight: 20
            from: csRoot.from
            to: csRoot.to
            stepSize: csRoot.step
            value: csRoot.value
            onMoved: Config.setProp(csRoot.prop, csCtrl.value)

            background: Rectangle {
                x: csCtrl.leftPadding
                y: csCtrl.topPadding + csCtrl.availableHeight / 2 - height / 2
                width: csCtrl.availableWidth
                height: 5
                radius: 3
                color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.9)

                Rectangle {
                    width: csCtrl.visualPosition * parent.width
                    height: parent.height
                    radius: 3
                    color: Theme.accent
                }
            }
            handle: Rectangle {
                x: csCtrl.leftPadding + csCtrl.visualPosition * (csCtrl.availableWidth - width)
                y: csCtrl.topPadding + csCtrl.availableHeight / 2 - height / 2
                implicitWidth: 14
                implicitHeight: 14
                radius: 7
                color: csCtrl.pressed ? Theme.accentHover : Theme.text
                border.color: Theme.accent
                border.width: 2
            }
        }
    }

    // ============ Прев'ю стилю індикатора робочих столів ============
    component WorkspaceStylePreview: Row {
        id: preview

        property string style: "smart"
        property int activeIndex: 1
        property int occupiedLimit: 4

        spacing: 4

        Repeater {
            model: 5

            delegate: Item {
                id: cell
                required property int index

                readonly property bool active: index === preview.activeIndex
                readonly property bool occupied: !active && index < preview.occupiedLimit
                readonly property color stateColor: active
                    ? Theme.accent
                    : (occupied ? Theme.textSub : Theme.softBorder)

                width: preview.style === "segments" ? (active ? 14 : 10)
                    : preview.style === "bars" ? 7 : 13
                height: 20

                Rectangle {
                    visible: preview.style === "smart"
                    anchors.centerIn: parent
                    width: cell.active ? 13 : 11
                    height: 13
                    radius: 4
                    color: cell.active
                        ? Theme.accent
                        : (cell.occupied ? Theme.glassCardActive : "transparent")
                    border.color: cell.active ? Theme.accentHover : Theme.softBorder
                    border.width: 1
                }

                Text {
                    visible: preview.style === "smart"
                    anchors.centerIn: parent
                    text: String(cell.index + 1)
                    color: cell.active ? Theme.textDark : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 8
                    font.bold: true
                }

                Rectangle {
                    visible: preview.style === "dots"
                    anchors.centerIn: parent
                    width: cell.active ? 8 : (cell.occupied ? 6 : 5)
                    height: width
                    radius: width / 2
                    color: cell.stateColor
                }

                Rectangle {
                    visible: preview.style === "segments"
                    anchors.centerIn: parent
                    width: cell.active ? 14 : 10
                    height: 4
                    radius: 2
                    color: cell.stateColor
                }

                Rectangle {
                    visible: preview.style === "blocks"
                    anchors.centerIn: parent
                    width: cell.active ? 9 : 7
                    height: width
                    radius: 2
                    color: cell.stateColor
                }

                Rectangle {
                    visible: preview.style === "bars"
                    anchors.centerIn: parent
                    width: 3
                    height: cell.active ? 14 : (cell.occupied ? 10 : 7)
                    radius: 1
                    color: cell.stateColor
                }
            }
        }
    }

    // ====================== Сторінка ======================
    Flickable {
        id: pageScroll
        anchors.fill: parent
        contentHeight: contentCol.implicitHeight + 36
        clip: true
        interactive: !panelBuilder.isDragging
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
            y: 16
            width: pageScroll.width - 40
            spacing: 12

            // --- 1. Єдина легка шапка сторінки + ghost-кнопка скидання справа ---
            SettingsPageHeader {
                title: I18n.t("settingssidebar.panel")
                subtitle: I18n.t("settings.panelpage.top_panel_geometry_and_position")
                actionText: I18n.t("settings.panelpage.reset_panel")
                actionIcon: "󰜺"
                actionDanger: true
                onActionClicked: panelRoot.resetPanel()
            }

            // --- 2. Єдина компактна картка «Макет і вигляд» ---
            Rectangle {
                id: layoutLookCard
                Layout.fillWidth: true
                Layout.preferredHeight: layoutLookCol.implicitHeight + 24
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                ColumnLayout {
                    id: layoutLookCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 10

                    Text {
                        text: I18n.t("settings.panelpage.layout_and_appearance")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.bold: true
                        font.letterSpacing: 0.4
                    }

                    // Рядок A: Стиль панелі + Щільність у компактних сегментах
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 16

                        // Стиль (Острівці / Суцільна)
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 2
                            spacing: 5

                            SettingsSearchAnchor { settingId: "panel.style" }

                            Text {
                                text: I18n.t("settings.panelpage.bar_style")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                radius: Theme.radiusSm
                                color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                                border.width: 1
                                border.color: Theme.softBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 3
                                    spacing: 3

                                    Repeater {
                                        model: [
                                            { key: "islands", labelKey: "settings.panelpage.bar_style_islands", icon: "󰕮" },
                                            { key: "solid",   labelKey: "settings.panelpage.bar_style_solid",   icon: "󰪞" }
                                        ]

                                        delegate: Rectangle {
                                            id: styleSeg
                                            required property var modelData
                                            readonly property bool active: Config.panelBarStyle === modelData.key

                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 5
                                            color: active
                                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                                : (styleMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                                            border.width: active ? 1 : 0
                                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)

                                            Behavior on color { ColorAnimation { duration: panelRoot.animMs } }

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 6

                                                Text {
                                                    text: styleSeg.modelData.icon
                                                    color: styleSeg.active ? Theme.accent : Theme.textMuted
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 13
                                                    anchors.verticalCenter: parent.verticalCenter
                                                }
                                                Text {
                                                    text: I18n.t(styleSeg.modelData.labelKey)
                                                    color: styleSeg.active ? Theme.text : Theme.textSub
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: 11
                                                    font.bold: styleSeg.active
                                                    anchors.verticalCenter: parent.verticalCenter
                                                }
                                            }

                                            MouseArea {
                                                id: styleMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: Config.setProp("Panel.barStyle", styleSeg.modelData.key)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Щільність (Компактний / Звичайний / Просторий)
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 3
                            spacing: 5

                            SettingsSearchAnchor { settingId: "panel.density" }

                            Text {
                                text: I18n.t("settings.panelpage.density_mode")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 11
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                radius: Theme.radiusSm
                                color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                                border.width: 1
                                border.color: Theme.softBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 3
                                    spacing: 3

                                    Repeater {
                                        model: [
                                            { key: "compact",  labelKey: "settings.panelpage.density_compact",  icon: "󰛁" },
                                            { key: "normal",   labelKey: "settings.panelpage.density_normal",   icon: "󰡨" },
                                            { key: "spacious", labelKey: "settings.panelpage.density_spacious", icon: "󰛂" }
                                        ]

                                        delegate: Rectangle {
                                            id: densSeg
                                            required property var modelData
                                            readonly property bool active: Config.panelDensity === modelData.key

                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 5
                                            color: active
                                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                                : (densMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                                            border.width: active ? 1 : 0
                                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)

                                            Behavior on color { ColorAnimation { duration: panelRoot.animMs } }

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 5

                                                Text {
                                                    text: densSeg.modelData.icon
                                                    color: densSeg.active ? Theme.accent : Theme.textMuted
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 12
                                                    anchors.verticalCenter: parent.verticalCenter
                                                }
                                                Text {
                                                    text: I18n.t(densSeg.modelData.labelKey)
                                                    color: densSeg.active ? Theme.text : Theme.textSub
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: 11
                                                    font.bold: densSeg.active
                                                    anchors.verticalCenter: parent.verticalCenter
                                                }
                                            }

                                            MouseArea {
                                                id: densMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: panelRoot.applyDensity(densSeg.modelData.key)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Тонкий розділювач
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.65)
                    }

                    // Рядок B: Положення панелі (Верх / Низ / Ліворуч / Праворуч) — по одній чистій іконці
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Text {
                            text: I18n.t("settings.panelpage.panel_position")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: Theme.radiusSm
                            color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                            border.width: 1
                            border.color: Theme.softBorder

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 3
                                spacing: 3

                                Repeater {
                                    model: [
                                        { key: "top",    labelKey: "settings.panelpage.top",    icon: "󰁝" },
                                        { key: "bottom", labelKey: "settings.panelpage.bottom", icon: "󰁅" },
                                        { key: "left",   labelKey: "settings.panelpage.left",   icon: "󰁍" },
                                        { key: "right",  labelKey: "settings.panelpage.right",  icon: "󰁔" }
                                    ]

                                    delegate: Rectangle {
                                        id: posSeg
                                        required property var modelData
                                        readonly property bool active: Config.panelPosition === modelData.key

                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: 5
                                        color: active
                                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                            : (posMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                                        border.width: active ? 1 : 0
                                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)

                                        Behavior on color { ColorAnimation { duration: panelRoot.animMs } }

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Text {
                                                text: posSeg.modelData.icon
                                                color: posSeg.active ? Theme.accent : Theme.textMuted
                                                font.family: Theme.fontMono
                                                font.pixelSize: 12
                                                anchors.verticalCenter: parent.verticalCenter
                                            }
                                            Text {
                                                text: I18n.t(posSeg.modelData.labelKey)
                                                color: posSeg.active ? Theme.text : Theme.textSub
                                                font.family: Theme.fontUi
                                                font.pixelSize: 11
                                                font.bold: posSeg.active
                                                anchors.verticalCenter: parent.verticalCenter
                                            }
                                        }

                                        MouseArea {
                                            id: posMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Config.setProp("Panel.position", posSeg.modelData.key)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // --- 3. Інтерактивний конструктор панелі (Live Bar Canvas + Inspector) ---
            PanelConstructor {
                id: panelBuilder
                Layout.fillWidth: true
                SettingsSearchAnchor { settingId: "panel.constructor" }
            }

            // --- 4. Стиль індикатора робочих столів (5 компактних візуальних міні-карток) ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: wsStyleCol.implicitHeight + 24
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                ColumnLayout {
                    id: wsStyleCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 10

                    SettingsSearchAnchor { settingId: "panel.workspaces" }

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            text: I18n.t("settings.panelpage.workspace_indicator_style")
                            color: Theme.textMuted
                            font.pixelSize: 10
                            font.bold: true
                            font.family: Theme.fontMono
                            font.letterSpacing: 0.4
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            font.family: Theme.fontUi
                            text: I18n.t("settings.panelpage.colors_opacity_and_accent_are_inherited_from")
                            color: Theme.textMuted
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Repeater {
                            model: [
                                { key: "smart",    labelKey: "settings.panelpage.workspace_smart",    hint: I18n.t("settings.panelpage.digits_occupied") },
                                { key: "dots",     labelKey: "settings.panelpage.workspace_dots",     hint: I18n.t("settings.panelpage.dots") },
                                { key: "segments", labelKey: "settings.panelpage.workspace_segments", hint: I18n.t("settings.panelpage.segments") },
                                { key: "blocks",   labelKey: "settings.panelpage.workspace_blocks",   hint: I18n.t("settings.panelpage.blocks") },
                                { key: "bars",     labelKey: "settings.panelpage.workspace_bars",     hint: I18n.t("settings.panelpage.bars") }
                            ]

                            delegate: Rectangle {
                                id: wsStyleCard
                                required property var modelData
                                readonly property bool active: Config.panelWorkspaceStyle === modelData.key

                                Layout.fillWidth: true
                                Layout.minimumWidth: 96
                                Layout.preferredHeight: 74
                                radius: Theme.radiusSm
                                color: active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                    : (wsStyleMa.containsMouse
                                        ? Theme.glassCardHover
                                        : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.42))
                                border.color: active
                                    ? Theme.accent
                                    : (wsStyleMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder)
                                border.width: active ? 1.5 : 1

                                Behavior on color { ColorAnimation { duration: panelRoot.animMs } }
                                Behavior on border.color { ColorAnimation { duration: panelRoot.animMs } }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 7
                                    spacing: 3

                                    Item {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 22

                                        WorkspaceStylePreview {
                                            anchors.centerIn: parent
                                            style: wsStyleCard.modelData.key
                                        }
                                    }

                                    Text {
                                        font.family: Theme.fontUi
                                        Layout.fillWidth: true
                                        text: I18n.t(wsStyleCard.modelData.labelKey)
                                        color: wsStyleCard.active ? Theme.text : Theme.textSub
                                        font.pixelSize: 10
                                        font.bold: wsStyleCard.active
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        font.family: Theme.fontUi
                                        Layout.fillWidth: true
                                        text: wsStyleCard.modelData.hint
                                        color: Theme.textMuted
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 9
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    id: wsStyleMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Panel.workspaceStyle", wsStyleCard.modelData.key)
                                }
                            }
                        }
                    }
                }
            }

            // --- 5. Геометрія: компактна 2-колонкова сітка з pill-бейджами ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: geoCol.implicitHeight + 24
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                ColumnLayout {
                    id: geoCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 10

                    SettingsSearchAnchor { settingId: "panel.geometry" }

                    Text {
                        text: I18n.t("settings.panelpage.geometry")
                        color: Theme.textMuted
                        font.pixelSize: 10
                        font.bold: true
                        font.family: Theme.fontMono
                        font.letterSpacing: 0.4
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 20
                        rowSpacing: 10

                        CompactSlider {
                            label: I18n.t("settings.panelpage.panel_height")
                            from: 24; to: 64
                            value: Config.panelHeight
                            prop: "Panel.height"
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.max_width")
                            from: 0; to: 2560; step: 40
                            value: Config.panelMaxWidth
                            prop: "Panel.maxWidth"
                            format: {
                                var _lang = I18n.language
                                return function(v) {
                                    return v > 0 ? (Math.round(v) + " px") : I18n.t("settings.mediaplayerpage.auto")
                                }
                            }
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.top_margin")
                            from: 0; to: 24
                            value: Config.panelMarginTop
                            prop: "Panel.marginTop"
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.left_margin")
                            from: 0; to: 40
                            value: Config.panelMarginLeft
                            prop: "Panel.marginLeft"
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.right_margin")
                            from: 0; to: 40
                            value: Config.panelMarginRight
                            prop: "Panel.marginRight"
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.padding_inside_islands")
                            from: 4; to: 24
                            value: Config.panelIslandPadH
                            prop: "Panel.islandPadH"
                        }
                    }
                }
            }

            // --- 6. Автоскриття панелі (компактна 1-рядкова картка, розкривається при вмиканні) ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: ahCol.implicitHeight + 22
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                ColumnLayout {
                    id: ahCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: "󰥔"
                            color: Config.panelAutoHide ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 16
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Text {
                                text: I18n.t("settings.panelpage.auto_hide_panel")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                            }
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.panelpage.hide_at_the_screen_edge_appear_under_the_cur")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        // Компактний перемикач
                        Rectangle {
                            width: 40
                            height: 22
                            radius: 11
                            color: Config.panelAutoHide
                                ? Theme.accent
                                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.9)
                            border.width: 1
                            border.color: Config.panelAutoHide ? Theme.accent : Theme.softBorder

                            Behavior on color { ColorAnimation { duration: panelRoot.animMs } }

                            Rectangle {
                                x: Config.panelAutoHide ? parent.width - width - 3 : 3
                                anchors.verticalCenter: parent.verticalCenter
                                width: 16
                                height: 16
                                radius: 8
                                color: Config.panelAutoHide ? Theme.textDark : Theme.textSub
                                Behavior on x { NumberAnimation { duration: panelRoot.animMs; easing.type: Easing.OutCubic } }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.setProp("Panel.autoHide", !Config.panelAutoHide)
                            }
                        }
                    }

                    GridLayout {
                        visible: Config.panelAutoHide
                        Layout.fillWidth: true
                        columns: 3
                        columnSpacing: 16
                        rowSpacing: 8

                        CompactSlider {
                            label: I18n.t("settings.panelpage.hide_delay_ms")
                            from: 0; to: 2000; step: 50
                            unit: "ms"
                            value: Config.panelAutoHideDelay
                            prop: "Panel.autoHideDelay"
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.show_delay_ms")
                            from: 0; to: 1000; step: 50
                            unit: "ms"
                            value: Config.panelAutoHideShowDelay
                            prop: "Panel.autoHideShowDelay"
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.edge_trigger_zone_pixels")
                            from: 0; to: 60; step: 2
                            unit: "px"
                            value: Config.panelAutoHideEdgeZone
                            prop: "Panel.autoHideEdgeZone"
                        }
                    }

                    Text {
                        font.family: Theme.fontUi
                        visible: Config.panelAutoHide
                        text: I18n.t("settings.panelpage.the_panel_will_not_hide_while_any_related_po")
                        color: Theme.textMuted
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        font.italic: true
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }
                }
            }

            // --- 7. Додаткові налаштування: акуратний згортаний акордеон ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: advCol.implicitHeight + 22
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: advHover.hovered ? Theme.glassBorderHover : Theme.softBorder
                border.width: 1

                Behavior on border.color { ColorAnimation { duration: panelRoot.animMs } }

                ColumnLayout {
                    id: advCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: panelRoot.advExpanded ? "󰅀" : "󰅂"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                        }

                        Text {
                            text: I18n.t("settings.panelpage.additional_settings")
                            SettingsSearchAnchor { settingId: "panel.extra,panel.clock" }
                            color: Theme.textMuted
                            font.pixelSize: 10
                            font.bold: true
                            font.family: Theme.fontMono
                            font.letterSpacing: 0.4
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            font.family: Theme.fontUi
                            text: panelRoot.advExpanded ? "" : I18n.t("settings.panelpage.backgrounds_and_rounding_spacing")
                            color: Theme.textMuted
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }

                        TapHandler {
                            onTapped: panelRoot.advExpanded = !panelRoot.advExpanded
                        }
                        HoverHandler {
                            id: advHover
                            cursorShape: Qt.PointingHandCursor
                        }
                    }

                    Text {
                        font.family: Theme.fontUi
                        visible: panelRoot.advExpanded
                        text: I18n.t("settings.panelpage.spacing_between_panel_blocks_and_inside_isla")
                        color: Theme.textMuted
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }

                    GridLayout {
                        visible: panelRoot.advExpanded
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 20
                        rowSpacing: 10

                        CompactSlider {
                            label: I18n.t("settings.panelpage.gap_right_block_ai")
                            from: 0; to: 32
                            value: Config.panelBlockSpacing
                            prop: "Panel.blockSpacing"
                        }

                        CompactSlider {
                            label: I18n.t("settings.panelpage.spacing_between_elements")
                            from: 0; to: 16
                            value: Config.panelIslandSpacing
                            prop: "Panel.islandSpacing"
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }
        }
    }
}
