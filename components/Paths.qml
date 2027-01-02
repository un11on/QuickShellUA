pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// Paths — single source of truth for QuickShellUA runtime paths.
//
// Separates the potentially read-only shell tree (`Quickshell.shellDir`, e.g.
// `/nix/store/...` or `/usr/share/quickshellua`) from mutable user config,
// state, data, and cache directories:
//   • Legacy mode (`!immutable`, e.g. writable `~/.config/quickshell`):
//     keeps `configDir` and `stateDir` equal to `Quickshell.shellDir` so
//     existing installations continue reading/writing 1-to-1 with zero churn.
//   • Immutable / declarative mode (`QSUA_IMMUTABLE=1`, `/nix/store/*`, `/usr/*`):
//     routes mutable files strictly to XDG directories (`quickshellua`).
// ============================================================================
QtObject {
    id: root

    readonly property string home: {
        var h = String(Quickshell.env("HOME") || "").trim().replace(/\/+$/, "")
        return h.length > 0 ? h : "/tmp"
    }

    readonly property string shellRoot: String(Quickshell.shellDir || "").replace(/\/+$/, "")

    function _xdg(varName, fallbackSuffix) {
        var v = String(Quickshell.env(varName) || "").trim().replace(/\/+$/, "")
        if (v.length > 0)
            return v
        return root.home + fallbackSuffix
    }

    function _envPath(varName) {
        return String(Quickshell.env(varName) || "").trim().replace(/\/+$/, "")
    }

    // True when running from an immutable store (/nix/store/*, /usr/*) or explicitly opted in.
    readonly property bool immutable: {
        var flag = String(Quickshell.env("QSUA_IMMUTABLE") || "").trim()
        if (flag === "1" || flag.toLowerCase() === "true")
            return true
        return root.shellRoot.indexOf("/nix/store/") === 0
            || root.shellRoot.indexOf("/usr/") === 0
    }

    // Writable tree layout (`~/.config/quickshell`) unless immutable mode is active.
    readonly property bool legacyLayout: !root.immutable

    readonly property string legacyShellConfigDir: root._xdg("XDG_CONFIG_HOME", "/.config") + "/quickshell"

    readonly property string configDir: {
        var overrideDir = root._envPath("QSUA_CONFIG_DIR")
        if (overrideDir.length > 0)
            return overrideDir
        if (root.legacyLayout)
            return root.shellRoot
        return root._xdg("XDG_CONFIG_HOME", "/.config") + "/quickshellua"
    }

    readonly property string stateDir: {
        var overrideDir = root._envPath("QSUA_STATE_DIR")
        if (overrideDir.length > 0)
            return overrideDir
        if (root.legacyLayout)
            return root.shellRoot
        return root._xdg("XDG_STATE_HOME", "/.local/state") + "/quickshellua"
    }

    readonly property string dataDir: {
        var overrideDir = root._envPath("QSUA_DATA_DIR")
        if (overrideDir.length > 0)
            return overrideDir
        return root._xdg("XDG_DATA_HOME", "/.local/share") + "/quickshellua"
    }

    readonly property string cacheDir: {
        var overrideDir = root._envPath("QSUA_CACHE_DIR")
        if (overrideDir.length > 0)
            return overrideDir
        return root._xdg("XDG_CACHE_HOME", "/.cache") + "/quickshellua"
    }

    readonly property string whisperModelDir: root.dataDir + "/whisper"
    readonly property string paletteCacheDir: root.cacheDir + "/palette"
    // Bundled Obriy signature wallpaper resolved dynamically from the active shell
    // install tree (~/.config/quickshell, /usr/share/quickshellua, or /nix/store/...).
    readonly property string defaultWallpaperPath: root.shellRoot !== ""
        ? (root.shellRoot + "/assets/obriy-wallpaper.jpg")
        : ""

    readonly property string qsuaBin: {
        var envBin = String(Quickshell.env("QSUA_BIN") || "").trim()
        if (envBin.length > 0)
            return envBin
        if (!root.immutable)
            return root.shellRoot + "/bin/qsua"
        return "qsua"
    }

    Component.onCompleted: {
        // In non-legacy mode, ensure mutable XDG directories exist before FileView atomic writes.
        if (!root.legacyLayout
                || root._envPath("QSUA_CONFIG_DIR").length > 0
                || root._envPath("QSUA_STATE_DIR").length > 0) {
            Quickshell.execDetached([
                "mkdir", "-p",
                root.configDir,
                root.stateDir,
                root.dataDir,
                root.cacheDir
            ])
        }
    }
}
