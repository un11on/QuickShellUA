pragma Singleton
import QtQuick
import "../../system"
import "../../system/MonitorParsers.js" as P

// Compatibility adapter over SystemMonitor. The active interface selection and
// per-interface rates now live in SystemMonitor; widgets keep the same API.
QtObject {
    id: root

    property int subscriberCount: 0

    readonly property string activeInterface: SystemMonitor.activeInterface
    readonly property string ipAddress: SystemMonitor.ipAddress
    readonly property real downloadSpeed: SystemMonitor.downloadSpeed
    readonly property real uploadSpeed: SystemMonitor.uploadSpeed
    readonly property bool vpnActive: SystemMonitor.vpnActive
    readonly property string connectionType: SystemMonitor.connectionType

    // Kept for backward compatibility with any existing binding.
    readonly property real previousRx: 0
    readonly property real previousTx: 0
    readonly property real previousTimestamp: 0
    readonly property int slowTickCount: 0

    function acquire() {
        root.subscriberCount++
        if (root.subscriberCount === 1)
            SystemMonitor.setConsumer("network-service", true)
    }

    function release() {
        if (root.subscriberCount <= 0)
            return
        root.subscriberCount--
        if (root.subscriberCount === 0)
            SystemMonitor.setConsumer("network-service", false)
    }

    function formatSpeed(bytesPerSec) {
        return P.formatSpeed(bytesPerSec)
    }

    function refreshNet() {
        SystemMonitor.refreshNow()
    }

    function refreshInfo() {
        SystemMonitor.refreshMetadata()
    }

    function parseNetDev(text) {
        return P.parseNetDev(text)
    }

    function parseRoute(text) {
        return P.parseRouteOutput(text)
    }

    function classifyInterface(iface) {
        return P.classifyInterface(iface).connectionType
    }
}
