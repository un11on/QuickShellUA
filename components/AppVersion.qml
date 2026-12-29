pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "VersionUtil.js" as VersionUtil

// AppVersion — single runtime reader of the root VERSION file.
// Every UI surface that displays the QuickShellUA version uses this singleton,
// so VERSION remains the only source of the installed version number.
QtObject {
    id: root

    property string version: ""
    property bool loaded: false
    property bool loadFailed: false

    readonly property string displayVersion: root.version !== "" ? root.version : "—"

    function reload() {
        versionFile.reload()
    }

    function _applyText(raw) {
        var text = String(raw === undefined || raw === null ? "" : raw).trim()
        var firstLine = text.split(/\r?\n/)[0].trim()
        var normalized = VersionUtil.normalizeVersion(firstLine)
        if (normalized !== "") {
            root.version = normalized
            root.loadFailed = false
        } else {
            root.version = ""
            root.loadFailed = true
        }
        root.loaded = true
    }

    property FileView versionFile: FileView {
        path: Quickshell.shellDir + "/VERSION"
        blockLoading: true
        onLoaded: root._applyText(text())
        onLoadFailed: {
            root.version = ""
            root.loadFailed = true
            root.loaded = true
        }
    }
}
