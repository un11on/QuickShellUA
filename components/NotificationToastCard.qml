import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import "." // Theme, Config, NotificationAppearance.js-сусіди
import "NotificationAppearance.js" as NotificationAppearance

// ============================================================================
// NotificationToastCard — спільна картка сповіщення для тостів і живого
// передпросмотра в налаштуваннях.
//
// Візуальні пресети (Colorif / Glass / Minimal / Solid) будуються ВИКЛЮЧНО
// з Theme-токенів активної теми. Жодних фіксованих кольорів конкретних тем.
// Розмір (Compact / Normal / Large) змінює реальні розміри, шрифти й відступи.
// Компонент не володіє NotificationServer і не змінює семантику сповіщень:
// лише відображає переданий знімок і випромінює сигнали дій.
// ============================================================================
Rectangle {
    id: root
    objectName: "notificationToastCard"

    // Знімок сповіщення: appName, summary, body, appIcon, desktopEntry,
    // image, urgency, actions [{ identifier, text }], timeText.
    property var info: ({})

    // Переозначення для живого передпросмотра (порожньо = активний Config).
    property string styleOverride: ""
    property string sizeOverride: ""

    property bool showClose: true
    property int maxExpandedBodyHeight: 280
    // -1 = стандартний ліміт із метрик; інакше — обмеження висоти
    // зображення під поточний екран (передається з NotificationPopup).
    property int maxImageHeight: -1

    property bool expanded: false

    readonly property string styleKey: NotificationAppearance.normalizeStyle(
        styleOverride.length > 0 ? styleOverride : Config.notificationsStyle)
    readonly property string sizeKey: NotificationAppearance.normalizeSize(
        sizeOverride.length > 0 ? sizeOverride : Config.notificationsSize)
    readonly property var m: NotificationAppearance.metrics(root.sizeKey)

    readonly property string appName: String(info.appName || info.desktopEntry || "").trim()
    readonly property string summary: String(info.summary || "")
    readonly property string body: String(info.body || "")
    readonly property string timeText: String(info.timeText || "")
    readonly property string appIconSource: root.resolveIcon(info.appIcon || info.desktopEntry || "")
    readonly property string imageSource: root.resolveImage(info.image || "")
    readonly property bool critical: Number(info.urgency || 0) === 2
    readonly property var rawActions: {
        var a = info.actions
        return (a && typeof a.length === "number") ? a : []
    }

    // Дії з читабельними підписами: порожній текст default-дії → «Відкрити».
    readonly property var actionItems: {
        var out = []
        for (var i = 0; i < rawActions.length; ++i) {
            var a = rawActions[i]
            if (!a)
                continue
            var id = String(a.identifier || "")
            var label = String(a.text || "").trim()
            if (label.length === 0) {
                if (id === "default")
                    label = I18n.t("audiocontrolpopup.open")
                else if (id.length > 0)
                    label = id
                else
                    continue
            }
            out.push({ identifier: id, text: label })
        }
        return out
    }

    signal actionInvoked(string identifier)
    signal defaultActionRequested()
    signal dismissRequested()

    function resolveIcon(name) {
        var n = String(name || "").trim()
        if (n.length === 0)
            return ""
        if (n.charAt(0) === "/")
            return "file://" + n
        if (n.indexOf("file://") === 0 || n.indexOf("qrc:") === 0
                || n.indexOf("image://") === 0)
            return n
        var p = Quickshell.iconPath(n, true)
        if (!p)
            return ""
        return p.charAt(0) === "/" ? "file://" + p : p
    }

    function resolveImage(img) {
        var s = String(img || "").trim()
        if (s.length === 0)
            return ""
        if (s.indexOf("file://") === 0 || s.indexOf("http://") === 0
                || s.indexOf("https://") === 0 || s.indexOf("data:") === 0
                || s.indexOf("image://") === 0 || s.indexOf("qrc:") === 0)
            return s
        if (s.charAt(0) === "/")
            return "file://" + s
        var p = Quickshell.iconPath(s, true)
        if (p)
            return p.charAt(0) === "/" ? "file://" + p : p
        return s
    }

    function resetCard() {
        root.expanded = false
    }

    // ---------- Стилістичні токени з активної теми ----------
    readonly property int effPadX: styleKey === "minimal"
        ? Math.max(8, m.padX - 2) : m.padX
    readonly property int effPadY: styleKey === "minimal"
        ? Math.max(7, m.padY - 2) : m.padY
    readonly property int cardRadius: styleKey === "minimal"
        ? Math.min(m.radius, Theme.radiusMd)
        : (styleKey === "solid" ? Math.min(m.radius, 14) : m.radius)

    readonly property bool colorifGradient: styleKey === "colorif"
    readonly property bool hasThemeGradient: Theme.cfgGradientEnabled
    readonly property color colorifC1: Theme.cfgGradientEnabled
        ? Theme._gradIntensify(Theme.cfgGradientColor1, Theme.cfgGradientIntensity)
        : Theme.mixColor(Theme.cfgBg, Theme.accent, 0.18)
    readonly property color colorifC2: Theme.cfgGradientEnabled
        ? Theme._gradIntensify(Theme.cfgGradientColor2, Theme.cfgGradientIntensity)
        : Theme.mixColor(Theme.cfgBg, Theme.accentSecondary, 0.18)
    // Тематична вуаль: для градієнтних тем вона сильніша, щоб яскраві
    // градієнти (наприклад cyan/magenta) не знижували контраст тексту.
    readonly property real colorifScrimAlpha: Theme.cfgGradientEnabled ? 0.70 : 0.24
    readonly property color colorifC3: (Theme.cfgGradientEnabled
            && String(Theme.cfgGradientColor3 || "") !== "")
        ? Theme._gradIntensify(Theme.cfgGradientColor3, Theme.cfgGradientIntensity)
        : "transparent"
    readonly property bool colorifHasC3: Theme.cfgGradientEnabled
        && String(Theme.cfgGradientColor3 || "") !== ""

    readonly property color cardBgColor: {
        if (root.styleKey === "glass") {
            // Тематична основа скла (mixBgSurfDark) + прозорість із Theme.
            return Qt.rgba(Theme.mixBgSurfDark.r, Theme.mixBgSurfDark.g, Theme.mixBgSurfDark.b,
                           Math.max(0.45, Math.min(0.72, 0.62 * Theme.glassOpacity)))
        }
        if (root.styleKey === "minimal") {
            // Мінімалізм: спокійний майже щільний фон теми без градієнтів.
            return Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b,
                           Math.min(0.96, Math.max(0.80, 0.94 * Theme.glassOpacity)))
        }
        if (root.styleKey === "solid") {
            // Solid: повністю непрозорий щільний фон, без просвічування.
            return Theme.mixColor(Theme.cfgBg, Theme.cfgSurface, 0.25)
        }
        return "transparent"
    }

    readonly property color cardBorderColor: {
        if (root.styleKey === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)
        if (root.styleKey === "glass")
            return Qt.rgba(Theme.borderHover.r, Theme.borderHover.g, Theme.borderHover.b, 0.72)
        if (root.styleKey === "minimal")
            return Qt.rgba(Theme.cfgBorder.r, Theme.cfgBorder.g, Theme.cfgBorder.b, 0.45)
        return Theme.mixColor(Theme.cfgBorder, Theme.accent, 0.35)
    }

    readonly property color imageBorderColor: {
        if (root.styleKey === "minimal")
            return Qt.rgba(Theme.cfgBorder.r, Theme.cfgBorder.g, Theme.cfgBorder.b, 0.40)
        if (root.styleKey === "solid")
            return Theme.mixColor(Theme.cfgBorder, Theme.accent, 0.25)
        return Theme.glassBorder
    }

    readonly property color iconBoxColor: {
        if (root.styleKey === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
        if (root.styleKey === "glass")
            return Theme.glassCard
        if (root.styleKey === "minimal")
            return "transparent"
        return Theme.bgSurface
    }
    readonly property color iconBoxBorder: {
        if (root.styleKey === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.36)
        if (root.styleKey === "glass")
            return Theme.glassBorder
        if (root.styleKey === "minimal")
            return "transparent"
        return Theme.glassBorderHover
    }

    readonly property color actionBg: {
        if (root.styleKey === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
        if (root.styleKey === "glass")
            return Theme.glassCard
        if (root.styleKey === "minimal")
            return "transparent"
        return Theme.bgSurfaceHover
    }
    readonly property color actionBgHover: {
        if (root.styleKey === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
        if (root.styleKey === "glass")
            return Theme.glassCardHover
        if (root.styleKey === "minimal")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
        return Theme.bgSurfaceActive
    }
    readonly property color actionBorder: {
        if (root.styleKey === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42)
        if (root.styleKey === "glass")
            return Theme.glassBorder
        if (root.styleKey === "minimal")
            return "transparent"
        return Theme.glassBorderHover
    }
    readonly property color actionBorderHover: {
        if (root.styleKey === "colorif")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.75)
        if (root.styleKey === "glass")
            return Theme.glassBorderFocus
        if (root.styleKey === "minimal")
            return Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.4)
        return Theme.glassBorderFocus
    }
    readonly property color actionTextColor: root.styleKey === "solid"
        ? Theme.text : Theme.accent
    readonly property color actionTextHover: root.styleKey === "solid"
        ? Theme.accentHover : Theme.accentHover

    // Розмір preview зображення: обмежений тематичними метриками розміру,
    // висотою екрана та шириною картки. Сам Image із sourceSize не збільшує
    // маленькі зображення й зберігає пропорції великих.
    readonly property int imageCapWidth: Math.max(48,
        Math.min(root.m.imageMaxW,
                 Math.round(root.width - root.effPadX * 2)))
    readonly property int imageCapHeight: Math.max(48,
        Math.min(root.m.imageMaxH,
                 root.maxImageHeight > 0 ? root.maxImageHeight : root.m.imageMaxH))

    // Фактичний розмір preview: пропорції беруться з завантаженого Image,
    // а розмір обмежується cap-ами. Це також страхує від провайдерів
    // зображень (image://icon/...), які можуть повертати розмір більший
    // за sourceSize. Маленькі зображення не збільшуються (scale <= 1).
    readonly property real imageNaturalW: toastImage.implicitWidth
    readonly property real imageNaturalH: toastImage.implicitHeight
    readonly property real imageScale: (imageNaturalW > 0 && imageNaturalH > 0)
        ? Math.min(1, imageCapWidth / imageNaturalW, imageCapHeight / imageNaturalH)
        : 1
    readonly property int imageDisplayW: imageNaturalW > 0
        ? Math.max(1, Math.round(imageNaturalW * imageScale)) : 0
    readonly property int imageDisplayH: imageNaturalH > 0
        ? Math.max(1, Math.round(imageNaturalH * imageScale)) : 0

    readonly property bool canExpand: root.expanded
        || summaryCollapsed.truncated || bodyCollapsed.truncated

    // ---------- Геометрія ----------
    implicitWidth: m.width
    implicitHeight: contentCol.implicitHeight + effPadY * 2
    width: implicitWidth
    height: implicitHeight
    radius: cardRadius
    color: cardBgColor
    border.color: cardBorderColor
    border.width: 1
    clip: true

    HoverHandler { id: hoverHandler }
    readonly property bool hovered: hoverHandler.hovered

    // ---------- Фонові шари (усе — похідні від Theme) ----------
    // Colorif: градієнт активних кольорів/теми.
    Rectangle {
        anchors.fill: parent
        radius: root.cardRadius
        visible: root.colorifGradient
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: root.colorifC1 }
            GradientStop {
                position: root.colorifHasC3 ? 0.5 : 1.0
                color: root.colorifHasC3 ? root.colorifC3 : root.colorifC2
            }
            GradientStop { position: 1.0; color: root.colorifC2 }
        }
    }

    // Легка тематична вуаль для стабільної контрастності тексту на градієнті.
    Rectangle {
        anchors.fill: parent
        radius: root.cardRadius
        visible: root.colorifGradient
        color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b, root.colorifScrimAlpha)
    }

    // Glass: м'який акцентний відблиск і верхній highlight.
    Rectangle {
        anchors.fill: parent
        radius: root.cardRadius
        visible: root.styleKey === "glass"
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop {
                position: 0.0
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
            }
            GradientStop { position: 0.65; color: "transparent" }
            GradientStop { position: 1.0; color: "transparent" }
        }
    }
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: root.cardRadius * 0.6
        anchors.rightMargin: root.cardRadius * 0.6
        height: 1
        visible: root.styleKey === "glass" || root.styleKey === "colorif"
        color: Qt.rgba(Theme.borderHover.r, Theme.borderHover.g, Theme.borderHover.b, 0.35)
    }

    // Клік по вільній області картки розгортає/згортає довгий текст.
    // Кнопки дій, закриття та рядок розгортання розташовані вище й мають
    // власні MouseArea, тому їхні кліки сюди не доходять.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        hoverEnabled: false
        cursorShape: root.canExpand ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: if (root.canExpand) root.expanded = !root.expanded
    }

    // ---------- Вміст ----------
    ColumnLayout {
        id: contentCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: root.effPadX
        anchors.rightMargin: root.effPadX
        anchors.topMargin: root.effPadY
        spacing: root.m.gapInner

        // Верхній рядок: іконка застосунку + назва/час/заголовок + закриття.
        RowLayout {
            Layout.fillWidth: true
            spacing: root.m.headerGap

            Rectangle {
                Layout.preferredWidth: root.m.iconBox
                Layout.preferredHeight: root.m.iconBox
                Layout.alignment: Qt.AlignTop
                radius: root.styleKey === "minimal"
                    ? Theme.radiusSm - 2 : Theme.radiusSm
                color: root.iconBoxColor
                border.color: root.iconBoxBorder
                border.width: root.styleKey === "minimal" ? 0 : 1

                IconImage {
                    anchors.centerIn: parent
                    width: root.m.iconSize
                    height: root.m.iconSize
                    implicitSize: root.m.iconSize
                    visible: root.appIconSource.length > 0
                    source: root.appIconSource
                    asynchronous: true
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.appIconSource.length === 0
                    text: root.appName.length > 0
                        ? root.appName.charAt(0).toUpperCase() : "󰂚"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: Math.round(root.m.iconSize * 0.82)
                    font.bold: true
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                spacing: 1

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.appName.length > 0 ? root.appName : I18n.t("notificationtoastcard.notifications")
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.round(root.m.appFont)
                        font.bold: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }

                    Rectangle {
                        visible: root.critical
                        Layout.preferredWidth: 6
                        Layout.preferredHeight: 6
                        radius: 3
                        color: Theme.accentRed
                    }

                    Text {
                        visible: text.length > 0
                        text: root.timeText
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: Math.round(root.m.timeFont)
                        textFormat: Text.PlainText
                    }
                }

                Text {
                    id: summaryCollapsed
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.summary
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.round(root.m.titleFont)
                    font.bold: true
                    wrapMode: Text.WrapAnywhere
                    maximumLineCount: root.expanded ? 4 : 2
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }

            Rectangle {
                objectName: "toastCloseButton"
                visible: root.showClose
                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                Layout.alignment: Qt.AlignTop
                radius: Theme.radiusRound
                color: closeMa.containsMouse
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.22)
                    : "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "✕"
                    color: closeMa.containsMouse ? Theme.accentRed : Theme.textMuted
                    font.pixelSize: 9
                    font.bold: true
                }

                MouseArea {
                    id: closeMa
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.dismissRequested()
                }
            }
        }

        // Зображення/аватар: невеликий preview із збереженням пропорцій.
        // Маленькі зображення не розтягуються, великі масштабуються до
        // лімітів метрик розміру; для уведомлень без зображення місця немає.
        Rectangle {
            id: imageWrap
            objectName: "toastImagePreview"
            Layout.alignment: Qt.AlignLeft
            Layout.preferredWidth: visible ? root.imageDisplayW : 0
            Layout.preferredHeight: visible ? root.imageDisplayH : 0
            width: visible ? root.imageDisplayW : 0
            height: visible ? root.imageDisplayH : 0
            visible: root.imageSource.length > 0 && toastImage.status === Image.Ready
                && root.imageDisplayW > 0 && root.imageDisplayH > 0
            radius: Theme.radiusSm
            color: root.styleKey === "solid"
                ? Theme.bgSurface : Theme.glassCard
            border.color: root.imageBorderColor
            border.width: 1
            clip: true

            // Джерело з sourceSize: великі зображення масштабуються із
            // збереженням пропорцій, маленькі лишаються 1:1 (без розтягування).
            Image {
                id: toastImage
                width: implicitWidth
                height: implicitHeight
                visible: false
                asynchronous: true
                cache: false
                source: root.imageSource
                sourceSize.width: root.imageCapWidth
                sourceSize.height: root.imageCapHeight
            }

            // Маска для справжнього скруглення кутів зображення.
            Rectangle {
                id: previewMask
                anchors.fill: parent
                radius: imageWrap.radius
                color: "white"
                visible: false
                layer.enabled: visible
            }

            MultiEffect {
                anchors.fill: parent
                source: toastImage
                maskEnabled: true
                maskSource: previewMask
                maskThresholdMin: 0.0
                maskSpreadAtMin: 0.0
                maskThresholdMax: 1.0
                maskSpreadAtMax: 0.0
                autoPaddingEnabled: false
            }
        }

        // Текст: згорнутий (обрізка) / розгорнутий (повний, з прокруткою).
        Text {
            id: bodyCollapsed
            Layout.fillWidth: true
            visible: !root.expanded && text.length > 0
            text: root.body
            color: Theme.textSub
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: Math.round(root.m.bodyFont)
            wrapMode: Text.WrapAnywhere
            maximumLineCount: root.m.bodyLines
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }

        Item {
            Layout.fillWidth: true
            visible: root.expanded && root.body.length > 0
            Layout.preferredHeight: visible
                ? Math.min(fullBodyText.implicitHeight, root.maxExpandedBodyHeight)
                : 0
            clip: true

            Flickable {
                id: bodyFlick
                anchors.fill: parent
                contentWidth: width
                contentHeight: fullBodyText.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                clip: true

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                    contentItem: Rectangle {
                        implicitWidth: 3
                        radius: 2
                        color: Theme.accent
                        opacity: 0.5
                    }
                }

                Text {
                    id: fullBodyText
                    width: bodyFlick.width
                    text: root.body
                    color: Theme.textSub
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.round(root.m.bodyFont)
                    wrapMode: Text.WrapAnywhere
                    textFormat: Text.PlainText
                }
            }
        }

        // Дії сповіщення (якщо надані застосунком).
        Flow {
            id: actionsFlow
            Layout.fillWidth: true
            Layout.preferredHeight: visible ? implicitHeight : 0
            visible: root.actionItems.length > 0
            spacing: 6

            Repeater {
                model: root.actionItems

                delegate: Rectangle {
                    id: actionBtn
                    required property var modelData

                    implicitWidth: actionText.implicitWidth + root.m.actionPadX * 2
                    // Довга назва дії не виходить за межі картки: кнопка
                    // стискається до ширини Flow, текст обрізається з еліпсісом.
                    width: Math.min(implicitWidth, Math.max(72, actionsFlow.width))
                    implicitHeight: root.m.actionHeight
                    radius: Theme.radiusSm
                    color: actionMa.containsMouse ? root.actionBgHover : root.actionBg
                    border.color: actionMa.containsMouse ? root.actionBorderHover : root.actionBorder
                    border.width: root.styleKey === "minimal" ? 0 : 1

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                    Text {
                        id: actionText
                        anchors.centerIn: parent
                        width: Math.max(20, actionBtn.width - root.m.actionPadX * 2)
                        horizontalAlignment: Text.AlignHCenter
                        text: actionBtn.modelData.text
                        color: actionMa.containsMouse
                            ? root.actionTextHover : root.actionTextColor
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.round(root.m.actionFont)
                        font.bold: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }

                    MouseArea {
                        id: actionMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.actionInvoked(actionBtn.modelData.identifier)
                    }
                }
            }
        }

        // Розгортання довгого тексту.
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: visible ? expandRow.implicitHeight : 0
            visible: root.canExpand

            RowLayout {
                id: expandRow
                anchors.left: parent.left
                spacing: 4

                Text {
                    text: root.expanded ? I18n.t("notificationhistory.collapse") : I18n.t("notificationhistory.show_all")
                    color: Theme.accent
                    font.pixelSize: Math.round(root.m.actionFont)
                    font.bold: true
                    font.family: Theme.fontMono
                }
                Text {
                    text: root.expanded ? "󰅃" : "󰅀"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: Math.round(root.m.actionFont)
                }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.expanded = !root.expanded
            }
        }
    }
}
