pragma Singleton
import QtQuick
import "../../system"

// Compatibility adapter over SystemMonitor. Existing widgets/WidgetEngine keep
// using the same acquire()/release() API and public properties.
QtObject {
    id: root

    property int subscriberCount: 0

    readonly property real cpuUsage: SystemMonitor.cpuUsage
    readonly property real ramUsage: SystemMonitor.ramUsage
    readonly property real ramUsedGiB: SystemMonitor.ramUsedGiB
    readonly property real ramTotalGiB: SystemMonitor.ramTotalGiB
    readonly property real gpuUsage: SystemMonitor.gpuAvailable ? SystemMonitor.gpuUsage : 0
    readonly property bool gpuAvailable: SystemMonitor.gpuAvailable
    readonly property string gpuError: SystemMonitor.gpuError

    function acquire() {
        root.subscriberCount++
        if (root.subscriberCount === 1)
            SystemMonitor.setConsumer("metrics-service", true)
    }

    function release() {
        if (root.subscriberCount <= 0)
            return
        root.subscriberCount--
        if (root.subscriberCount === 0)
            SystemMonitor.setConsumer("metrics-service", false)
    }

    function refresh() {
        SystemMonitor.refreshNow()
    }

    function refreshGpu() {
        SystemMonitor.refreshGpu()
    }
}
