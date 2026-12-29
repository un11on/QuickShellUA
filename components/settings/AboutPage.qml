import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Quickshell.Io
import ".."
import "../VersionUtil.js" as VersionUtil

// AboutPage — QuickShellUA version information and update checking.
// Only the QuickShellUA GitHub repository is queried; the shell never
// downloads or installs updates automatically.
Item {
    id: root

    readonly property string apiUrl: "https://api.github.com/repos/un11on/QuickShellUA/releases?per_page=30"
    readonly property double autoCheckIntervalMs: 24 * 60 * 60 * 1000 // 24 hours

    property string state: "idle" // idle | checking | up_to_date | update_available | error
    property string latestVersion: ""
    property string releaseUrl: ""
    property double lastCheck: 0
    property string errorDetail: ""
    property bool checking: false

    property int _updateReqGen: 0

    readonly property string currentVersionText: AppVersion.displayVersion
    readonly property string latestVersionText: root.latestVersion !== "" ? root.latestVersion : "—"
    readonly property string lastCheckText: root.lastCheck > 0
        ? Qt.formatDateTime(new Date(root.lastCheck), "yyyy-MM-dd HH:mm")
        : "—"
    readonly property bool hasUpdate: root.state === "update_available" && root.releaseUrl !== ""

    readonly property string statusText: {
        switch (root.state) {
        case "checking": return I18n.t("settings.aboutpage.status_checking")
        case "up_to_date": return I18n.t("settings.aboutpage.status_up_to_date")
        case "update_available": return I18n.t("settings.aboutpage.status_update_available")
        case "error": return I18n.t("settings.aboutpage.status_error")
        default: return "—"
        }
    }

    readonly property color statusColor: {
        switch (root.state) {
        case "checking": return Theme.accentYellow
        case "up_to_date": return Theme.accentGreen
        case "update_available": return Theme.accent
        case "error": return Theme.accentRed
        default: return Theme.textMuted
        }
    }

    function _setStoredResult(result) {
        Config.setProp("Updates.lastCheck", result.lastCheck)
        Config.setProp("Updates.latestVersion", result.latestVersion)
        Config.setProp("Updates.releaseUrl", result.releaseUrl)
        Config.setProp("Updates.lastStatus", result.lastStatus)
    }

    function _restoreStoredResult() {
        var storedCheck = Number(Config.updatesLastCheck) || 0
        root.lastCheck = storedCheck
        root.latestVersion = String(Config.updatesLatestVersion || "")
        root.releaseUrl = String(Config.updatesReleaseUrl || "")
        var storedStatus = String(Config.updatesLastStatus || "")
        if (storedStatus === "error") {
            root.state = "error"
            root.errorDetail = ""
            return
        }
        if (root.latestVersion === "") {
            root.checkForUpdates(false)
            return
        }
        root.state = VersionUtil.isNewer(root.latestVersion, AppVersion.version)
            ? "update_available" : "up_to_date"
    }

    function _maybeAutoCheck() {
        if (!AppVersion.loaded || root.checking)
            return
        if (AppVersion.version === "") {
            root.state = "error"
            root.errorDetail = I18n.t("settings.aboutpage.error_version")
            return
        }
        var now = Date.now()
        var storedCheck = Number(Config.updatesLastCheck) || 0
        if (storedCheck > 0 && storedCheck <= now + 60000
                && now - storedCheck < root.autoCheckIntervalMs) {
            root._restoreStoredResult()
            return
        }
        root.checkForUpdates(false)
    }

    function _finishError(detail) {
        root.checking = false
        root.state = "error"
        root.errorDetail = detail
        var now = Date.now()
        root.lastCheck = now
        Config.setProp("Updates.lastCheck", now)
        Config.setProp("Updates.lastStatus", "error")
    }

    function _finishSuccess(latest) {
        root.checking = false
        root.errorDetail = ""
        root.latestVersion = latest.version
        root.releaseUrl = latest.url
        var nextState = VersionUtil.isNewer(latest.version, AppVersion.version)
            ? "update_available" : "up_to_date"
        root.state = nextState
        var now = Date.now()
        root.lastCheck = now
        root._setStoredResult({
            lastCheck: now,
            latestVersion: latest.version,
            releaseUrl: latest.url,
            lastStatus: nextState
        })
    }

    function checkForUpdates(manual) {
        if (root.checking)
            return
        if (AppVersion.version === "") {
            root.state = "error"
            root.errorDetail = I18n.t("settings.aboutpage.error_version")
            return
        }
        root.checking = true
        root.state = "checking"
        root.errorDetail = ""
        root._updateReqGen++
        var reqGen = root._updateReqGen
        HttpClient.get(root.apiUrl, {
            timeout: 8,
            headers: {
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "QuickShellUA"
            }
        }, function(resp) {
            if (reqGen !== root._updateReqGen)
                return
            if (!resp || resp.timeout) {
                root._finishError(I18n.t("settings.aboutpage.error_timeout"))
                return
            }
            if (!resp.ok) {
                root._finishError(I18n.t("settings.aboutpage.error_network"))
                return
            }
            var releases = null
            try {
                releases = JSON.parse(String(resp.body || ""))
            } catch (e) {
                releases = null
            }
            if (!Array.isArray(releases)) {
                root._finishError(I18n.t("settings.aboutpage.error_invalid_response"))
                return
            }
            var latest = VersionUtil.selectLatestStableRelease(releases)
            if (!latest) {
                root._finishError(I18n.t("settings.aboutpage.error_no_stable_release"))
                return
            }
            root._finishSuccess(latest)
        })
    }

    Component.onCompleted: root._maybeAutoCheck()

    Connections {
        target: AppVersion
        function onLoadedChanged() {
            if (AppVersion.loaded && root.state === "idle")
                root._maybeAutoCheck()
        }
        function onVersionChanged() {
            if (AppVersion.loaded && root.state === "idle")
                root._maybeAutoCheck()
        }
    }

    Component.onDestruction: {
        root._updateReqGen++
        if (updateCurlProc.running)
            updateCurlProc.running = false
        root.checking = false
    }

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
        Layout.minimumWidth: 0
        Layout.preferredWidth: 0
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

    component InfoRow: RowLayout {
        id: row
        property string label: ""
        property string value: ""
        property color valueColor: Theme.text

        Layout.fillWidth: true
        spacing: 12

        Text {
            text: row.label
            color: Theme.textSub
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 12
            Layout.preferredWidth: 190
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
        Text {
            text: row.value
            color: row.valueColor
            font.family: Theme.fontMono
            font.pixelSize: 12
            Layout.fillWidth: true
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
    }

    Flickable {
        id: pageScroll
        anchors.fill: parent
        contentWidth: width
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
            width: Math.min(pageScroll.width - 48, 680)
            x: Math.round((pageScroll.width - width) * 0.5)
            y: 12
            spacing: Theme.spaceLg

            SettingsPageHeader {
                title: I18n.t("settingssidebar.about")
                subtitle: I18n.t("settings.aboutpage.description")
            }

            InfoCard {
                title: I18n.t("settings.aboutpage.updates_title")
                SettingsSearchAnchor { settingId: "about.updates" }

                InfoRow {
                    label: I18n.t("settings.aboutpage.current_version")
                    value: root.currentVersionText
                }
                InfoRow {
                    label: I18n.t("settings.aboutpage.latest_version")
                    value: root.latestVersionText
                }
                InfoRow {
                    label: I18n.t("settings.aboutpage.status")
                    value: root.statusText
                    valueColor: root.statusColor
                }
                InfoRow {
                    label: I18n.t("settings.aboutpage.last_check")
                    value: root.lastCheckText
                }
                Text {
                    visible: root.errorDetail !== ""
                    Layout.fillWidth: true
                    text: root.errorDetail
                    color: Theme.accentRed
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }
                Text {
                    Layout.fillWidth: true
                    text: I18n.t("settings.aboutpage.auto_check_note")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        id: checkButton
                        Layout.preferredHeight: 32
                        Layout.preferredWidth: checkButtonText.implicitWidth + 28
                        radius: Theme.radiusMd
                        color: root.checking || AppVersion.version === ""
                            ? Theme.bgSurface
                            : (checkMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                        border.color: root.checking || AppVersion.version === ""
                            ? Theme.glassBorder
                            : (checkMa.containsMouse ? Theme.accent : Theme.glassBorderHover)
                        border.width: 1
                        opacity: root.checking || AppVersion.version === "" ? 0.6 : 1

                        Text {
                            id: checkButtonText
                            anchors.centerIn: parent
                            text: I18n.t("settings.aboutpage.check_button")
                            color: root.checking || AppVersion.version === ""
                                ? Theme.textMuted : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.bold: true
                        }

                        MouseArea {
                            id: checkMa
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !root.checking && AppVersion.version !== ""
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.checkForUpdates(true)
                        }
                    }

                    Rectangle {
                        id: releaseButton
                        visible: root.hasUpdate
                        Layout.preferredHeight: 32
                        Layout.preferredWidth: releaseButtonText.implicitWidth + 28
                        radius: Theme.radiusMd
                        color: releaseMa.containsMouse
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                        border.color: Theme.accent
                        border.width: 1

                        Text {
                            id: releaseButtonText
                            anchors.centerIn: parent
                            text: I18n.t("settings.aboutpage.open_release")
                            color: Theme.accent
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.bold: true
                        }

                        MouseArea {
                            id: releaseMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Qt.openUrlExternally(root.releaseUrl)
                        }
                    }

                    Item { Layout.fillWidth: true }
                }
            }

            InfoCard {
                title: I18n.t("settings.aboutpage.screenshot_mode_section")
                SettingsSearchAnchor { settingId: "about.screenshot_mode" }

                Item {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: Math.max(screenshotTextCol.implicitHeight, screenshotToggle.height)

                    Column {
                        id: screenshotTextCol
                        anchors.left: parent.left
                        anchors.right: screenshotToggle.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: I18n.t("settings.aboutpage.screenshot_mode_title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            width: parent.width
                            text: I18n.t("settings.aboutpage.screenshot_mode_desc")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }

                    Rectangle {
                        id: screenshotToggle
                        anchors.right: parent.right
                        anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 44
                        height: 24
                        radius: 12
                        z: 5
                        color: Config.screenshotMode ? Theme.accent : Theme.bgSurface
                        border.color: Config.screenshotMode
                            ? Theme.accent
                            : (screenshotMa.containsMouse ? Theme.accent : Theme.glassBorderHover)
                        border.width: 1
                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                        Rectangle {
                            x: Config.screenshotMode ? parent.width - width - 3 : 3
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18
                            height: 18
                            radius: 9
                            color: Config.screenshotMode ? Theme.bgBase : Theme.textSub
                            Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                        }

                        MouseArea {
                            id: screenshotMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.setProp("Interface.screenshotMode", !Config.screenshotMode)
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.softBorder
                    opacity: 0.6
                }

                // Video Showcase Mode (OBS): disables no_screen_share & Privacy Auto-DND live
                Item {
                    Layout.fillWidth: true
                    implicitHeight: Math.max(videoShowcaseTextCol.implicitHeight, videoShowcaseToggle.height)

                    Column {
                        id: videoShowcaseTextCol
                        anchors.left: parent.left
                        anchors.right: videoShowcaseToggle.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: I18n.t("settings.aboutpage.video_showcase_title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            width: parent.width
                            text: I18n.t("settings.aboutpage.video_showcase_desc")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }

                    Rectangle {
                        id: videoShowcaseToggle
                        anchors.right: parent.right
                        anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 44
                        height: 24
                        radius: 12
                        z: 5
                        color: Config.videoShowcaseMode ? Theme.accent : Theme.bgSurface
                        border.color: Config.videoShowcaseMode
                            ? Theme.accent
                            : (videoShowcaseMa.containsMouse ? Theme.accent : Theme.glassBorderHover)
                        border.width: 1
                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                        Rectangle {
                            x: Config.videoShowcaseMode ? parent.width - width - 3 : 3
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18
                            height: 18
                            radius: 9
                            color: Config.videoShowcaseMode ? Theme.bgBase : Theme.textSub
                            Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                        }

                        MouseArea {
                            id: videoShowcaseMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.setProp("Interface.videoShowcaseMode", !Config.videoShowcaseMode)
                        }
                    }
                }
            }

            InfoCard {
                title: I18n.t("settings.aboutpage.keybinds_title")
                SettingsSearchAnchor { settingId: "about.keybinds" }

                Repeater {
                    model: [
                        { labelKey: "settings.aboutpage.kb_dashboard",  keys: "SUPER + Z" },
                        { labelKey: "settings.aboutpage.kb_palette",    keys: "SUPER + D" },
                        { labelKey: "settings.aboutpage.kb_clipboard",  keys: "SUPER + C" },
                        { labelKey: "settings.aboutpage.kb_wallpaper",  keys: "SUPER + A" },
                        { labelKey: "settings.aboutpage.kb_overview",   keys: "SUPER + TAB" },
                        { labelKey: "settings.aboutpage.kb_power",      keys: "SUPER + ESC" },
                        { labelKey: "settings.aboutpage.kb_ws_icons",   keys: "SUPER + X" },
                        { labelKey: "settings.aboutpage.kb_osd",        keys: "VOL / BRI / LOCK" }
                    ]

                    delegate: Item {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        implicitHeight: 26

                        Text {
                            anchors.left: parent.left
                            anchors.right: keyPill.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.t(modelData.labelKey)
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            id: keyPill
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: keyText.implicitWidth + 16
                            height: 22
                            radius: 8
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.11)
                            border.width: 1
                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.36)

                            Text {
                                id: keyText
                                anchors.centerIn: parent
                                text: modelData.keys
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.bold: true
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    Layout.bottomMargin: 2
                    implicitHeight: 1
                    color: Theme.softBorder
                }

                SectionTitle {
                    text: I18n.t("settings.aboutpage.keybinds_rmb_title")
                }

                Repeater {
                    model: [
                        { labelKey: "settings.aboutpage.kb_rmb_wifi",   keysKey: "settings.aboutpage.kb_rmb_wifi_key" },
                        { labelKey: "settings.aboutpage.kb_rmb_bt",     keysKey: "settings.aboutpage.kb_rmb_bt_key" },
                        { labelKey: "settings.aboutpage.kb_rmb_volume", keysKey: "settings.aboutpage.kb_rmb_volume_key" },
                        { labelKey: "settings.aboutpage.kb_rmb_mic",    keysKey: "settings.aboutpage.kb_rmb_mic_key" },
                        { labelKey: "settings.aboutpage.kb_rmb_dnd",    keysKey: "settings.aboutpage.kb_rmb_dnd_key" }
                    ]

                    delegate: Item {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        implicitHeight: 26

                        Text {
                            anchors.left: parent.left
                            anchors.right: rmbPill.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.t(modelData.labelKey)
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            id: rmbPill
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: rmbText.implicitWidth + 16
                            height: 22
                            radius: 8
                            color: Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.55)
                            border.width: 1
                            border.color: Theme.softBorder

                            Text {
                                id: rmbText
                                anchors.centerIn: parent
                                text: I18n.t(modelData.keysKey)
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.bold: true
                            }
                        }
                    }
                }
            }

            // ---- Memory & Performance Diagnostics (on-demand via `memory.status` RPC) ----
            SettingsCard {
                id: perfCard
                property var perfData: null
                property bool perfLoading: false

                function refreshPerf() {
                    perfLoading = true
                    DaemonService.request("memory", "status", {
                        thresholdMiB: Config.diagnosticsMemoryPressureThresholdMiB
                    }, function(ok, data) {
                        perfCard.perfLoading = false
                        if (ok && data)
                            perfCard.perfData = data
                    })
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            text: I18n.t("settings.aboutpage.perf_title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: perfCard.perfData
                                ? ("RSS " + (Number(perfCard.perfData.vmRssKiB || 0) / 1024).toFixed(1) + " MiB · "
                                   + "PSS " + (Number(perfCard.perfData.pssKiB || 0) / 1024).toFixed(1) + " MiB · "
                                   + "shmem " + Number(perfCard.perfData.cgroupShmemMiB || 0).toFixed(1) + " MiB · "
                                   + "JSGC " + (perfCard.perfData.jsgcRegions || 0) + " / JIT " + (perfCard.perfData.jitRegions || 0))
                                : I18n.t("settings.aboutpage.perf_hint")
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }

                    StudioButton {
                        label: perfCard.perfLoading ? "…" : I18n.t("settings.aboutpage.perf_check")
                        primary: true
                        onClicked: perfCard.refreshPerf()
                    }

                    StudioButton {
                        label: "GC"
                        primary: false
                        onClicked: {
                            gc()
                            Qt.callLater(perfCard.refreshPerf)
                        }
                    }
                }
            }
        }
    }
}
