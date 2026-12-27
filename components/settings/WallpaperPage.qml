import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."
import "../widgets"

Item {
    id: page
    anchors.fill: parent

    property string bindingState: "unknown"
    property string bindingDetailKey: ""
    property var bindingDetailParams: ({})
    property string bindingDetailRaw: ""
    readonly property string bindingDetail: page.bindingDetailKey.length > 0
        ? I18n.t(page.bindingDetailKey, page.bindingDetailParams)
        : page.bindingDetailRaw
    property string selectedPath: ""
    property string activeSection: "local" // "local" | "online"

    function formatPackSize(bytes) {
        var b = Number(bytes) || 0
        if (b <= 0) return ""
        if (b >= 1024 * 1024 * 1024)
            return (b / (1024 * 1024 * 1024)).toFixed(2) + " GB"
        if (b >= 1024 * 1024)
            return (b / (1024 * 1024)).toFixed(0) + " MB"
        return Math.max(1, Math.round(b / 1024)) + " KB"
    }

    readonly property var modeValues: ["fill", "fit", "stretch", "center"]
    readonly property var modeLabels: [
        I18n.t("settings.wallpaperpage.mode_fill"),
        I18n.t("settings.wallpaperpage.mode_fit"),
        I18n.t("settings.wallpaperpage.mode_stretch"),
        I18n.t("settings.wallpaperpage.mode_center")
    ]

    function clearBindingDetail() {
        page.bindingDetailKey = ""
        page.bindingDetailParams = ({})
        page.bindingDetailRaw = ""
    }

    function setBindingDetail(key, params) {
        page.bindingDetailKey = String(key || "")
        page.bindingDetailParams = params || ({})
        page.bindingDetailRaw = ""
    }

    function setBindingDetailRaw(message) {
        page.bindingDetailKey = ""
        page.bindingDetailParams = ({})
        page.bindingDetailRaw = String(message || "")
    }

    function urlToPath(u) {
        return WallpaperService.urlToPath(u)
    }

    function openFolderDialog() {
        WallpaperService.pickFolder()
    }

    function applyTypedFolder() {
        var t = folderField.text.trim()
        if (t !== "") {
            WallpaperService.folderPickerMissing = false
            WallpaperService.setFolder(t)
        } else {
            folderField.text = Config.wallpaperFolder
        }
    }

    function ensureSelection() {
        var list = WallpaperService.images
        if (!list || list.length === 0) {
            page.selectedPath = ""
            return
        }
        for (var i = 0; i < list.length; ++i) {
            if (list[i].path === page.selectedPath)
                return
        }
        if (Config.wallpaperCurrentPath !== "") {
            for (var j = 0; j < list.length; ++j) {
                if (list[j].path === Config.wallpaperCurrentPath) {
                    page.selectedPath = list[j].path
                    return
                }
            }
        }
        page.selectedPath = list[0].path
    }

    function applyPath(path) {
        if (!path)
            return
        page.selectedPath = path
        WallpaperService.applyWallpaper(path,
                                        Config.wallpaperMonitor,
                                        Config.wallpaperFillMode)
    }

    function applySelected() {
        var p = page.selectedPath !== "" ? page.selectedPath
                                         : Config.wallpaperCurrentPath
        if (p !== "")
            page.applyPath(p)
    }

    function modeIndex(value) {
        var idx = page.modeValues.indexOf(String(value || "fill").toLowerCase())
        return idx >= 0 ? idx : 0
    }

    function checkBinding() {
        page.bindingState = "checking"
        page.clearBindingDetail()
        hyprLuaFile.reload()
    }

    function statusColor() {
        if (page.bindingState === "ok")
            return Theme.wpSuccess
        if (page.bindingState === "conflict")
            return Theme.wpError
        if (page.bindingState === "missing")
            return Theme.wpWarning
        return Theme.textMuted
    }

    function statusText() {
        if (page.bindingState === "ok")
            return I18n.t("workspaceoverviewcard.active")
        if (page.bindingState === "conflict")
            return I18n.t("settings.wallpaperpage.conflict")
        if (page.bindingState === "missing")
            return I18n.t("settings.wallpaperpage.not_found")
        if (page.bindingState === "checking")
            return I18n.t("settings.wallpaperpage.checking")
        return I18n.t("settings.wallpaperpage.unknown")
    }

    Component.onCompleted: {
        WallpaperService.ensureScanned()
        page.ensureSelection()
        page.checkBinding()
    }

    Connections {
        target: WallpaperService
        function onScanFinished() { page.ensureSelection() }
        function onImagesChanged() { page.ensureSelection() }
        function onCurrentPathChanged() { page.ensureSelection() }
    }

    Connections {
        target: Config
        function onWallpaperFolderChanged() {
            folderField.text = Config.wallpaperFolder
        }
    }

    Flickable {
        id: pageFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: pageColumn.implicitHeight + 40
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
            id: pageColumn
            x: 20
            y: 20
            width: Math.max(0, pageFlick.width - 40)
            spacing: 14

            // ================= HEADER =================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: pageColumn.width
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("settingssidebar.wallpapers")
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 22
                            font.bold: true
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: Config.nativeWallpaperEnabled
                                ? I18n.t("settings.wallpaperpage.subtitle_native")
                                : I18n.t("settings.wallpaperpage.wallpaper_studio_local_collection_and_hyprpa")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: launchPill.implicitWidth + 16
                        implicitHeight: 26
                        radius: 13
                        color: Qt.rgba(Theme.wpIce.r, Theme.wpIce.g, Theme.wpIce.b, 0.10)
                        border.width: 1
                        border.color: Theme.wpBorderFocus

                        Text {
                            id: launchPill
                            anchors.centerIn: parent
                            text: "SUPER + A"
                            color: Theme.wpIce
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.bold: true
                        }
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 8

                    WidgetButton {
                        text: I18n.t("wallpaperpicker.colors_from_wallpaper")
                        enabled: !WallpaperService.extractingPalette
                                 && (page.selectedPath !== "" || Config.wallpaperCurrentPath !== "")
                        onClicked: WallpaperService.applyColorsFromWallpaper(
                            page.selectedPath !== "" ? page.selectedPath : Config.wallpaperCurrentPath)
                    }

                    WidgetButton {
                        text: I18n.t("settings.wallpaperpage.open_picker")
                        tone: "accent"
                        onClicked: WallpaperService.requestOpenPicker()
                    }
                }

                // ================= SECTION PILL SWITCHER =================
                Rectangle {
                    Layout.fillWidth: true
                    Layout.maximumWidth: pageColumn.width
                    implicitHeight: 36
                    radius: 18
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.softBorder

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 3
                        spacing: 4

                        Repeater {
                            model: [
                                { id: "local",  label: I18n.t("settings.wallpaperpage.tab_my_wallpapers") },
                                { id: "online", label: I18n.t("settings.wallpaperpage.tab_official_pack") }
                            ]

                            delegate: Rectangle {
                                id: secPill
                                required property var modelData
                                readonly property bool active: page.activeSection === modelData.id
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 15
                                color: active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                    : (secMa.containsMouse ? Theme.glassBgHover : "transparent")
                                border.width: active ? 1 : 0
                                border.color: active ? Theme.glassBorderFocus : "transparent"

                                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                                Text {
                                    anchors.centerIn: parent
                                    text: secPill.modelData.label
                                    color: secPill.active ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.bold: secPill.active
                                }

                                MouseArea {
                                    id: secMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.activeSection = secPill.modelData.id
                                }
                            }
                        }
                    }
                }
            }

            // ================= OFFICIAL ONLINE PACK (LAZY LOADER) =================
            Loader {
                id: onlinePackLoader
                Layout.fillWidth: true
                Layout.maximumWidth: pageColumn.width
                active: page.activeSection === "online"
                visible: active
                sourceComponent: onlinePackComp
            }

            // ================= LOCAL WALLPAPERS SECTION =================
            ColumnLayout {
                id: localSection
                visible: page.activeSection === "local"
                Layout.fillWidth: true
                Layout.maximumWidth: pageColumn.width
                spacing: 14

            // ================= COLLECTION =================
            Rectangle {
                Layout.fillWidth: true
                Layout.maximumWidth: pageColumn.width
                implicitHeight: collectionCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder
                clip: true

                ColumnLayout {
                    id: collectionCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: I18n.t("settings.wallpaperpage.collection")
                            SettingsSearchAnchor { settingId: "wallpaper.collection,wallpaper.gallery,wallpaper.picker" }
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.bold: true
                            font.letterSpacing: 1.2
                            elide: Text.ElideRight
                        }

                        Text {
                            text: WallpaperService.loading
                                  ? I18n.t("bluetoothmenu.scanning")
                                  : (I18n.plural("settings.wallpaperpage.images_count",
                                                 WallpaperService.totalCount)
                                     + (WallpaperService.truncated
                                        ? I18n.t("settings.wallpaperpage.limit_2000") : ""))
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        WidgetTextField {
                            id: folderField
                            Layout.fillWidth: true
                            Layout.minimumWidth: 120
                            text: Config.wallpaperFolder
                            placeholderText: I18n.t("settings.wallpaperpage.no_wallpaper_folder_selected_yet")
                            onAccepted: page.applyTypedFolder()
                            onEditingFinished: {
                                var t = text.trim()
                                if (t !== "" && t !== Config.wallpaperFolder)
                                    page.applyTypedFolder()
                                else if (t === "")
                                    text = Config.wallpaperFolder
                            }
                        }

                        WidgetButton {
                            text: I18n.t("settings.colorpickerpopup.apply")
                            tone: folderField.text.trim() !== "" && folderField.text.trim() !== Config.wallpaperFolder
                                ? "accent" : "default"
                            enabled: folderField.text.trim() !== ""
                            onClicked: page.applyTypedFolder()
                        }

                        WidgetButton {
                            text: I18n.t("settings.wallpaperpage.choose_folder")
                            enabled: !WallpaperService.pickingFolder
                            onClicked: page.openFolderDialog()
                        }

                        WidgetButton {
                            text: I18n.t("wallpaperpicker.refresh")
                            onClicked: WallpaperService.refresh()
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: WallpaperService.folderPickerMissing
                        text: I18n.t("settings.wallpaperpage.dialog_tool_missing")
                        color: Theme.accentYellow
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: WallpaperService.resolvedFolder !== ""
                        text: I18n.t("settings.wallpaperpage.scanning_value", {
                            folder: WallpaperService.resolvedFolder
                        })
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        elide: Text.ElideMiddle
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        visible: WallpaperService.error.length > 0
                        implicitHeight: collectionError.implicitHeight + 16
                        radius: Theme.radiusSm
                        color: WallpaperService.errorIsWarning
                               ? Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.10)
                               : Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.12)
                        border.width: 1
                        border.color: WallpaperService.errorIsWarning
                                      ? Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.45)
                                      : Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.45)

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8

                            Text {
                                text: WallpaperService.errorIsWarning ? "󰋼" : "󰅚"
                                color: WallpaperService.errorIsWarning ? Theme.accentYellow : Theme.accentRed
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                            Text {
                                id: collectionError
                                Layout.fillWidth: true
                                text: WallpaperService.error
                                color: WallpaperService.errorIsWarning ? Theme.accentYellow : Theme.accentRed
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                        }
                    }

                    Text {
                        font.family: Theme.fontUi
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.formats_note", {
                            avif: WallpaperService.supportsAvif ? ", avif" : ""
                        })
                        color: Theme.textMuted
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }

                    // ================= THUMBNAILS =================
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 330
                        radius: Theme.radiusMd
                        color: Theme.bgCrust
                        border.width: 1
                        border.color: Theme.softBorder
                        clip: true

                        GridView {
                            id: galleryGrid
                            anchors.fill: parent
                            anchors.margins: 8
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            cacheBuffer: 96
                            cellWidth: Math.max(132, width / Math.max(2,
                                       Math.floor(width / 168)))
                            cellHeight: Math.round(cellWidth * 0.72)
                            model: WallpaperService.images
                            ScrollBar.vertical: ScrollBar {
                                policy: ScrollBar.AsNeeded
                                contentItem: Rectangle {
                                    implicitWidth: 4
                                    radius: 2
                                    color: Theme.textMuted
                                    opacity: 0.4
                                }
                            }

                            delegate: WallpaperCard {
                                width: galleryGrid.cellWidth - 8
                                height: galleryGrid.cellHeight - 8
                                path: modelData.path
                                thumbPath: String(modelData.thumb || "")
                                name: modelData.name
                                isCurrent: WallpaperService.isCurrent(modelData.path)
                                isSelected: WallpaperService.normalizePath(page.selectedPath) === WallpaperService.normalizePath(modelData.path)
                                onActivated: page.applyPath(modelData.path)
                            }
                        }

                        Column {
                            anchors.centerIn: parent
                            spacing: 8
                            visible: !WallpaperService.loading
                                     && WallpaperService.totalCount === 0

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "󰸉"
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 30
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: WallpaperService.folder === ""
                                      ? I18n.t("settings.wallpaperpage.choose_a_wallpaper_folder")
                                      : I18n.t("settings.wallpaperpage.no_available_images_in_this_folder")
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                        }

                        Column {
                            anchors.centerIn: parent
                            spacing: 8
                            visible: WallpaperService.loading

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "󰔟"
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 24
                                RotationAnimator on rotation {
                                    from: 0; to: 360
                                    duration: 1100
                                    loops: Animation.Infinite
                                    running: WallpaperService.loading
                                }
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: I18n.t("wallpaperpicker.scanning_collection")
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                        }
                    }
                }
            }

            // ================= APPLY =================
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: applyCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: applyCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 12

                    Text {
                        text: I18n.t("settings.wallpaperpage.apply")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.bold: true
                        font.letterSpacing: 1.2
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 14

                        Rectangle {
                            Layout.preferredWidth: 190
                            Layout.preferredHeight: 108
                            radius: Theme.radiusMd
                            color: Theme.bgCrust
                            border.width: 1
                            border.color: Theme.softBorder
                            clip: true

                            Image {
                                id: currentPreview
                                anchors.fill: parent
                                anchors.margins: 3
                                readonly property string activePath: WallpaperService.normalizePath(WallpaperService.currentPath || Config.wallpaperCurrentPath)
                                source: activePath !== ""
                                        ? WallpaperService.toImageUrl(activePath) : ""
                                sourceSize.width: 380
                                sourceSize.height: 220
                                asynchronous: true
                                cache: false
                                fillMode: Image.PreserveAspectCrop
                                visible: activePath !== ""
                                         && status !== Image.Error
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: currentPreview.activePath === ""
                                         || currentPreview.status === Image.Error
                                text: currentPreview.activePath !== ""
                                      ? I18n.t("settings.wallpaperpage.the_file_is_not_available")
                                      : "󰸉"
                                horizontalAlignment: Text.AlignHCenter
                                color: currentPreview.activePath !== ""
                                       ? Theme.accentRed : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: currentPreview.activePath !== "" ? 10 : 30
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 5

                            Text {
                                Layout.fillWidth: true
                                text: currentPreview.activePath !== ""
                                      ? WallpaperService.baseName(currentPreview.activePath)
                                      : I18n.t("settings.wallpaperpage.wallpaper_not_applied_yet")
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                                font.bold: true
                                elide: Text.ElideMiddle
                            }

                            Text {
                                Layout.fillWidth: true
                                text: currentPreview.activePath !== ""
                                      ? currentPreview.activePath
                                      : I18n.t("settings.wallpaperpage.select_an_image_in_the_collection_or_wallpap")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                elide: Text.ElideMiddle
                                maximumLineCount: 2
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                WidgetComboBox {
                                    id: pageMonitorCombo
                                    Layout.preferredWidth: 180
                                    model: {
                                        var _lang = I18n.language
                                        return WallpaperService.monitorOptions()
                                    }
                                    currentIndex: WallpaperService.monitorIndex(
                                                      Config.wallpaperMonitor)
                                    onActivated: function(index) {
                                        WallpaperService.setMonitor(
                                                    WallpaperService.monitorValueAt(index))
                                    }
                                }

                                WidgetComboBox {
                                    id: pageModeCombo
                                    Layout.preferredWidth: 140
                                    model: page.modeLabels
                                    currentIndex: page.modeIndex(Config.wallpaperFillMode)
                                    onActivated: function(index) {
                                        WallpaperService.setFillMode(page.modeValues[index])
                                    }
                                }

                                WidgetButton {
                                    text: page.selectedPath !== "" && page.selectedPath !== Config.wallpaperCurrentPath
                                          ? I18n.t("settings.wallpaperpage.apply_selected") : I18n.t("settings.colorpickerpopup.apply")
                                    tone: "accent"
                                    enabled: (page.selectedPath !== ""
                                              || Config.wallpaperCurrentPath !== "")
                                             && !WallpaperService.applying
                                    onClicked: page.applySelected()
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: page.selectedPath !== ""
                                         && page.selectedPath !== Config.wallpaperCurrentPath
                                text: I18n.t("settings.wallpaperpage.selected_value", {
                                    name: WallpaperService.baseName(page.selectedPath)
                                })
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                elide: Text.ElideMiddle
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: WallpaperService.applyStatus.length > 0
                                 && WallpaperService.applyError.length === 0
                        text: WallpaperService.applyStatus
                        color: Theme.accentGreen
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: WallpaperService.applyError.length > 0
                        text: WallpaperService.applyError
                        color: Theme.accentRed
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                }
            }

            // ================= LAUNCH =================
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: launchCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: launchCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            text: I18n.t("settings.wallpaperpage.startup")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.bold: true
                            font.letterSpacing: 1.2
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: bindingLabel.implicitWidth + 18
                            implicitHeight: 22
                            radius: 11
                            color: Qt.rgba(page.statusColor().r, page.statusColor().g,
                                           page.statusColor().b, 0.14)
                            border.width: 1
                            border.color: page.statusColor()

                            Text {
                                id: bindingLabel
                                anchors.centerIn: parent
                                text: page.statusText()
                                color: page.statusColor()
                                font.family: Theme.fontMono
                                font.pixelSize: 8
                                font.bold: true
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: "SUPER + A"
                            color: Theme.wpIce
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.bold: true
                        }

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("settings.wallpaperpage.opens_closes_wallpaper_picker")
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                        }

                        WidgetButton {
                            text: I18n.t("settings.wallpaperpage.check_keybind")
                            onClicked: page.checkBinding()
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: page.bindingDetail !== ""
                        text: page.bindingDetail
                        color: page.bindingState === "conflict" ? Theme.accentRed
                             : page.bindingState === "missing" ? Theme.accentYellow
                             : Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.softBorder
                    }

                    WidgetSwitch {
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.auto_colors_title")
                        SettingsSearchAnchor { settingId: "wallpaper.colors,wallpaper.scheme" }
                        checked: Config.wallpaperAutoColors
                        onToggled: {
                            Config.setProp("Wallpaper.autoColors", checked)
                            if (checked && (page.selectedPath !== "" || Config.wallpaperCurrentPath !== ""))
                                WallpaperService.applyColorsFromWallpaper(
                                    page.selectedPath !== "" ? page.selectedPath : Config.wallpaperCurrentPath)
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.auto_colors_desc")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    // ================= WALLPAPER PALETTE STUDIO CARD =================
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: paletteTuningCol.implicitHeight + 24
                        radius: Theme.radiusMd
                        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                        border.width: 1
                        border.color: Theme.softBorder

                        Timer {
                            id: paletteDebounceTimer
                            interval: 120
                            repeat: false
                            onTriggered: WallpaperService.reapplyPalette()
                        }

                        ColumnLayout {
                            id: paletteTuningCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 10

                            // Extracted candidates row + Auto reset
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.wallpaperpage.palette_candidates_title")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.bold: true
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    visible: Config.wallpaperSeedColor !== "" || WallpaperService.extractedCandidates.length > 0
                                    implicitWidth: autoSeedLabel.implicitWidth + 16
                                    implicitHeight: 22
                                    radius: 11
                                    color: Config.wallpaperSeedColor === ""
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                        : (autoSeedMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                                    border.width: 1
                                    border.color: Config.wallpaperSeedColor === "" ? Theme.glassBorderFocus : Theme.softBorder

                                    Text {
                                        id: autoSeedLabel
                                        anchors.centerIn: parent
                                        text: I18n.t("settings.wallpaperpage.palette_seed_auto")
                                        color: Config.wallpaperSeedColor === "" ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        font.bold: Config.wallpaperSeedColor === ""
                                    }

                                    MouseArea {
                                        id: autoSeedMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            Config.setProp("Wallpaper.seedColor", "")
                                            WallpaperService.reapplyPalette()
                                        }
                                    }
                                }
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 8

                                Repeater {
                                    model: WallpaperService.extractedCandidates

                                    delegate: Rectangle {
                                        id: swatchItem
                                        required property var modelData
                                        readonly property string hexStr: String(modelData || "")
                                        readonly property bool selected: Config.wallpaperSeedColor.toLowerCase() === hexStr.toLowerCase()
                                        width: 26
                                        height: 26
                                        radius: 13
                                        color: hexStr
                                        border.width: selected ? 2.5 : (swatchMa.containsMouse ? 1.5 : 1)
                                        border.color: selected ? Theme.text : (swatchMa.containsMouse ? Theme.glassBorderFocus : Theme.softBorder)
                                        scale: swatchMa.containsMouse ? 1.12 : 1.0
                                        Behavior on scale { NumberAnimation { duration: Theme.animFast } }

                                        MouseArea {
                                            id: swatchMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                Config.setProp("Wallpaper.seedColor", swatchItem.hexStr)
                                                WallpaperService.reapplyPalette()
                                            }
                                        }
                                    }
                                }

                                Text {
                                    visible: WallpaperService.extractedCandidates.length === 0
                                    text: I18n.t("settings.wallpaperpage.palette_candidates_empty")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                }
                            }

                            // 5 Scheme Mode Pills
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 5

                                Text {
                                    text: I18n.t("settings.wallpaperpage.palette_scheme_title")
                                    color: Theme.textSub
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 10
                                }

                                Flow {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Repeater {
                                        model: [
                                            { id: "fidelity",   label: I18n.t("settings.wallpaperpage.scheme_fidelity") },
                                            { id: "vibrant",    label: I18n.t("settings.wallpaperpage.scheme_vibrant") },
                                            { id: "tonal",      label: I18n.t("settings.wallpaperpage.scheme_tonal") },
                                            { id: "expressive", label: I18n.t("settings.wallpaperpage.scheme_expressive") },
                                            { id: "monochrome", label: I18n.t("settings.wallpaperpage.scheme_monochrome") }
                                        ]

                                        delegate: Rectangle {
                                            id: schemePill
                                            required property var modelData
                                            readonly property bool active: Config.wallpaperPaletteScheme === modelData.id
                                            implicitWidth: schemeLabel.implicitWidth + 18
                                            implicitHeight: 26
                                            radius: 13
                                            color: active
                                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                                : (schemeMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                                            border.width: 1
                                            border.color: active ? Theme.glassBorderFocus : Theme.softBorder

                                            Text {
                                                id: schemeLabel
                                                anchors.centerIn: parent
                                                text: schemePill.modelData.label
                                                color: schemePill.active ? Theme.text : Theme.textSub
                                                font.family: Theme.fontUi
                                                font.pixelSize: 10
                                                font.bold: schemePill.active
                                            }

                                            MouseArea {
                                                id: schemeMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    Config.setProp("Wallpaper.paletteScheme", schemePill.modelData.id)
                                                    WallpaperService.reapplyPalette()
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Surface Tint Slider (0.0 .. 1.0)
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    Text {
                                        Layout.fillWidth: true
                                        text: I18n.t("settings.wallpaperpage.palette_surface_tint")
                                        color: Theme.textSub
                                        font.family: Theme.fontUi
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 10
                                    }
                                    Text {
                                        text: Math.round(tintSlider.value * 100) + "%"
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                        font.bold: true
                                    }
                                }

                                Slider {
                                    id: tintSlider
                                    Layout.fillWidth: true
                                    from: 0.0
                                    to: 1.0
                                    stepSize: 0.05
                                    value: Config.wallpaperSurfaceTint
                                    onMoved: {
                                        Config.setProp("Wallpaper.surfaceTint", Math.round(value * 100) / 100)
                                        paletteDebounceTimer.restart()
                                    }
                                }
                            }

                            // Vibrancy Slider (0.5 .. 1.5)
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    Text {
                                        Layout.fillWidth: true
                                        text: I18n.t("settings.wallpaperpage.palette_vibrancy")
                                        color: Theme.textSub
                                        font.family: Theme.fontUi
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 10
                                    }
                                    Text {
                                        text: Math.round(vibSlider.value * 100) + "%"
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                        font.bold: true
                                    }
                                }

                                Slider {
                                    id: vibSlider
                                    Layout.fillWidth: true
                                    from: 0.5
                                    to: 1.5
                                    stepSize: 0.05
                                    value: Config.wallpaperPaletteVibrancy
                                    onMoved: {
                                        Config.setProp("Wallpaper.paletteVibrancy", Math.round(value * 100) / 100)
                                        paletteDebounceTimer.restart()
                                    }
                                }
                            }
                        }
                    }

                    // ================= SYSTEM THEME SYNC CARD (MATUGEN-STYLE) =================
                    Rectangle {
                        id: sysThemeCard
                        Layout.fillWidth: true
                        implicitHeight: sysThemeCol.implicitHeight + 24
                        radius: Theme.radiusMd
                        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.55)
                        border.width: 1
                        border.color: Theme.softBorder

                        property bool showSetupHint: false

                        Component.onCompleted: WallpaperService.refreshSystemThemeStatus()

                        ColumnLayout {
                            id: sysThemeCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 10

                            SettingsSearchAnchor { settingId: "wallpaper.sync" }

                            WidgetSwitch {
                                Layout.fillWidth: true
                                text: I18n.t("settings.wallpaperpage.sys_theme_title")
                                checked: Config.systemThemeSync
                                onToggled: {
                                    Config.setProp("Wallpaper.systemThemeSync", checked)
                                    Config.save()
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.wallpaperpage.sys_theme_desc")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 6

                                Repeater {
                                    model: [
                                        { id: "hyprland", label: "Hyprland" },
                                        { id: "gtk",      label: "GTK 3/4" },
                                        { id: "qt",       label: "Qt" },
                                        { id: "terminal", label: I18n.t("settings.wallpaperpage.sys_target_terminal") },
                                        { id: "editor",   label: I18n.t("settings.wallpaperpage.sys_target_editor") }
                                    ]

                                    delegate: Rectangle {
                                        id: targetChip
                                        required property var modelData
                                        readonly property bool enabledTarget: WallpaperService.isSystemTargetEnabled(modelData.id)
                                        readonly property var stInfo: WallpaperService.systemThemeStatusMap[modelData.id]
                                        readonly property bool detected: stInfo ? stInfo.available === true : false
                                        readonly property string detailStr: stInfo && stInfo.detail ? String(stInfo.detail) : ""

                                        implicitWidth: chipRow.implicitWidth + 18
                                        implicitHeight: 26
                                        radius: 13
                                        color: enabledTarget
                                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                            : (chipMa.containsMouse ? Theme.glassBgHover : Theme.glassCard)
                                        border.width: 1
                                        border.color: enabledTarget ? Theme.glassBorderFocus : Theme.softBorder

                                        Row {
                                            id: chipRow
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Rectangle {
                                                width: 6
                                                height: 6
                                                radius: 3
                                                anchors.verticalCenter: parent.verticalCenter
                                                color: targetChip.detected ? Theme.wpSuccess : Theme.textMuted
                                                opacity: targetChip.detected ? 0.95 : 0.45
                                            }

                                            Text {
                                                text: targetChip.modelData.label
                                                color: targetChip.enabledTarget ? Theme.text : Theme.textSub
                                                font.family: Theme.fontUi
                                                font.pixelSize: 10
                                                font.bold: targetChip.enabledTarget
                                                anchors.verticalCenter: parent.verticalCenter
                                            }
                                        }

                                        MouseArea {
                                            id: chipMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: WallpaperService.toggleSystemTarget(targetChip.modelData.id)
                                        }

                                        ToolTip.visible: chipMa.containsMouse && targetChip.detailStr !== ""
                                        ToolTip.delay: 350
                                        ToolTip.text: targetChip.detailStr
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                WidgetButton {
                                    text: I18n.t("settings.wallpaperpage.sys_theme_apply_now")
                                    tone: "accent"
                                    enabled: !WallpaperService.syncingSystemTheme
                                    onClicked: WallpaperService.applySystemThemeNow()
                                }

                                WidgetButton {
                                    text: I18n.t("settings.wallpaperpage.sys_theme_reset")
                                    enabled: !WallpaperService.syncingSystemTheme
                                    onClicked: WallpaperService.resetSystemTheme()
                                }

                                Item { Layout.fillWidth: true }

                                WidgetButton {
                                    text: I18n.t("settings.wallpaperpage.sys_theme_how_to")
                                    onClicked: sysThemeCard.showSetupHint = !sysThemeCard.showSetupHint
                                }
                            }

                            Text {
                                visible: WallpaperService.systemThemeStatusText !== ""
                                Layout.fillWidth: true
                                text: WallpaperService.systemThemeStatusText
                                color: Theme.wpSuccess
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }

                            // Collapsible "How to connect" one-liner snippets with copy buttons
                            ColumnLayout {
                                visible: sysThemeCard.showSetupHint
                                Layout.fillWidth: true
                                spacing: 6

                                Repeater {
                                    model: [
                                        { app: "Kitty",     cmd: "include ~/.config/kitty/quickshellua-colors.conf" },
                                        { app: "Foot",      cmd: "include=~/.config/foot/quickshellua-colors.ini" },
                                        { app: "Alacritty", cmd: "general.import = [\"~/.config/alacritty/quickshellua-colors.toml\"]" },
                                        { app: "Neovim",    cmd: "local c = dofile(vim.fn.expand('~/.cache/quickshell-theme/nvim-colors.lua'))" }
                                    ]

                                    delegate: Rectangle {
                                        id: snippetRow
                                        required property var modelData
                                        Layout.fillWidth: true
                                        implicitHeight: snipLayout.implicitHeight + 10
                                        radius: Theme.radiusSm
                                        color: Theme.glassCard
                                        border.width: 1
                                        border.color: Theme.softBorder

                                        RowLayout {
                                            id: snipLayout
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 6
                                            spacing: 6

                                            Text {
                                                text: snippetRow.modelData.app + ":"
                                                color: Theme.accent
                                                font.family: Theme.fontMono
                                                font.pixelSize: 9
                                                font.bold: true
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                text: snippetRow.modelData.cmd
                                                color: Theme.textSub
                                                font.family: Theme.fontMono
                                                font.pixelSize: 9
                                                elide: Text.ElideMiddle
                                            }

                                            Rectangle {
                                                implicitWidth: copyLbl.implicitWidth + 12
                                                implicitHeight: 20
                                                radius: 10
                                                color: copyMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                                                border.width: 1
                                                border.color: Theme.softBorder

                                                Text {
                                                    id: copyLbl
                                                    anchors.centerIn: parent
                                                    text: I18n.t("settings.wallpaperpage.sys_theme_copy")
                                                    color: Theme.text
                                                    font.family: Theme.fontUi
                                                    font.weight: Theme.fontWeightRegular
                                                    font.pixelSize: 9
                                                }

                                                MouseArea {
                                                    id: copyMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: ClipboardService.setText(snippetRow.modelData.cmd)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.softBorder
                    }

                    // Native QuickShell Wallpaper Layer & GPU Transition Style
                    WidgetSwitch {
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.native_layer_title")
                        checked: Config.nativeWallpaperEnabled
                        onToggled: Config.setProp("Wallpaper.nativeEnabled", checked)
                    }

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.native_layer_desc")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        opacity: Config.nativeWallpaperEnabled ? 1.0 : 0.45
                        enabled: Config.nativeWallpaperEnabled

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("settings.wallpaperpage.transition_style_label")
                            SettingsSearchAnchor { settingId: "wallpaper.transition" }
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.bold: true
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: [
                                    { id: "circle", label: I18n.t("settings.wallpaperpage.transition_circle") },
                                    { id: "wipe",   label: I18n.t("settings.wallpaperpage.transition_wipe") },
                                    { id: "fade",   label: I18n.t("settings.wallpaperpage.transition_fade") },
                                    { id: "none",   label: I18n.t("settings.wallpaperpage.transition_none") }
                                ]
                                delegate: Rectangle {
                                    id: transPill
                                    required property var modelData
                                    readonly property bool active: Config.wallpaperTransitionStyle === modelData.id
                                    height: 28
                                    width: transLabel.implicitWidth + 18
                                    radius: Theme.radiusSm
                                    color: active
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                                        : (transMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                                    border.color: active ? Theme.accent : Theme.softBorder
                                    border.width: 1

                                    Text {
                                        id: transLabel
                                        anchors.centerIn: parent
                                        text: transPill.modelData.label
                                        color: transPill.active ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        font.bold: transPill.active
                                    }

                                    MouseArea {
                                        id: transMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.setProp("Wallpaper.transitionStyle", transPill.modelData.id)
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.softBorder
                    }

                    WidgetSwitch {
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.restore_last_wallpaper_after_startup")
                        checked: Config.wallpaperRestoreOnStartup
                        onToggled: Config.setProp("Wallpaper.restoreOnStartup", checked)
                    }

                    WidgetSwitch {
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.open_picker_after_shell_startup")
                        checked: Config.wallpaperOpenOnStartup
                        onToggled: Config.setProp("Wallpaper.openOnStartup", checked)
                    }

                    Text {
                        font.family: Theme.fontUi
                        Layout.fillWidth: true
                        text: I18n.t("settings.wallpaperpage.picker_opens_as_a_separate_window_and_works")
                        color: Theme.textMuted
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                }
            }
            } // end localSection

            Item { Layout.fillHeight: true }
        }
    }

    // ================= OFFICIAL ONLINE PACK COMPONENT =================
    Component {
        id: onlinePackComp

        ColumnLayout {
            id: onlineRoot
            spacing: 12

            Component.onCompleted: WallpaperService.ensureOnlineCatalog()

            // Header / Summary Card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: onlineHeaderCol.implicitHeight + 24
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: onlineHeaderCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.wallpaperpage.online_pack_title")
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                                font.bold: true
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: WallpaperService.onlineLoading
                                    ? I18n.t("settings.wallpaperpage.online_loading")
                                    : (WallpaperService.onlineCount > 0
                                        ? (I18n.plural("settings.wallpaperpage.images_count", WallpaperService.onlineCount)
                                           + (WallpaperService.onlineTotalSizeBytes > 0
                                              ? (" · " + page.formatPackSize(WallpaperService.onlineTotalSizeBytes)) : ""))
                                        : I18n.t("settings.wallpaperpage.online_pack_subtitle"))
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        WidgetButton {
                            text: I18n.t("settings.wallpaperpage.refresh")
                            enabled: !WallpaperService.onlineLoading && !WallpaperService.downloadingPack
                            onClicked: WallpaperService.refreshOnlineCatalog()
                        }

                        WidgetButton {
                            text: WallpaperService.downloadingPack
                                ? I18n.t("settings.wallpaperpage.online_cancel")
                                : I18n.t("settings.wallpaperpage.online_download_all")
                            tone: WallpaperService.downloadingPack ? "danger" : "accent"
                            enabled: WallpaperService.onlineCount > 0 || WallpaperService.downloadingPack
                            onClicked: {
                                if (WallpaperService.downloadingPack)
                                    WallpaperService.cancelPackDownload()
                                else
                                    WallpaperService.downloadPack()
                            }
                        }
                    }

                    // Pack download progress / status
                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: WallpaperService.downloadingPack || WallpaperService.packStatusText !== ""
                        spacing: 4

                        Text {
                            Layout.fillWidth: true
                            text: WallpaperService.packStatusText
                            color: WallpaperService.downloadingPack ? Theme.accent : Theme.wpSuccess
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            visible: WallpaperService.downloadingPack
                            Layout.fillWidth: true
                            height: 4
                            radius: 2
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.2)
                            clip: true

                            Rectangle {
                                id: indBar
                                width: parent.width * 0.35
                                height: parent.height
                                radius: 2
                                color: Theme.accent
                                x: 0

                                SequentialAnimation on x {
                                    running: WallpaperService.downloadingPack
                                    loops: Animation.Infinite
                                    NumberAnimation { from: -indBar.width; to: indBar.parent ? indBar.parent.width : 300; duration: 1200; easing.type: Easing.InOutSine }
                                }
                            }
                        }
                    }

                    // Error banner
                    Text {
                        visible: WallpaperService.onlineError !== ""
                        Layout.fillWidth: true
                        text: WallpaperService.onlineError
                        color: Theme.wpError
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // Virtualized GridView of online thumbnails
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 460
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder
                clip: true

                Text {
                    anchors.centerIn: parent
                    visible: WallpaperService.onlineLoading && WallpaperService.onlineCount === 0
                    text: I18n.t("settings.wallpaperpage.online_loading")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }

                GridView {
                    id: onlineGrid
                    anchors.fill: parent
                    anchors.margins: 10
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    readonly property int cols: Math.max(2, Math.min(4, Math.floor(width / 170)))
                    cellWidth: Math.floor(width / cols)
                    cellHeight: Math.round(cellWidth * 0.60) + 26
                    model: WallpaperService.onlineItems

                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle {
                            implicitWidth: 4
                            radius: 2
                            color: Theme.textMuted
                            opacity: 0.45
                        }
                    }

                    delegate: Item {
                        id: cardWrap
                        required property var modelData
                        width: onlineGrid.cellWidth
                        height: onlineGrid.cellHeight

                        readonly property bool isDownloaded: WallpaperService.isOnlineItemDownloaded(modelData)
                        readonly property bool isDownloading: WallpaperService.downloadingId === String(modelData.id || "")

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 4
                            radius: Theme.radiusMd
                            color: Theme.bgSurface
                            border.width: cardMa.containsMouse ? 1.5 : 1
                            border.color: cardWrap.isDownloading
                                ? Theme.accent
                                : (cardMa.containsMouse ? Theme.glassBorderFocus : Theme.softBorder)
                            clip: true

                            Image {
                                id: thumbImg
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.bottom: nameBar.top
                                source: WallpaperService.onlineThumbUrl(cardWrap.modelData)
                                asynchronous: true
                                cache: false
                                sourceSize.width: 320
                                sourceSize.height: 200
                                fillMode: Image.PreserveAspectCrop
                            }

                            // Downloaded badge
                            Rectangle {
                                visible: cardWrap.isDownloaded && !cardWrap.isDownloading
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.margins: 6
                                height: 18
                                width: dlBadgeTxt.implicitWidth + 10
                                radius: 9
                                color: Qt.rgba(Theme.wpSuccess.r, Theme.wpSuccess.g, Theme.wpSuccess.b, 0.88)

                                Text {
                                    id: dlBadgeTxt
                                    anchors.centerIn: parent
                                    text: I18n.t("settings.wallpaperpage.online_downloaded")
                                    color: Theme.textDark
                                    font.family: Theme.fontUi
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }

                            // Downloading overlay
                            Rectangle {
                                visible: cardWrap.isDownloading
                                anchors.fill: thumbImg
                                color: Qt.rgba(0, 0, 0, 0.55)

                                Text {
                                    anchors.centerIn: parent
                                    text: I18n.t("settings.wallpaperpage.online_downloading_one")
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }

                            Rectangle {
                                id: nameBar
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: 22
                                color: Theme.glassBg

                                Text {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    verticalAlignment: Text.AlignVCenter
                                    text: String(cardWrap.modelData.name || cardWrap.modelData.id || "")
                                    color: Theme.textSub
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fontWeightRegular
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: cardMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                enabled: !WallpaperService.downloadingPack
                                onClicked: WallpaperService.downloadAndApply(cardWrap.modelData)
                            }
                        }
                    }
                }
            }
        }
    }

    // ================= BIND CHECK (Native FileView, 0 sh/grep) =================
    FileView {
        id: hyprLuaFile
        path: Quickshell.env("HOME") + "/.config/hypr/hyprland.lua"
        printErrors: false
        onLoaded: page._inspectHyprConfig(text())
        onLoadFailed: {
            page.bindingState = "missing"
            page.setBindingDetail("settings.wallpaperpage.super_a_keybind_not_found_in_hyprland_config")
        }
    }

    function _inspectHyprConfig(raw) {
        var lines = String(raw || "").split("\n")
        for (var i = 0; i < lines.length; ++i) {
            var ln = lines[i]
            if (ln.trim().indexOf("--") === 0)
                continue
            if (ln.indexOf("SUPER + A") >= 0) {
                var snippet = lines.slice(i, Math.min(lines.length, i + 3)).join(" ")
                if (snippet.indexOf("wallpaper toggle") >= 0 || snippet.indexOf("quickshell:wallpaper-picker") >= 0) {
                    page.bindingState = "ok"
                    page.setBindingDetailRaw("Super + A → Wallpaper Picker")
                } else {
                    page.bindingState = "conflict"
                    page.setBindingDetail("settings.wallpaperpage.super_a_bound_to_value", { action: ln.trim() })
                }
                return
            }
        }
        page.bindingState = "missing"
        page.setBindingDetail("settings.wallpaperpage.super_a_keybind_not_found_in_hyprland_config")
    }
}
