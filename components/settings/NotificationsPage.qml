import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."
import "../NotificationAppearance.js" as NotificationAppearance

// ============================================================================
// NotificationsPage — сторінка «Сповіщення» в Control Center.
//
// Керує лише зовнішнім виглядом і поведінкою тостів через існуючий Config
// (Config.Notifications.* → settings.json, mergeDefaults/setProp). Не створює
// другий NotificationServer і не змінює семантику сповіщень.
// Живий передпросмотр використовує той самий NotificationToastCard, що й
// справжні тости, тому зміни стилю/розміру/позиції видно одразу.
// ============================================================================
Item {
    id: notificationsRoot
    anchors.fill: parent
    Layout.fillWidth: true
    Layout.fillHeight: true

    readonly property var styleOptions: [
        { key: "colorif", label: "Colorif", hint: "Кольори й градієнти теми" },
        { key: "glass",   label: "Glass",   hint: "Напівпрозоре скло" },
        { key: "minimal", label: "Minimal", hint: "Компактний мінімалізм" },
        { key: "solid",   label: "Solid",   hint: "Щільний контраст" }
    ]
    readonly property var positionOptions: [
        { key: "top-left",     label: "Верхній лівий" },
        { key: "top-right",    label: "Верхній правий" },
        { key: "bottom-left",  label: "Нижній лівий" },
        { key: "bottom-right", label: "Нижній правий" }
    ]
    readonly property var sizeOptions: [
        { key: "compact", label: "Compact", hint: "11 / 10 px" },
        { key: "normal",  label: "Normal",  hint: "12 / 11 px" },
        { key: "large",   label: "Large",   hint: "13 / 12 px" }
    ]

    readonly property string previewPos: NotificationAppearance.normalizePosition(Config.notificationsPosition)
    readonly property bool previewTop: previewPos.indexOf("top") === 0
    readonly property bool previewLeft: previewPos.indexOf("left") >= 0
    property string previewNote: ""

    readonly property var previewInfo: ({
        appName: "Telegram",
        appIcon: "telegram",
        summary: "Нове повідомлення в QuickShellUA",
        body: "Це живий передпросмотр сповіщення. Змініть стиль, розмір, положення чи відступи — картка оновиться одразу. Довший текст можна розгорнути кнопкою «Показати повністю» або кліком по картці, щоб перевірити читабельність і поведінку розгортання.",
        timeText: "12:30",
        urgency: 1,
        actions: [
            { identifier: "default", text: "Відкрити" },
            { identifier: "reply", text: "Відповісти" }
        ]
    })

    function resetAppearance() {
        var d = Config.defaults.Notifications
        var keys = ["style", "position", "size", "duration", "gap", "maxVisible", "margin"]
        for (var i = 0; i < keys.length; ++i)
            Config.setProp("Notifications." + keys[i], d[keys[i]])
    }

    function swatchBase(key) {
        if (key === "glass")
            return Qt.rgba(Theme.mixBgSurfDark.r, Theme.mixBgSurfDark.g, Theme.mixBgSurfDark.b,
                           Math.max(0.45, Math.min(0.72, 0.62 * Theme.glassOpacity)))
        if (key === "minimal")
            return Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b,
                           Math.min(0.94, Math.max(0.62, 0.86 * Theme.glassOpacity)))
        if (key === "solid")
            return Qt.rgba(Theme.bgMantle.r, Theme.bgMantle.g, Theme.bgMantle.b, 0.98)
        return "transparent"
    }

    function swatchBorder(key) {
        if (key === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)
        if (key === "glass")
            return Qt.rgba(Theme.borderHover.r, Theme.borderHover.g, Theme.borderHover.b, 0.72)
        if (key === "minimal")
            return Qt.rgba(Theme.cfgBorder.r, Theme.cfgBorder.g, Theme.cfgBorder.b, 0.34)
        return Theme.mixColor(Theme.cfgBorder, Theme.accent, 0.28)
    }

    function secondsLabel(ms) {
        var v = NotificationAppearance.clampDuration(ms)
        return (v / 1000).toFixed(1) + " с"
    }

    // ------------------------------------------------------------------
    // Перевикористовувані контроли (у стилі AnimationsPage/MediaPlayerPage)
    // ------------------------------------------------------------------
    component CardTitle: Text {
        color: Theme.textMuted
        font.pixelSize: 11
        font.bold: true
        font.family: Theme.fontMono
    }

    component ParamSlider: RowLayout {
        id: psRoot

        property string label: ""
        property real from: 0
        property real to: 100
        property real value: 0
        property string prop: ""
        property real step: 1
        property var format: null
        property bool enabled: true

        spacing: 10

        onValueChanged: Qt.callLater(function() { psCtrl.value = psRoot.value })

        Text {
            text: psRoot.label
            color: psRoot.enabled ? Theme.textSub : Theme.textMuted
            font.pixelSize: 12
            Layout.preferredWidth: 180
            elide: Text.ElideRight
        }

        Slider {
            id: psCtrl
            Layout.fillWidth: true
            from: psRoot.from
            to: psRoot.to
            stepSize: psRoot.step
            value: psRoot.value
            enabled: psRoot.enabled
            onMoved: {
                if (psRoot.prop.length > 0)
                    Config.setProp(psRoot.prop, Math.round(psCtrl.value))
            }

            background: Rectangle {
                x: psCtrl.leftPadding
                y: psCtrl.topPadding + psCtrl.availableHeight / 2 - height / 2
                width: psCtrl.availableWidth
                height: 6
                radius: 3
                color: psCtrl.enabled ? Theme.bgSurface : Theme.textMuted

                Rectangle {
                    width: psCtrl.visualPosition * parent.width
                    height: parent.height
                    radius: 3
                    color: psCtrl.enabled ? Theme.accent : Theme.textMuted
                }
            }
            handle: Rectangle {
                x: psCtrl.leftPadding + psCtrl.visualPosition * (psCtrl.availableWidth - width)
                y: psCtrl.topPadding + psCtrl.availableHeight / 2 - height / 2
                implicitWidth: 16
                implicitHeight: 16
                radius: 8
                color: psCtrl.pressed ? Theme.accentHover : Theme.text
                border.color: psCtrl.enabled ? Theme.accent : Theme.textMuted
                border.width: 2
            }
        }

        Text {
            text: psRoot.format
                ? String(psRoot.format(psRoot.value))
                : String(Math.round(psRoot.value))
            color: psRoot.enabled ? Theme.textSub : Theme.textMuted
            font.pixelSize: 11
            font.family: Theme.fontMono
            horizontalAlignment: Text.AlignRight
            Layout.preferredWidth: 66
            elide: Text.ElideRight
        }
    }

    component SwitchRow: Rectangle {
        id: sw

        property string label: ""
        property string hint: ""
        property bool value: false

        signal toggled()

        Layout.fillWidth: true
        implicitHeight: sw.hint.length > 0 ? 52 : 42
        radius: Theme.radiusSm
        color: swMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
        border.color: swMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder
        border.width: 1

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 10
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: sw.label
                    color: Theme.text
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
                Text {
                    Layout.fillWidth: true
                    visible: sw.hint.length > 0
                    text: sw.hint
                    color: Theme.textMuted
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 40
                implicitHeight: 22
                radius: 11
                color: sw.value ? Theme.accent : Theme.bgSurface
                border.color: sw.value ? Theme.accent : Theme.glassBorder
                border.width: 1

                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                Rectangle {
                    width: 16
                    height: 16
                    radius: 8
                    anchors.verticalCenter: parent.verticalCenter
                    x: sw.value ? parent.width - width - 3 : 3
                    color: sw.value ? Theme.textDark : Theme.textSub

                    Behavior on x { NumberAnimation { duration: Theme.animFast } }
                }
            }
        }

        MouseArea {
            id: swMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: sw.toggled()
        }
    }

    // ====================== Сторінка ======================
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

            // --- Заголовок ---
            Text {
                text: "Сповіщення"
                color: Theme.text
                font.pixelSize: 22
                font.bold: true
                font.family: Theme.fontMono
            }
            Text {
                Layout.fillWidth: true
                text: "Історія та спливаючі сповіщення. Увесь вигляд походить від активної теми Colorif і зберігається в settings.json."
                color: Theme.textSub
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }

            // ============================================================
            // ЖИВИЙ ПЕРЕДПРОСМОТР
            // ============================================================
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: previewCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                ColumnLayout {
                    id: previewCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        CardTitle { text: "ЖИВИЙ ПЕРЕДПРОСМОТР" }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: "Тема: " + Theme.activeThemeName
                                + (Theme.cfgGradientEnabled ? " · градієнт" : "")
                            color: Theme.accent
                            font.pixelSize: 10
                            font.bold: true
                            font.family: Theme.fontMono
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 14

                        // Мінімальний макет екрана з панеллю QuickShellUA
                        Rectangle {
                            id: mockScreen
                            Layout.fillWidth: true
                            Layout.minimumWidth: 200
                            Layout.preferredHeight: Math.max(300, previewCard.height + 64)
                            radius: Theme.radiusMd
                            color: Theme.bgCrust
                            border.color: Theme.glassBorder
                            border.width: 1
                            clip: true

                            // Смужка панелі (горизонтальна)
                            Rectangle {
                                visible: PanelController.isHorizontal
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: PanelController.panelPosition === "top" ? parent.top : undefined
                                anchors.bottom: PanelController.panelPosition === "bottom" ? parent.bottom : undefined
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                anchors.topMargin: 8
                                anchors.bottomMargin: 8
                                height: 14
                                radius: 7
                                color: Theme.glassBg
                                border.color: Theme.glassBorder
                                border.width: 1
                            }

                            // Смужка панелі (вертикальна)
                            Rectangle {
                                visible: PanelController.isVertical
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                anchors.left: PanelController.panelPosition === "left" ? parent.left : undefined
                                anchors.right: PanelController.panelPosition === "right" ? parent.right : undefined
                                anchors.topMargin: 10
                                anchors.bottomMargin: 10
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                width: 16
                                radius: 8
                                color: Theme.glassBg
                                border.color: Theme.glassBorder
                                border.width: 1
                            }

                            NotificationToastCard {
                                id: previewCard
                                width: Math.min(NotificationAppearance.metrics(Config.notificationsSize).width,
                                                Math.max(180, mockScreen.width - 32
                                                         - (PanelController.isVertical ? 24 : 0)))
                                info: notificationsRoot.previewInfo
                                maxExpandedBodyHeight: 220

                                // Явні x/y замість динамічних anchors: перемикання
                                // кута не ламає прив'язки ширини/висоти.
                                x: notificationsRoot.previewLeft
                                    ? Math.max(6, Math.min(Config.notificationsMargin, 24))
                                      + (PanelController.panelPosition === "left" ? 24 : 0)
                                    : Math.max(6, mockScreen.width - width
                                        - Math.max(6, Math.min(Config.notificationsMargin, 24))
                                        - (PanelController.panelPosition === "right" ? 24 : 0))
                                y: notificationsRoot.previewTop
                                    ? Math.max(6, Math.min(Config.notificationsMargin, 24))
                                      + (PanelController.panelPosition === "top" ? 24 : 0)
                                    : Math.max(6, mockScreen.height - height
                                        - Math.max(6, Math.min(Config.notificationsMargin, 24))
                                        - (PanelController.panelPosition === "bottom" ? 24 : 0))

                                onActionInvoked: function(identifier) {
                                    notificationsRoot.previewNote =
                                        "Дія «" + identifier + "» (у передпросмотру не виконується)"
                                }
                                onDismissRequested: {
                                    previewCard.resetCard()
                                    notificationsRoot.previewNote = "Тост закрився б; передпросмотр згорнуто"
                                }
                            }
                        }

                        // Короткий підсумок поточних параметрів
                        ColumnLayout {
                            Layout.preferredWidth: 214
                            Layout.minimumWidth: 180
                            Layout.maximumWidth: 214
                            Layout.alignment: Qt.AlignTop
                            spacing: 7

                            CardTitle { text: "ПОТОЧНІ ПАРАМЕТРИ" }

                            Repeater {
                                model: [
                                    ["Стиль", NotificationAppearance.styleLabel(Config.notificationsStyle)],
                                    ["Розмір", NotificationAppearance.sizeLabel(Config.notificationsSize)],
                                    ["Положення", NotificationAppearance.positionLabel(Config.notificationsPosition)],
                                    ["Тривалість", notificationsRoot.secondsLabel(Config.notificationsDuration)],
                                    ["Проміжок", NotificationAppearance.clampGap(Config.notificationsGap) + " px"],
                                    ["Максимум", NotificationAppearance.clampMaxVisible(Config.notificationsMaxVisible) + " шт."],
                                    ["Відступ", NotificationAppearance.clampMargin(Config.notificationsMargin) + " px"]
                                ]

                                delegate: RowLayout {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Text {
                                        text: modelData[0]
                                        color: Theme.textMuted
                                        font.pixelSize: 10
                                        Layout.fillWidth: true
                                    }
                                    Text {
                                        text: modelData[1]
                                        color: Theme.text
                                        font.pixelSize: 10
                                        font.bold: true
                                        font.family: Theme.fontMono
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                visible: notificationsRoot.previewNote.length > 0
                                text: notificationsRoot.previewNote
                                color: Theme.accent
                                font.pixelSize: 9
                                font.family: Theme.fontMono
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: "Картка в передпросмотру інтерактивна: розгортання тексту та кнопки дій працюють так само, як у справжньому тості."
                                color: Theme.textMuted
                                font.pixelSize: 9
                                font.italic: true
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }
            }

            // ============================================================
            // СТИЛЬ ОФОРМЛЕННЯ
            // ============================================================
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: styleCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                ColumnLayout {
                    id: styleCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        CardTitle { text: "СТИЛЬ ОФОРМЛЕННЯ" }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: NotificationAppearance.styleLabel(Config.notificationsStyle)
                            color: Theme.accent
                            font.pixelSize: 10
                            font.bold: true
                            font.family: Theme.fontMono
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Repeater {
                            model: notificationsRoot.styleOptions

                            delegate: Rectangle {
                                id: styleCard
                                required property var modelData

                                readonly property bool active:
                                    NotificationAppearance.normalizeStyle(Config.notificationsStyle) === modelData.key

                                Layout.fillWidth: true
                                Layout.preferredHeight: 96
                                radius: Theme.radiusSm
                                color: styleMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                                border.color: active ? Theme.glassBorderFocus
                                    : (styleMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
                                border.width: active ? 2 : 1

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 7
                                    spacing: 4

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 38
                                        radius: 6
                                        color: notificationsRoot.swatchBase(styleCard.modelData.key)
                                        border.color: notificationsRoot.swatchBorder(styleCard.modelData.key)
                                        border.width: 1
                                        clip: true

                                        Rectangle {
                                            visible: styleCard.modelData.key === "colorif"
                                            anchors.fill: parent
                                            radius: 6
                                            gradient: Gradient {
                                                orientation: Gradient.Horizontal
                                                GradientStop {
                                                    position: 0.0
                                                    color: Theme.cfgGradientEnabled
                                                        ? Theme._gradIntensify(Theme.cfgGradientColor1, Theme.cfgGradientIntensity)
                                                        : Theme.mixColor(Theme.cfgBg, Theme.accent, 0.18)
                                                }
                                                GradientStop {
                                                    position: (Theme.cfgGradientEnabled
                                                        && String(Theme.cfgGradientColor3 || "") !== "") ? 0.5 : 1.0
                                                    color: (Theme.cfgGradientEnabled
                                                        && String(Theme.cfgGradientColor3 || "") !== "")
                                                        ? Theme._gradIntensify(Theme.cfgGradientColor3, Theme.cfgGradientIntensity)
                                                        : (Theme.cfgGradientEnabled
                                                            ? Theme._gradIntensify(Theme.cfgGradientColor2, Theme.cfgGradientIntensity)
                                                            : Theme.mixColor(Theme.cfgBg, Theme.accentSecondary, 0.18))
                                                }
                                                GradientStop {
                                                    position: 1.0
                                                    color: Theme.cfgGradientEnabled
                                                        ? Theme._gradIntensify(Theme.cfgGradientColor2, Theme.cfgGradientIntensity)
                                                        : Theme.mixColor(Theme.cfgBg, Theme.accentSecondary, 0.18)
                                                }
                                            }
                                        }

                                        Rectangle {
                                            visible: styleCard.modelData.key === "colorif"
                                            anchors.fill: parent
                                            radius: 6
                                            color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b,
                                                           Theme.cfgGradientEnabled ? 0.70 : 0.24)
                                        }

                                        Rectangle {
                                            visible: styleCard.modelData.key === "glass"
                                            anchors.fill: parent
                                            radius: 6
                                            gradient: Gradient {
                                                orientation: Gradient.Horizontal
                                                GradientStop {
                                                    position: 0.0
                                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g,
                                                                   Theme.accent.b, 0.16)
                                                }
                                                GradientStop { position: 1.0; color: "transparent" }
                                            }
                                        }

                                        Column {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 9
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 3

                                            Rectangle {
                                                width: 54
                                                height: 4
                                                radius: 2
                                                color: Theme.text
                                                opacity: 0.9
                                            }
                                            Rectangle {
                                                width: 78
                                                height: 3
                                                radius: 1.5
                                                color: Theme.textSub
                                                opacity: 0.7
                                            }
                                        }
                                    }

                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: styleCard.modelData.label
                                        color: styleCard.active ? Theme.text : Theme.textSub
                                        font.pixelSize: 10
                                        font.bold: styleCard.active
                                        font.family: Theme.fontMono
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignHCenter
                                        horizontalAlignment: Text.AlignHCenter
                                        text: styleCard.modelData.hint
                                        color: Theme.textMuted
                                        font.pixelSize: 8
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    id: styleMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Notifications.style", styleCard.modelData.key)
                                }
                            }
                        }
                    }
                }
            }

            // ============================================================
            // ПОЛОЖЕННЯ ТА РОЗМІР
            // ============================================================
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: placementCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                ColumnLayout {
                    id: placementCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    CardTitle { text: "ПОЛОЖЕННЯ НА ЕКРАНІ" }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Repeater {
                            model: notificationsRoot.positionOptions

                            delegate: Rectangle {
                                id: posCard
                                required property var modelData

                                readonly property bool active:
                                    NotificationAppearance.normalizePosition(Config.notificationsPosition) === modelData.key

                                Layout.fillWidth: true
                                Layout.preferredHeight: 58
                                radius: Theme.radiusSm
                                color: posMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                                border.color: active ? Theme.glassBorderFocus
                                    : (posMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
                                border.width: active ? 2 : 1

                                ColumnLayout {
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Rectangle {
                                        Layout.alignment: Qt.AlignHCenter
                                        width: 24
                                        height: 17
                                        radius: 4
                                        color: Theme.bgSurface
                                        border.color: posCard.active ? Theme.accent : Theme.glassBorder
                                        border.width: 1

                                        Rectangle {
                                            width: 7
                                            height: 7
                                            radius: 3.5
                                            color: posCard.active ? Theme.accent : Theme.textMuted
                                            anchors.top: posCard.modelData.key.indexOf("top") === 0 ? parent.top : undefined
                                            anchors.bottom: posCard.modelData.key.indexOf("bottom") === 0 ? parent.bottom : undefined
                                            anchors.left: posCard.modelData.key.indexOf("left") >= 0 ? parent.left : undefined
                                            anchors.right: posCard.modelData.key.indexOf("right") >= 0 ? parent.right : undefined
                                            anchors.topMargin: 2
                                            anchors.bottomMargin: 2
                                            anchors.leftMargin: 2
                                            anchors.rightMargin: 2
                                        }
                                    }

                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: posCard.modelData.label
                                        color: posCard.active ? Theme.text : Theme.textSub
                                        font.pixelSize: 10
                                        font.bold: posCard.active
                                    }
                                }

                                MouseArea {
                                    id: posMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Notifications.position", posCard.modelData.key)
                                }
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: "Тости з'являються на екрані панелі, тому коректно працюють на будь-якому моніторі та роздільності. Геометрія панелі QuickShellUA (зверху/знизу/ліворуч/праворуч) враховується автоматично."
                        color: Theme.textMuted
                        font.pixelSize: 9
                        font.italic: true
                        wrapMode: Text.WordWrap
                    }

                    CardTitle { text: "РОЗМІР" }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Repeater {
                            model: notificationsRoot.sizeOptions

                            delegate: Rectangle {
                                id: sizeCard
                                required property var modelData

                                readonly property bool active:
                                    NotificationAppearance.normalizeSize(Config.notificationsSize) === modelData.key

                                Layout.fillWidth: true
                                Layout.preferredHeight: 54
                                radius: Theme.radiusSm
                                color: sizeMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                                border.color: active ? Theme.glassBorderFocus
                                    : (sizeMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
                                border.width: active ? 2 : 1

                                ColumnLayout {
                                    anchors.centerIn: parent
                                    spacing: 1

                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: sizeCard.modelData.label
                                        color: sizeCard.active ? Theme.text : Theme.textSub
                                        font.pixelSize: 11
                                        font.bold: sizeCard.active
                                        font.family: Theme.fontMono
                                    }
                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: sizeCard.modelData.hint
                                        color: Theme.textMuted
                                        font.pixelSize: 8
                                    }
                                }

                                MouseArea {
                                    id: sizeMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.setProp("Notifications.size", sizeCard.modelData.key)
                                }
                            }
                        }
                    }
                }
            }

            // ============================================================
            // ПОВЕДІНКА ТА ВІДСТУПИ
            // ============================================================
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: behaviorCol.implicitHeight + 28
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.glassBorder
                border.width: 1

                ColumnLayout {
                    id: behaviorCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    CardTitle { text: "ПОВЕДІНКА" }

                    SwitchRow {
                        label: "Не турбувати"
                        hint: "Приховує спливаючі тости; сповіщення й далі накопичуються в історії"
                        value: Config.notificationsDnd
                        onToggled: Config.setProp("Notifications.dnd", !Config.notificationsDnd)
                    }

                    ParamSlider {
                        label: "Тривалість показу"
                        from: 1000; to: 30000; step: 500
                        value: NotificationAppearance.clampDuration(Config.notificationsDuration)
                        prop: "Notifications.duration"
                        format: function(v) { return notificationsRoot.secondsLabel(v) }
                    }

                    ParamSlider {
                        label: "Проміжок між тостами"
                        from: 0; to: 24; step: 1
                        value: NotificationAppearance.clampGap(Config.notificationsGap)
                        prop: "Notifications.gap"
                        format: function(v) { return Math.round(v) + " px" }
                    }

                    ParamSlider {
                        label: "Максимум одночасних тостів"
                        from: 1; to: 8; step: 1
                        value: NotificationAppearance.clampMaxVisible(Config.notificationsMaxVisible)
                        prop: "Notifications.maxVisible"
                        format: function(v) { return Math.round(v) + " шт." }
                    }

                    ParamSlider {
                        label: "Відступ від країв екрана"
                        from: 0; to: 48; step: 2
                        value: NotificationAppearance.clampMargin(Config.notificationsMargin)
                        prop: "Notifications.margin"
                        format: function(v) { return Math.round(v) + " px" }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: "Тривалість діє як максимальна: якщо застосунок задав коротший expire-timeout, використовується він. Розгорнутий або наведений тост не закривається автоматично. Висота стосу обмежується висотою екрана."
                        color: Theme.textMuted
                        font.pixelSize: 9
                        font.italic: true
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // --- Скидання зовнішнього вигляду ---
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    implicitWidth: resetRow.implicitWidth + 22
                    implicitHeight: 32
                    radius: Theme.radiusSm
                    color: resetMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface
                    border.color: resetMa.containsMouse ? Theme.glassBorderFocus : Theme.glassBorder
                    border.width: 1

                    RowLayout {
                        id: resetRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            text: "󰁯"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                        }
                        Text {
                            text: "Скинути вигляд до замовчування"
                            color: Theme.text
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }

                    MouseArea {
                        id: resetMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: notificationsRoot.resetAppearance()
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: "Скидає стиль, положення, розмір, тривалість, проміжок, максимум і відступ. Стан «Не турбувати» не змінюється."
                    color: Theme.textMuted
                    font.pixelSize: 9
                    font.italic: true
                    wrapMode: Text.WordWrap
                }
            }

            Item { Layout.fillHeight: true }
        }
    }
}
