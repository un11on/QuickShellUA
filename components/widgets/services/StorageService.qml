pragma Singleton
import QtQuick
import Quickshell.Io
import "../../system/DiskParsers.js" as DiskParsers
import "../.."

QtObject {
    id: root

    property int subscriberCount: 0
    property var mounts: []
    property bool ready: false

    // Disk Manager 2.0: physical topology + filesystem usage + on-demand SMART.
    property var disks: []
    property bool topologyReady: false
    property string topologyErrorKey: ""
    property var topologyErrorParams: ({})
    readonly property string topologyError: topologyErrorKey === ""
        ? "" : I18n.t(topologyErrorKey, topologyErrorParams)
    property var smartData: ({})
    property var smartLoading: ({})
    property var _rawTopology: []
    property string _smartDevice: ""
    property string _queuedSmart: ""

    function acquire() {
        root.subscriberCount++
        if (root.subscriberCount === 1) {
            root.refreshTopology()
            root.refresh()
        }
    }

    function release() {
        root.subscriberCount = Math.max(0, root.subscriberCount - 1)
        if (root.subscriberCount === 0)
            root._queuedSmart = ""
    }

    function refresh() {
        if (!dfProcess.running)
            dfProcess.running = true
    }

    function refreshTopology() {
        if (!lsblkProcess.running)
            lsblkProcess.running = true
    }

    function _rebuildDisks() {
        if (!root.topologyReady) {
            root.disks = []
            return
        }
        root.disks = DiskParsers.mergeUsage(root._rawTopology, root.mounts)
    }

    function formatBytes(bytes) {
        var b = Number(bytes) || 0
        if (b < 0) b = 0
        var units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var i = 0
        var v = b
        while (v >= 1024 && i < units.length - 1) {
            v /= 1024
            i++
        }
        if (i === 0)
            return Math.round(v) + " " + units[i]
        return v.toFixed(1) + " " + units[i]
    }

    function parseOutput(text) {
        var lines = String(text || "").split("\n")
        var result = []
        // Skip the header line (index 0)
        for (var i = 1; i < lines.length; ++i) {
            var line = lines[i].trim()
            if (line.length === 0)
                continue
            // Format: target size used avail pcent
            // pcent ends with '%'
            var parts = line.split(/\s+/)
            if (parts.length < 5)
                continue
            var pct = parseInt(parts[parts.length - 1].replace("%", ""), 10) || 0
            var avail = parseInt(parts[parts.length - 2], 10) || 0
            var used = parseInt(parts[parts.length - 3], 10) || 0
            var size = parseInt(parts[parts.length - 4], 10) || 0
            // Mount point may contain spaces, rejoin everything before the numeric columns
            var mount = parts.slice(0, parts.length - 4).join(" ")
            result.push({
                mountPoint: mount,
                totalBytes: size,
                usedBytes: used,
                availBytes: avail,
                usedPercent: pct
            })
        }
        return result
    }

    function isSmartLoading(name) {
        return root.smartLoading[String(name)] === true
    }

    function smartReason(smart) {
        if (!smart)
            return ""
        return smart.reasonKey ? I18n.t(smart.reasonKey, smart.reasonParams || {}) : ""
    }

    function requestSmart(deviceName, force) {
        var name = String(deviceName || "")
        if (!/^[A-Za-z0-9._:-]+$/.test(name))
            return
        if (!force && root.smartData[name] !== undefined && root.smartData[name] !== null)
            return
        if (smartProc.running) {
            root._queuedSmart = name
            return
        }
        root._startSmart(name)
    }

    function _startSmart(name) {
        if (!/^[A-Za-z0-9._:-]+$/.test(name)) return
        root._smartDevice = name
        var l = root.smartLoading
        l[name] = true
        root.smartLoading = l
        // Read-only smartctl request, bounded by timeout, argv-only (no shell).
        smartProc.command = ["timeout", "8", "smartctl", "-j", "-a", "/dev/" + name]
        smartProc.running = true
    }

    property Process dfProcess: Process {
        id: dfProcess
        command: ["df", "-B1", "--output=target,size,used,avail,pcent",
                  "-x", "tmpfs", "-x", "devtmpfs", "-x", "squashfs", "-x", "overlay"]
        stdout: StdioCollector { id: dfOutput }
        onExited: function(exitCode, exitStatus) {
            if (exitCode === 0) {
                root.mounts = root.parseOutput(dfOutput.text)
                root.ready = true
                root._rebuildDisks()
            }
        }
    }

    property Process lsblkProcess: Process {
        command: ["lsblk", "-J", "-b", "-o",
                  "NAME,KNAME,PATH,TYPE,SIZE,FSTYPE,MOUNTPOINTS,UUID,PTTYPE,PARTTYPENAME,PARTLABEL,PARTFLAGS,LABEL,MODEL,SERIAL,VENDOR,ROTA,TRAN,HOTPLUG,RM,PKNAME,LOG-SEC,PHY-SEC"]
        stdout: StdioCollector { id: lsblkOut; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            if (exitCode === 0) {
                root._rawTopology = DiskParsers.parseLsblk(lsblkOut.text)
                root.topologyReady = true
                root.topologyErrorKey = ""
                root.topologyErrorParams = ({})
                root._rebuildDisks()
            } else {
                root.topologyReady = true
                root.topologyErrorKey = "widgets.services.storageservice.lsblk_exited_with_code_value"
                root.topologyErrorParams = { code: exitCode }
                root._rebuildDisks()
            }
        }
    }

    property Process smartProc: Process {
        stdout: StdioCollector { id: smartOut; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            var name = root._smartDevice
            var result = null
            if (exitCode === 124)
                result = { available: false, reasonKey: "widgets.services.storageservice.smart_timed_out" }
            else
                result = DiskParsers.parseSmartJson(smartOut.text, exitCode)
            if (result && result.available === false && !result.reasonKey)
                result.reasonKey = "system.diskparsers.smart_unavailable_smartctl_missing_or_no_acc"
            var d = root.smartData
            d[name] = result
            root.smartData = d
            var l = root.smartLoading
            delete l[name]
            root.smartLoading = l
            root._smartDevice = ""
            if (root._queuedSmart !== "" && root._queuedSmart !== name) {
                var next = root._queuedSmart
                root._queuedSmart = ""
                root._startSmart(next)
            } else {
                root._queuedSmart = ""
            }
        }
    }

    property Timer pollTimer: Timer {
        interval: 5000
        repeat: true
        running: root.subscriberCount > 0
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    property Timer topologyTimer: Timer {
        interval: 60000
        repeat: true
        running: root.subscriberCount > 0
        onTriggered: root.refreshTopology()
    }
}
