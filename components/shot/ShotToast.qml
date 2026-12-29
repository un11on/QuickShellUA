import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."

// ============================================================================
// ShotToast — тост (4 с) після знімка, збереження, піпетки або QR-копіювання.
// Показує мініатюру, читабельний шлях (~/) і кнопки «Відкрити папку» / «Копіювати» / «Закріпити».
// ============================================================================
PanelWindow {
    id: toastWin

    signal pinRequested(string imagePath, int logicalW, int logicalH)
    signal saveRequested(string sourcePath)

    property bool shown: false
    property string mode: "shot" // "shot" | "color" | "message" | "ocr"
    property string titleText: ""
    property string subtitleText: ""
    property string thumbPath: ""
    property string savedPath: ""
    property string pinPath: ""
    property int logicalW: 0
    property int logicalH: 0
    property string colorHex: ""
    property string iconGlyph: "󰄀"
    property string ocrText: ""
    property string ocrInstallHint: ""

    visible: toastWin.shown
    color: "transparent"

    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    anchors {
        top: true
        right: true
    }

    margins {
        top: PanelController.isHorizontal ? (Config.panelHeight + Config.panelMarginTop + 14) : 16
        right: 16
    }

    implicitWidth: 420
    implicitHeight: Math.max(58, mainCol.implicitHeight + 20)

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qsua-shot-toast"
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    function _shortPath(p) {
        var s = String(p || "")
        if (s.length === 0) return ""
        var home = Quickshell.env("HOME") || ""
        if (home.length > 0 && s.indexOf(home + "/") === 0)
            return "~" + s.substring(home.length)
        return s
    }

    function showShot(info) {
        if (!info) return
        if (info.action === "error") {
            var failedOp = String(info.op || info.failedAction || "").trim().toLowerCase()
            var copyFailed = failedOp === "copy" || failedOp === "copy_and_save"
            var errTitle = copyFailed
                ? I18n.t("shot.toast_error_copy")
                : I18n.t("shot.toast_error_save")
            toastWin.showMessage("󰅚", errTitle, String(info.error || ""))
            return
        }
        toastWin.mode = "shot"
        var action = String(info.action || "copy")
        var dims = (info.physW && info.physH) ? (info.physW + "×" + info.physH) : ""
        var saved = String(info.savedPath || "")

        if (action === "save")
            toastWin.titleText = I18n.t("shot.toast_saved")
        else if (action === "copy_and_save")
            toastWin.titleText = I18n.t("shot.toast_copied_saved")
        else if (action === "pin")
            toastWin.titleText = I18n.t("shot.toast_pinned")
        else
            toastWin.titleText = I18n.t("shot.toast_copied")

        toastWin.savedPath = saved
        toastWin.pinPath = String(info.pinPath || "")
        toastWin.thumbPath = String(info.thumbPath || saved || info.pinPath || "")
        toastWin.subtitleText = saved.length > 0 ? toastWin._shortPath(saved) : dims
        toastWin.logicalW = Number(info.logicalW || 320)
        toastWin.logicalH = Number(info.logicalH || 200)
        toastWin.colorHex = ""
        toastWin.shown = true
        hideTimer.restart()
    }

    function showColor(hex, formattedValue) {
        toastWin.mode = "color"
        toastWin.colorHex = String(hex || "#89B4FA")
        toastWin.titleText = String(formattedValue || hex)
        toastWin.subtitleText = I18n.t("shot.toast_color_copied")
        toastWin.thumbPath = ""
        toastWin.savedPath = ""
        toastWin.pinPath = ""
        toastWin.shown = true
        hideTimer.restart()
    }

    function showMessage(icon, title, subtitle) {
        toastWin.mode = "message"
        toastWin.iconGlyph = String(icon || "󰄀")
        toastWin.titleText = String(title || "")
        toastWin.subtitleText = String(subtitle || "")
        toastWin.thumbPath = ""
        toastWin.savedPath = ""
        toastWin.pinPath = ""
        toastWin.colorHex = ""
        toastWin.ocrText = ""
        toastWin.ocrInstallHint = ""
        toastWin.shown = true
        hideTimer.restart()
    }

    function showOcr(info) {
        if (!info) return
        toastWin.mode = "ocr"
        toastWin.thumbPath = ""
        toastWin.savedPath = ""
        toastWin.pinPath = ""
        toastWin.colorHex = ""
        toastWin.ocrText = String(info.text || "")
        toastWin.ocrInstallHint = String(info.installHint || "")

        if (info.ok && toastWin.ocrText.length > 0) {
            toastWin.iconGlyph = "󰊄"
            toastWin.titleText = I18n.t("shot.ocr_copied_title", { count: toastWin.ocrText.length })
            var preview = toastWin.ocrText.replace(/\s+/g, " ").trim()
            if (preview.length > 110)
                preview = preview.substring(0, 107) + "…"
            toastWin.subtitleText = preview
        } else if (info.missing === "tesseract" || info.missing === "lang") {
            toastWin.iconGlyph = "󰅚"
            toastWin.titleText = info.missing === "tesseract"
                ? I18n.t("shot.ocr_missing_tesseract")
                : I18n.t("shot.ocr_missing_lang")
            toastWin.subtitleText = toastWin.ocrInstallHint
        } else if (info.ok && toastWin.ocrText.length === 0) {
            toastWin.iconGlyph = "󰊄"
            toastWin.titleText = I18n.t("shot.ocr_empty_title")
            toastWin.subtitleText = I18n.t("shot.ocr_empty_desc")
        } else {
            toastWin.iconGlyph = "󰅚"
            toastWin.titleText = I18n.t("shot.ocr_failed")
            toastWin.subtitleText = String(info.error || "")
        }
        toastWin.shown = true
        hideTimer.restart()
    }

    function hide() {
        hideTimer.stop()
        toastWin.shown = false
        toastWin.thumbPath = ""
    }

    Timer {
        id: hideTimer
        interval: 4200
        repeat: false
        onTriggered: {
            if (!toastHover.hovered)
                toastWin.hide()
            else
                restart()
        }
    }

    Rectangle {
        id: toastCard
        anchors.fill: parent
        radius: Theme.radiusMd
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.glassBorder

        HoverHandler {
            id: toastHover
            onHoveredChanged: {
                if (hovered) hideTimer.stop()
                else hideTimer.restart()
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: toastWin.hide()
        }

        ColumnLayout {
            id: mainCol
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                // Мініатюра знімка
                Rectangle {
                    visible: toastWin.mode === "shot" && toastWin.thumbPath.length > 0
                    Layout.preferredWidth: 56
                    Layout.preferredHeight: 38
                    radius: 6
                    color: Theme.bgSurface
                    border.width: 1
                    border.color: Theme.softBorder
                    clip: true

                    Image {
                        anchors.fill: parent
                        source: toastWin.shown && toastWin.thumbPath.length > 0
                            ? ("file://" + toastWin.thumbPath) : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                        sourceSize.width: 112
                        sourceSize.height: 76
                    }
                }

                // Кольоровий кружок піпетки
                Rectangle {
                    visible: toastWin.mode === "color"
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    radius: 14
                    color: toastWin.colorHex.length > 0 ? toastWin.colorHex : Theme.accent
                    border.width: 2
                    border.color: Theme.glassBorder
                }

                // Іконка повідомлення / OCR
                Text {
                    visible: toastWin.mode === "message" || toastWin.mode === "ocr"
                    text: toastWin.iconGlyph
                    color: toastWin.ocrInstallHint.length > 0 ? Theme.accentRed : Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 18
                    Layout.alignment: Qt.AlignVCenter
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 0
                        Layout.minimumWidth: 0
                        text: toastWin.titleText
                        color: Theme.text
                        font.family: toastWin.mode === "color" ? Theme.fontMono : Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        wrapMode: Text.NoWrap
                        maximumLineCount: 1
                        elide: Text.ElideRight
                    }

                    Text {
                        id: subtitleTxt
                        visible: toastWin.subtitleText.length > 0
                        Layout.fillWidth: true
                        Layout.preferredWidth: 0
                        Layout.minimumWidth: 0
                        text: toastWin.subtitleText
                        color: Theme.textSub
                        font.family: toastWin.savedPath.length > 0 ? Theme.fontMono : Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        clip: true
                    }
                }
            }

            // Кнопки дій для збереженого/знятого скріншота
            RowLayout {
                visible: toastWin.mode === "shot" && (toastWin.savedPath.length > 0 || toastWin.thumbPath.length > 0)
                Layout.fillWidth: true
                spacing: 6

                // Відкрити папку (FileManager1.ShowItems через search.reveal)
                Rectangle {
                    visible: toastWin.savedPath.length > 0
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: openFolderTxt.implicitWidth + 14
                    radius: 6
                    color: openFolderMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                        : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.75)
                    border.width: 1
                    border.color: openFolderMa.containsMouse ? Theme.accent : Theme.softBorder

                    Text {
                        id: openFolderTxt
                        anchors.centerIn: parent
                        text: "󰉋 " + I18n.t("shot.action_open_folder")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: openFolderMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            DaemonService.request("search", "reveal", { path: toastWin.savedPath })
                            toastWin.hide()
                        }
                    }
                }

                // Копіювати
                Rectangle {
                    visible: toastWin.savedPath.length > 0 || toastWin.thumbPath.length > 0
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: copyBtnTxt.implicitWidth + 14
                    radius: 6
                    color: copyBtnMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                        : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.75)
                    border.width: 1
                    border.color: copyBtnMa.containsMouse ? Theme.accent : Theme.softBorder

                    Text {
                        id: copyBtnTxt
                        anchors.centerIn: parent
                        text: "󰆏 " + I18n.t("shot.action_copy")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                    }

                    MouseArea {
                        id: copyBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            var p = toastWin.savedPath || toastWin.thumbPath
                            if (p.length > 0)
                                ClipboardService.setImage(p)
                            toastWin.hide()
                        }
                    }
                }

                // Закріпити
                Rectangle {
                    visible: toastWin.pinPath === "" && toastWin.thumbPath.length > 0
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: pinBtnTxt.implicitWidth + 14
                    radius: 6
                    color: pinBtnMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                        : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.75)
                    border.width: 1
                    border.color: pinBtnMa.containsMouse ? Theme.accent : Theme.softBorder

                    Text {
                        id: pinBtnTxt
                        anchors.centerIn: parent
                        text: I18n.t("shot.action_pin")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                    }

                    MouseArea {
                        id: pinBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            var p = toastWin.savedPath || toastWin.thumbPath
                            if (p.length > 0)
                                toastWin.pinRequested(p, toastWin.logicalW, toastWin.logicalH)
                            toastWin.hide()
                        }
                    }
                }

                Item { Layout.fillWidth: true }
            }

            // Кнопки дій для OCR (відкрити буфер обміну або скопіювати команду встановлення)
            RowLayout {
                visible: toastWin.mode === "ocr" && (toastWin.ocrText.length > 0 || toastWin.ocrInstallHint.length > 0)
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    visible: toastWin.ocrText.length > 0
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: ocrShowTxt.implicitWidth + 14
                    radius: 6
                    color: ocrShowMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                        : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.75)
                    border.width: 1
                    border.color: ocrShowMa.containsMouse ? Theme.accent : Theme.softBorder

                    Text {
                        id: ocrShowTxt
                        anchors.centerIn: parent
                        text: "󰅌 " + I18n.t("shot.ocr_open_clipboard")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: ocrShowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            SurfaceRouter.open("clipboard")
                            toastWin.hide()
                        }
                    }
                }

                Rectangle {
                    visible: toastWin.ocrInstallHint.length > 0
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: ocrHintBtnTxt.implicitWidth + 14
                    radius: 6
                    color: ocrHintMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                        : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.75)
                    border.width: 1
                    border.color: ocrHintMa.containsMouse ? Theme.accent : Theme.softBorder

                    Text {
                        id: ocrHintBtnTxt
                        anchors.centerIn: parent
                        text: "󰆏 " + I18n.t("shot.ocr_copy_cmd")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: ocrHintMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ClipboardService.setText(toastWin.ocrInstallHint)
                            toastWin.hide()
                        }
                    }
                }

                Item { Layout.fillWidth: true }
            }
        }
    }
}
