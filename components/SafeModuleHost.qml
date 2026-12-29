import QtQuick
import QtQuick.Layouts
import "."

// ============================================================================
// SafeModuleHost — перевикористовувана обгортка поверх Loader для ізоляції
// помилок завантаження модулів TopBar та віджетів робочого столу.
// 0% оверхеду в штатному режимі; при Loader.Error показує компактний бейдж
// із діями «Повторити» / «Вимкнути» і не ламає розкладку.
// ============================================================================
Item {
    id: root

    property string moduleId: ""
    property string moduleKind: "bar" // "bar" | "widget"
    property url source: ""
    property Component sourceComponent: null
    property bool active: true
    property bool compact: true
    property real contentMargins: 0

    readonly property alias item: innerLoader.item
    readonly property alias status: innerLoader.status
    readonly property bool hasError: innerLoader.status === Loader.Error
    readonly property bool isDisabled: SafeModeService.isModuleDisabled(root.moduleId)

    signal loaded(var loadedItem)

    function retry() {
        SafeModeService.clearFailure(root.moduleId)
        innerLoader.active = false
        Qt.callLater(function() {
            if (root.active && !root.isDisabled)
                innerLoader.active = true
        })
    }

    implicitWidth: isDisabled
        ? 0
        : (hasError
            ? (compact ? errBadge.implicitWidth : 180)
            : (innerLoader.item ? innerLoader.item.implicitWidth : 0))
    implicitHeight: isDisabled
        ? 0
        : (hasError
            ? (compact ? 26 : 92)
            : (innerLoader.item ? innerLoader.item.implicitHeight : 0))

    Loader {
        id: innerLoader
        anchors.fill: parent
        anchors.margins: root.contentMargins
        active: root.active && !root.isDisabled
        source: root.sourceComponent === null ? root.source : ""
        sourceComponent: root.sourceComponent

        onStatusChanged: {
            if (status === Loader.Ready && item) {
                SafeModeService.clearFailure(root.moduleId)
                root.loaded(item)
            } else if (status === Loader.Error) {
                console.warn("SafeModuleHost: failed to load", root.moduleKind, root.moduleId, root.source)
                SafeModeService.reportFailure(
                    root.moduleId,
                    String(root.source || "inline-component"),
                    "Loader.Error",
                    root.moduleKind
                )
            }
        }
    }

    // Компактний бейдж помилки для TopBar (ЛКМ — повторити, ПКМ — вимкнути)
    Rectangle {
        id: errBadge
        visible: root.hasError && root.compact && !root.isDisabled
        anchors.centerIn: parent
        implicitWidth: errRow.implicitWidth + 14
        height: 24
        radius: 8
        color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
        border.width: 1
        border.color: Theme.accentRed

        RowLayout {
            id: errRow
            anchors.centerIn: parent
            spacing: 4
            Text {
                text: "󰀪"
                color: Theme.accentRed
                font.family: Theme.fontMono
                font.pixelSize: 11
            }
            Text {
                text: root.moduleId || "err"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 9
                font.bold: true
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton)
                    SafeModeService.disableModule(root.moduleId, root.moduleKind)
                else
                    root.retry()
            }
        }
    }

    // Акуратна картка-плейсхолдер для віджетів робочого столу
    Rectangle {
        visible: root.hasError && !root.compact && !root.isDisabled
        anchors.fill: parent
        anchors.margins: root.contentMargins
        radius: Theme.radiusMd
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.accentRed

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 6

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 5
                Text {
                    text: "󰀪"
                    color: Theme.accentRed
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                }
                Text {
                    text: I18n.t("safemode.widget_error", { name: root.moduleId })
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    font.bold: true
                }
            }

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 6

                Rectangle {
                    implicitWidth: retryTxt.implicitWidth + 14
                    height: 22
                    radius: 6
                    color: Theme.bgSurface
                    border.width: 1
                    border.color: Theme.softBorder
                    Text {
                        id: retryTxt
                        anchors.centerIn: parent
                        text: I18n.t("safemode.retry")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.retry()
                    }
                }

                Rectangle {
                    implicitWidth: disTxt.implicitWidth + 14
                    height: 22
                    radius: 6
                    color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                    border.width: 1
                    border.color: Theme.accentRed
                    Text {
                        id: disTxt
                        anchors.centerIn: parent
                        text: I18n.t("safemode.disable")
                        color: Theme.accentRed
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SafeModeService.disableModule(root.moduleId, root.moduleKind)
                    }
                }
            }
        }
    }
}
