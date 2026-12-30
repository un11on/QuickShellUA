pragma Singleton
import QtQuick

// ============================================================================
// HyprService — thin compatibility shim forwarding to CompositorService.
//
// Preserves 100% API parity for existing QML consumers while allowing the
// underlying backend to be Hyprland (lua/classic) or any future Wayland
// compositor. Hyprland-only calls (`dispatch`, `keyword`, `evalLua`, `batch`)
// return `false` cleanly with a one-time notice when running on another backend.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: CompositorService.binaryPath
    readonly property bool active: CompositorService.active
    readonly property bool daemonRunning: CompositorService.daemonRunning
    readonly property bool available: CompositorService.available
    readonly property string backend: CompositorService.backend
    readonly property string configMode: CompositorService.configMode
    readonly property string hyprVersion: CompositorService.version
    readonly property bool usingLua: CompositorService.usingLua
    readonly property var capabilities: CompositorService.capabilities

    readonly property var monitors: CompositorService.monitors
    readonly property var workspaces: CompositorService.workspaces
    readonly property var clients: CompositorService.clients
    readonly property var activeWorkspace: CompositorService.activeWorkspace
    readonly property var activeWindow: CompositorService.activeWindow
    readonly property var layout: CompositorService.layout
    readonly property bool fullscreen: CompositorService.fullscreen
    readonly property int fullscreenMode: CompositorService.fullscreenMode
    readonly property bool trueFullscreen: CompositorService.trueFullscreen
    readonly property bool capsLock: CompositorService.capsLock
    readonly property bool numLock: CompositorService.numLock
    readonly property var sharing: CompositorService.sharing

    property bool _warnedNonHypr: false

    signal snapshotReceived()
    signal monitorsUpdated()
    signal workspacesUpdated()
    signal clientsUpdated()
    signal activeWindowUpdated()
    signal layoutUpdated()
    signal fullscreenUpdated(bool active)
    signal ledsUpdated(bool capsLock, bool numLock)
    signal sharingUpdated(var sharing)
    signal edgeEvent(string event, var data)

    property Connections _relay: Connections {
        target: CompositorService
        function onSnapshotReceived() { root.snapshotReceived() }
        function onMonitorsUpdated() { root.monitorsUpdated() }
        function onWorkspacesUpdated() { root.workspacesUpdated() }
        function onClientsUpdated() { root.clientsUpdated() }
        function onActiveWindowUpdated() { root.activeWindowUpdated() }
        function onLayoutUpdated() { root.layoutUpdated() }
        function onFullscreenUpdated(active) { root.fullscreenUpdated(active) }
        function onLedsUpdated(capsLock, numLock) { root.ledsUpdated(capsLock, numLock) }
        function onSharingUpdated(sharing) { root.sharingUpdated(sharing) }
        function onEdgeEvent(event, data) { root.edgeEvent(event, data) }
    }

    function _guardHyprOnly(methodName, cb) {
        if (CompositorService.backend === "hyprland")
            return true
        if (!root._warnedNonHypr) {
            root._warnedNonHypr = true
            console.info("HyprService: ignoring Hyprland-only call '" + methodName + "' on backend:", CompositorService.backend)
        }
        if (typeof cb === "function")
            cb(false, null, "unsupported on " + CompositorService.backend)
        return false
    }

    function retainClients() { CompositorService.retainClients() }
    function releaseClients() { CompositorService.releaseClients() }
    function scheduleClientsRefresh() { CompositorService.scheduleClientsRefresh() }
    function refreshMonitors(cb) { return CompositorService.refreshMonitors(cb) }
    function refreshClients(cb) { return CompositorService.refreshClients(cb) }
    function sendCommand(cmd, args, cb) { return CompositorService.sendCommand(cmd, args, cb) }
    function pollLeds(cb) { return CompositorService.pollLeds(cb) }
    function query(q, cb) {
        if (!root._guardHyprOnly("query", cb)) return false
        return CompositorService.query(q, cb)
    }
    function dispatch(dispatcher, arg, cb) {
        if (!root._guardHyprOnly("dispatch", cb)) return false
        return CompositorService.dispatch(dispatcher, arg, cb)
    }
    function evalLua(code, cb) {
        if (!root._guardHyprOnly("evalLua", cb)) return false
        return CompositorService.evalLua(code, cb)
    }
    function evalDispatch(expr, cb) {
        if (!root._guardHyprOnly("evalDispatch", cb)) return false
        return CompositorService.evalDispatch(expr, cb)
    }
    function keyword(key, value, cb) {
        if (!root._guardHyprOnly("keyword", cb)) return false
        return CompositorService.keyword(key, value, cb)
    }
    function batch(commands, cb) {
        if (!root._guardHyprOnly("batch", cb)) return false
        return CompositorService.batch(commands, cb)
    }
    function setCursor(theme, size, cb) { return CompositorService.setCursor(theme, size, cb) }
    function switchXkbLayout(device, cmd, cb) { return CompositorService.switchXkbLayout(device, cmd, cb) }
    function applyMonitors(rules, cb) { return CompositorService.applyMonitors(rules, cb) }
    function setVideoShowcase(enabled, cb) {
        if (!root._guardHyprOnly("setVideoShowcase", cb)) return false
        return CompositorService.setVideoShowcase(enabled, cb)
    }
}
