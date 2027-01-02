import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Quickshell
import Quickshell.Io
import ".."
import "../widgets"
import "../VersionUtil.js" as VersionUtil

// AboutPage — QuickShellUA version information, verified shell self-update/rollback,
// portable profile (.qsua-profile) export/import, and diagnostics.
Item {
    id: root

    readonly property string selfUpdateScript: Quickshell.shellDir + "/scripts/self_update.sh"
    readonly property string launcherScript: Quickshell.shellDir + "/scripts/obriy-launch.sh"
    readonly property string profileIoScript: Quickshell.shellDir + "/scripts/profile_io.py"

    function restartShell() {
        Quickshell.execDetached([
            "sh", "-c",
            "sleep 0.15; exec \"$1\" --detach",
            "--",
            root.launcherScript
        ])
    }
    readonly property double autoCheckIntervalMs: 24 * 60 * 60 * 1000 // 24 hours

    property string updateState: "idle" // idle | checking | up_to_date | update_available | error
    property string latestVersion: ""
    property string latestTag: ""
    property string releaseUrl: ""
    property bool hasManifest: true
    property double lastCheck: 0
    property string errorDetail: ""
    property bool checking: false

    // Self-update & rollback state
    property bool hasPrevious: false
    property string previousVersion: ""
    property bool updating: false
    property bool rollingBack: false
    property bool confirmRollback: false
    property string updateStage: "" // downloading | verifying | installing | done | error
    property real updateProgress: 0.0
    property string updateFeedback: ""
    property bool updateFeedbackOk: true

    // Portable .qsua-profile state
    property bool profileBusy: false
    property string profileMessage: ""
    property bool profileMessageOk: true

    property int _updateReqGen: 0

    readonly property string currentVersionText: AppVersion.displayVersion
    readonly property string latestVersionText: root.latestVersion !== "" ? ("v" + root.latestVersion) : "—"
    readonly property string lastCheckText: root.lastCheck > 0
        ? Qt.formatDateTime(new Date(root.lastCheck), "yyyy-MM-dd HH:mm")
        : "—"
    readonly property bool hasUpdate: root.updateState === "update_available" && root.latestVersion !== ""

    readonly property string updateStageText: {
        switch (root.updateStage) {
        case "downloading": return I18n.t("settings.aboutpage.stage_downloading")
        case "verifying": return I18n.t("settings.aboutpage.stage_verifying")
        case "installing": return I18n.t("settings.aboutpage.stage_installing")
        case "done": return I18n.t("settings.aboutpage.stage_done")
        default: return ""
        }
    }

    readonly property string statusText: {
        switch (root.updateState) {
        case "checking": return I18n.t("settings.aboutpage.status_checking")
        case "up_to_date": return I18n.t("settings.aboutpage.status_up_to_date")
        case "update_available": return I18n.t("settings.aboutpage.status_update_available")
        case "error": return I18n.t("settings.aboutpage.status_error")
        default: return "—"
        }
    }

    readonly property color statusColor: {
        switch (root.updateState) {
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
            root.updateState = "error"
            root.errorDetail = ""
            return
        }
        if (root.latestVersion === "") {
            root.checkForUpdates(false)
            return
        }
        root.updateState = VersionUtil.isNewer(root.latestVersion, AppVersion.version)
            ? "update_available" : "up_to_date"
    }

    function _maybeAutoCheck() {
        if (Paths.immutable)
            return
        if (!AppVersion.loaded || root.checking)
            return
        if (AppVersion.version === "") {
            root.updateState = "error"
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
        root.updateState = "error"
        root.errorDetail = detail
        var now = Date.now()
        root.lastCheck = now
        Config.setProp("Updates.lastCheck", now)
        Config.setProp("Updates.lastStatus", "error")
    }

    function _finishSuccess(latest) {
        root.checking = false
        root.errorDetail = ""
        var normVer = VersionUtil.normalizeVersion(String(latest.version || ""))
        if (normVer === "") {
            root._finishError(I18n.t("settings.aboutpage.error_invalid_response"))
            return
        }
        root.latestVersion = normVer
        root.latestTag = String(latest.tag || ("v" + normVer))
        root.releaseUrl = String(latest.url || "")
        root.hasManifest = latest.hasManifest !== false
        var nextState = VersionUtil.isNewer(normVer, AppVersion.version)
            ? "update_available" : "up_to_date"
        root.updateState = nextState
        var now = Date.now()
        root.lastCheck = now
        root._setStoredResult({
            lastCheck: now,
            latestVersion: normVer,
            releaseUrl: root.releaseUrl,
            lastStatus: nextState
        })
    }

    function refreshRollbackStatus() {
        if (Paths.immutable) {
            root.hasPrevious = false
            root.previousVersion = ""
            return
        }
        if (!statusProc.running)
            statusProc.running = true
    }

    function checkForUpdates(manual) {
        if (Paths.immutable || root.checking || root.updating || root.rollingBack)
            return
        if (AppVersion.version === "") {
            root.updateState = "error"
            root.errorDetail = I18n.t("settings.aboutpage.error_version")
            return
        }
        root.checking = true
        root.updateState = "checking"
        root.errorDetail = ""
        if (manual)
            root.updateFeedback = ""
        root._updateReqGen++
        checkProc._outBuf = ""
        checkProc.running = true
    }

    function startShellUpdate() {
        if (Paths.immutable || root.updating || root.rollingBack || !root.hasUpdate)
            return
        if (!root.hasManifest) {
            if (root.releaseUrl !== "")
                Qt.openUrlExternally(root.releaseUrl)
            return
        }
        root.confirmRollback = false
        root.updating = true
        root.updateFeedback = ""
        root.errorDetail = ""
        root.updateStage = "downloading"
        root.updateProgress = 0.08
        var tagArg = root.latestTag !== "" ? root.latestTag : ("v" + root.latestVersion)
        LiveActivityService.start({
            id: "shell-update",
            title: I18n.t("settings.aboutpage.capsule_updating_title", { version: "v" + root.latestVersion }),
            detail: I18n.t("settings.aboutpage.stage_downloading"),
            glyph: "󰚰",
            progress: 0.08,
            persistent: true,
            source: "updater"
        })
        updateActionProc._failedMsg = ""
        updateActionProc.command = ["bash", root.selfUpdateScript, "update", tagArg]
        updateActionProc.running = true
    }

    function startShellRollback() {
        if (Paths.immutable || root.updating || root.rollingBack || !root.hasPrevious)
            return
        root.confirmRollback = false
        root.rollingBack = true
        root.updateFeedback = ""
        root.errorDetail = ""
        root.updateStage = "installing"
        root.updateProgress = 0.35
        LiveActivityService.start({
            id: "shell-update",
            title: I18n.t("settings.aboutpage.capsule_rollback_title"),
            detail: I18n.t("settings.aboutpage.stage_installing"),
            glyph: "󰕌",
            progress: 0.35,
            persistent: true,
            source: "updater"
        })
        updateActionProc._failedMsg = ""
        updateActionProc.command = ["bash", root.selfUpdateScript, "rollback"]
        updateActionProc.running = true
    }

    function exportProfileInteractive() {
        if (root.profileBusy)
            return
        Config.flushSave()
        root.profileBusy = true
        root.profileMessage = ""
        profileProc._outBuf = ""
        profileProc.command = [
            "env",
            "QSUA_CONFIG_DIR=" + Paths.configDir,
            "QSUA_STATE_DIR=" + Paths.stateDir,
            "python3",
            root.profileIoScript,
            "pick-export"
        ]
        profileProc.running = true
    }

    function importProfileInteractive() {
        if (root.profileBusy)
            return
        Config.flushSave()
        root.profileBusy = true
        root.profileMessage = ""
        profileProc._outBuf = ""
        profileProc.command = [
            "env",
            "QSUA_CONFIG_DIR=" + Paths.configDir,
            "QSUA_STATE_DIR=" + Paths.stateDir,
            "python3",
            root.profileIoScript,
            "pick-import"
        ]
        profileProc.running = true
    }

    Process {
        id: statusProc
        property string _outBuf: ""
        command: ["bash", root.selfUpdateScript, "status"]
        stdout: SplitParser {
            onRead: function(line) {
                statusProc._outBuf = line.trim()
            }
        }
        onExited: function() {
            var raw = statusProc._outBuf
            statusProc._outBuf = ""
            if (!raw) return
            try {
                var obj = JSON.parse(raw)
                if (obj && obj.ok) {
                    root.hasPrevious = obj.hasPrevious === true
                    root.previousVersion = String(obj.previousVersion || "")
                }
            } catch (e) {}
        }
    }

    Process {
        id: checkProc
        property string _outBuf: ""
        command: ["bash", root.selfUpdateScript, "check"]
        stdout: SplitParser {
            onRead: function(line) {
                if (line && line.trim() !== "")
                    checkProc._outBuf = line.trim()
            }
        }
        onExited: function(exitCode) {
            var raw = checkProc._outBuf
            checkProc._outBuf = ""
            if (exitCode !== 0 || !raw) {
                root._finishError(I18n.t("settings.aboutpage.error_network"))
                return
            }
            var data = null
            try {
                data = JSON.parse(raw)
            } catch (e) {
                data = null
            }
            if (!data) {
                root._finishError(I18n.t("settings.aboutpage.error_invalid_response"))
                return
            }
            if (data.hasPrevious !== undefined) {
                root.hasPrevious = data.hasPrevious === true
                root.previousVersion = String(data.previousVersion || "")
            }
            if (!data.ok || !data.version) {
                root._finishError(I18n.t("settings.aboutpage.error_network"))
                return
            }
            root._finishSuccess({
                version: data.version,
                tag: data.tag || ("v" + data.version),
                url: data.releaseUrl || "",
                hasManifest: data.hasManifest !== false
            })
        }
    }

    Process {
        id: updateActionProc
        property string _failedMsg: ""
        stdout: SplitParser {
            onRead: function(line) {
                var s = String(line || "").trim()
                if (!s) return
                if (s.indexOf("STAGE|") === 0) {
                    var parts = s.split("|")
                    var stg = parts[1] || ""
                    var prog = Number(parts[2] || 0)
                    root.updateStage = stg
                    if (!isNaN(prog))
                        root.updateProgress = Math.max(0, Math.min(1, prog))
                    var label = root.updateStageText
                    LiveActivityService.update("shell-update", {
                        detail: label,
                        progress: root.updateProgress
                    })
                } else if (s.indexOf("ERROR|") === 0) {
                    var eparts = s.split("|")
                    updateActionProc._failedMsg = eparts.slice(2).join("|") || eparts[1] || "Update error"
                } else if (s.indexOf("RESULT|") === 0) {
                    var jsonPart = s.slice(7)
                    try {
                        var res = JSON.parse(jsonPart)
                        if (res && res.ok) {
                            root.hasPrevious = res.hasPrevious === true
                            if (res.previousVersion !== undefined)
                                root.previousVersion = String(res.previousVersion || "")
                            AppVersion.reload()
                            if (res.action === "rollback") {
                                root.updateFeedbackOk = true
                                root.updateFeedback = I18n.t("settings.aboutpage.rollback_done_msg", {
                                    version: res.version ? ("v" + res.version) : ""
                                })
                                if (root.latestVersion !== "" && res.version) {
                                    root.updateState = VersionUtil.isNewer(root.latestVersion, String(res.version))
                                        ? "update_available" : "up_to_date"
                                }
                            } else {
                                root.updateFeedbackOk = true
                                root.updateFeedback = I18n.t("settings.aboutpage.update_done_msg", {
                                    version: "v" + String(res.version || root.latestVersion)
                                })
                                root.updateState = "up_to_date"
                                Config.setProp("Updates.lastStatus", "up_to_date")
                            }
                        }
                    } catch (e) {}
                }
            }
        }
        onExited: function(exitCode) {
            var wasRollback = root.rollingBack
            root.updating = false
            root.rollingBack = false
            if (exitCode === 0 && updateActionProc._failedMsg === "") {
                root.updateStage = "done"
                root.updateProgress = 1.0
                LiveActivityService.finish("shell-update", {
                    failed: false,
                    progress: 1.0,
                    detail: I18n.t("settings.aboutpage.stage_done")
                })
            } else {
                root.updateStage = "error"
                var errMsg = updateActionProc._failedMsg !== ""
                    ? updateActionProc._failedMsg
                    : (wasRollback
                        ? I18n.t("settings.aboutpage.rollback_failed_msg")
                        : I18n.t("settings.aboutpage.update_failed_msg"))
                root.updateFeedbackOk = false
                root.updateFeedback = errMsg
                LiveActivityService.finish("shell-update", {
                    failed: true,
                    detail: errMsg
                })
            }
            root.refreshRollbackStatus()
        }
    }

    Process {
        id: profileProc
        property string _outBuf: ""
        stdout: SplitParser {
            onRead: function(line) {
                if (line && line.trim() !== "")
                    profileProc._outBuf = line.trim()
            }
        }
        onExited: function(exitCode) {
            root.profileBusy = false
            var raw = profileProc._outBuf
            profileProc._outBuf = ""
            if (!raw) {
                if (exitCode !== 0) {
                    root.profileMessageOk = false
                    root.profileMessage = I18n.t("settings.aboutpage.profile_error_generic")
                }
                return
            }
            var obj = null
            try {
                obj = JSON.parse(raw)
            } catch (e) {
                obj = null
            }
            if (!obj) {
                root.profileMessageOk = false
                root.profileMessage = I18n.t("settings.aboutpage.profile_error_generic")
                return
            }
            if (obj.cancelled === true) {
                return
            }
            if (obj.ok === true) {
                root.profileMessageOk = true
                if (obj.action === "import") {
                    Config.reloadFromDisk()
                    WidgetStorage.reload()
                    root.profileMessage = I18n.t("settings.aboutpage.profile_imported_ok", {
                        file: String(obj.fileName || ".qsua-profile")
                    })
                } else {
                    root.profileMessage = I18n.t("settings.aboutpage.profile_exported_ok", {
                        file: String(obj.path || obj.fileName || ".qsua-profile")
                    })
                }
            } else {
                root.profileMessageOk = false
                root.profileMessage = I18n.t("settings.aboutpage.profile_error_detail", {
                    error: String(obj.error || I18n.t("settings.aboutpage.profile_error_generic"))
                })
            }
        }
    }

    Component.onCompleted: {
        root.refreshRollbackStatus()
        root._maybeAutoCheck()
    }

    Connections {
        target: AppVersion
        function onLoadedChanged() {
            if (AppVersion.loaded && root.updateState === "idle")
                root._maybeAutoCheck()
        }
        function onVersionChanged() {
            if (AppVersion.loaded) {
                if (root.updateState === "idle")
                    root._maybeAutoCheck()
                else if (root.latestVersion !== "")
                    root.updateState = VersionUtil.isNewer(root.latestVersion, AppVersion.version)
                        ? "update_available" : "up_to_date"
            }
        }
    }

    Component.onDestruction: {
        root._updateReqGen++
        if (checkProc.running)
            checkProc.running = false
        if (statusProc.running)
            statusProc.running = false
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

            // ---- Shell Updates & Rollback ----
            SettingsCard {
                title: I18n.t("settings.aboutpage.updates_section")
                hint: root.lastCheck > 0 ? (I18n.t("settings.aboutpage.last_check") + ": " + root.lastCheckText) : ""
                listMode: true

                SettingsSearchAnchor { settingId: "about.updates" }

                SettingsRow {
                    title: I18n.t("settings.aboutpage.current_version")
                    subtitle: root.errorDetail !== "" ? root.errorDetail : root.statusText
                    showDivider: true

                    RowLayout {
                        spacing: 8

                        // Current version pill
                        Rectangle {
                            Layout.preferredHeight: 24
                            Layout.preferredWidth: curVerLabel.implicitWidth + 16
                            radius: 7
                            color: Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.65)
                            border.width: 1
                            border.color: Theme.softBorder

                            Text {
                                id: curVerLabel
                                anchors.centerIn: parent
                                text: "v" + root.currentVersionText
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }

                        // Available version badge
                        Rectangle {
                            visible: root.hasUpdate
                            Layout.preferredHeight: 24
                            Layout.preferredWidth: newVerBadgeText.implicitWidth + 16
                            radius: 7
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                            border.width: 1
                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.5)

                            Text {
                                id: newVerBadgeText
                                anchors.centerIn: parent
                                text: "v" + root.latestVersion
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.bold: true
                            }
                        }
                    }
                }

                // Live progress row during update / rollback
                Rectangle {
                    visible: root.updating || root.rollingBack
                    Layout.fillWidth: true
                    implicitHeight: 54
                    color: "transparent"

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        anchors.topMargin: 10
                        anchors.bottomMargin: 10
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: root.updateStageText
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: Math.round(root.updateProgress * 100) + "%"
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 4
                            radius: 2
                            color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.6)

                            Rectangle {
                                width: Math.round(parent.width * Math.max(0.04, root.updateProgress))
                                height: parent.height
                                radius: 2
                                color: Theme.accent
                                Behavior on width {
                                    enabled: Theme.animEnabled
                                    NumberAnimation { duration: 160 }
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spaceLg
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.softBorder
                        opacity: 0.7
                    }
                }

                // Action buttons row
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: actionsWrap.implicitHeight + 24
                    color: "transparent"

                    ColumnLayout {
                        id: actionsWrap
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        spacing: 10

                        Text {
                            visible: Paths.immutable
                            Layout.fillWidth: true
                            text: I18n.t("updates.immutable_hint")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }

                        Flow {
                            visible: !Paths.immutable
                            Layout.fillWidth: true
                            spacing: 8

                            StudioButton {
                                label: root.checking
                                    ? I18n.t("settings.aboutpage.status_checking")
                                    : I18n.t("settings.aboutpage.check_button")
                                primary: !root.hasUpdate
                                enabled: !root.checking && !root.updating && !root.rollingBack && AppVersion.version !== ""
                                onClicked: root.checkForUpdates(true)
                            }

                            StudioButton {
                                visible: root.hasUpdate
                                label: I18n.t("settings.aboutpage.update_to_version", { version: "v" + root.latestVersion })
                                primary: true
                                enabled: !root.updating && !root.rollingBack
                                onClicked: root.startShellUpdate()
                            }

                            StudioButton {
                                visible: root.hasPrevious && !root.confirmRollback
                                label: root.previousVersion !== ""
                                    ? I18n.t("settings.aboutpage.rollback_to_version", { version: "v" + root.previousVersion })
                                    : I18n.t("settings.aboutpage.rollback_button")
                                primary: false
                                enabled: !root.updating && !root.rollingBack
                                onClicked: root.confirmRollback = true
                            }

                            StudioButton {
                                visible: root.releaseUrl !== ""
                                label: I18n.t("settings.aboutpage.open_release")
                                primary: false
                                onClicked: Qt.openUrlExternally(root.releaseUrl)
                            }

                            StudioButton {
                                label: I18n.t("powerpanel.restart")
                                primary: false
                                enabled: !root.updating && !root.rollingBack
                                onClicked: root.restartShell()
                            }
                        }

                        // Inline rollback confirmation (preserves settings.json)
                        RowLayout {
                            visible: root.confirmRollback
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("settings.aboutpage.rollback_confirm_hint")
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                wrapMode: Text.WordWrap
                            }

                            StudioButton {
                                label: I18n.t("settings.aboutpage.rollback_confirm_yes")
                                primary: true
                                enabled: !root.updating && !root.rollingBack
                                onClicked: root.startShellRollback()
                            }

                            StudioButton {
                                label: I18n.t("settings.aboutpage.rollback_confirm_cancel")
                                primary: false
                                onClicked: root.confirmRollback = false
                            }
                        }

                        Text {
                            visible: root.updateFeedback !== ""
                            Layout.fillWidth: true
                            text: root.updateFeedback
                            color: root.updateFeedbackOk ? Theme.accentGreen : Theme.accentRed
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }

            // ---- Portable Profile (.qsua-profile) Export & Import ----
            SettingsCard {
                title: I18n.t("settings.aboutpage.profile_section")
                listMode: true

                SettingsSearchAnchor { settingId: "about.profile" }

                SettingsRow {
                    title: I18n.t("settings.aboutpage.profile_row_title")
                    subtitle: I18n.t("settings.aboutpage.profile_row_desc")
                    showDivider: root.profileMessage !== ""

                    StudioButton {
                        label: I18n.t("settings.aboutpage.profile_export_btn")
                        primary: false
                        enabled: !root.profileBusy
                        onClicked: root.exportProfileInteractive()
                    }

                    StudioButton {
                        label: I18n.t("settings.aboutpage.profile_import_btn")
                        primary: false
                        enabled: !root.profileBusy
                        onClicked: root.importProfileInteractive()
                    }
                }

                Rectangle {
                    visible: root.profileMessage !== ""
                    Layout.fillWidth: true
                    implicitHeight: profileMsgLabel.implicitHeight + 18
                    color: "transparent"

                    Text {
                        id: profileMsgLabel
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceLg
                        anchors.rightMargin: Theme.spaceLg
                        text: root.profileMessage
                        color: root.profileMessageOk ? Theme.accentGreen : Theme.accentRed
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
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

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.softBorder
                    opacity: 0.6
                }

                // Redact / Pixelate tool in qsua shot
                Item {
                    Layout.fillWidth: true
                    implicitHeight: Math.max(redactTextCol.implicitHeight, redactToggle.height)

                    Column {
                        id: redactTextCol
                        anchors.left: parent.left
                        anchors.right: redactToggle.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: I18n.t("settings.aboutpage.shot_redact_title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            width: parent.width
                            text: I18n.t("settings.aboutpage.shot_redact_desc")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }

                    Rectangle {
                        id: redactToggle
                        anchors.right: parent.right
                        anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 44
                        height: 24
                        radius: 12
                        z: 5
                        color: Config.shotEnableRedactTool ? Theme.accent : Theme.bgSurface
                        border.color: Config.shotEnableRedactTool
                            ? Theme.accent
                            : (redactMa.containsMouse ? Theme.accent : Theme.glassBorderHover)
                        border.width: 1
                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                        Rectangle {
                            x: Config.shotEnableRedactTool ? parent.width - width - 3 : 3
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18
                            height: 18
                            radius: 9
                            color: Config.shotEnableRedactTool ? Theme.bgBase : Theme.textSub
                            Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                        }

                        MouseArea {
                            id: redactMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.setProp("Shot.enableRedactTool", !Config.shotEnableRedactTool)
                        }
                    }
                }

                // Pixelate block size selector (Середній 14 px / Великий 24 px)
                RowLayout {
                    visible: Config.shotEnableRedactTool
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: I18n.t("settings.aboutpage.shot_redact_block_size")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }

                    Repeater {
                        model: [
                            { size: 14, key: "settings.aboutpage.shot_redact_size_medium" },
                            { size: 24, key: "settings.aboutpage.shot_redact_size_large" }
                        ]

                        delegate: Rectangle {
                            id: bsChip
                            required property var modelData
                            readonly property bool active: Config.shotRedactBlockSize === modelData.size

                            Layout.preferredHeight: 26
                            Layout.preferredWidth: bsTxt.implicitWidth + 18
                            radius: 8
                            color: active
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : Theme.bgSurface
                            border.width: 1
                            border.color: active ? Theme.accent : Theme.softBorder

                            Text {
                                id: bsTxt
                                anchors.centerIn: parent
                                text: I18n.t(bsChip.modelData.key)
                                color: bsChip.active ? Theme.accent : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: bsChip.active ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.setProp("Shot.redactBlockSize", bsChip.modelData.size)
                            }
                        }
                    }
                }
            }

            ScreenRecordCard {
                Layout.fillWidth: true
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
                        { labelKey: "settings.aboutpage.kb_magnifier",  keys: "SUPER + SCROLL" },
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

            // ---------------- Монітор системних оновлень (Тихе вікно) ----------------
            SettingsCard {
                Layout.fillWidth: true

                SettingsToggleRow {
                    title: I18n.t("updates.settings_title")
                    subtitle: UpdateMonitorService.count > 0
                        ? I18n.t("updates.capsule_title", { count: UpdateMonitorService.count })
                        : I18n.t("updates.settings_subtitle", { hours: Config.updatesIntervalHours })
                    checked: Config.updatesEnabled
                    onToggled: Config.setProp("Updates.enabled", !Config.updatesEnabled)
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: Theme.hairline
                    color: Theme.softBorder
                    opacity: 0.7
                }

                SettingsRow {
                    title: I18n.t("updates.quiet_window_title")
                    subtitle: I18n.t("updates.quiet_window_desc")
                    showDivider: false

                    SettingsSwitch {
                        checked: Config.updatesQuietWindowEnabled
                        onToggled: Config.setProp("Updates.quietWindowEnabled", !Config.updatesQuietWindowEnabled)
                    }

                    StudioButton {
                        label: UpdateMonitorService.checking ? "…" : I18n.t("updates.check_now")
                        primary: true
                        onClicked: UpdateMonitorService.checkNow()
                    }
                }
            }
        }
    }
}
