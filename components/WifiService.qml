pragma Singleton
import QtQuick
import "."

// Event-driven Wi-Fi state for the bar and Dashboard.
// Powered directly by native D-Bus daemon `CtrlService` (`qsua ctrl`).
QtObject {
    id: root

    property bool wifiOn: false
    property bool hasAdapter: false
    property bool backendAvailable: true
    property bool backendChecked: false
    property bool scanning: false
    property string wifiDevice: ""
    property string activeSsid: ""
    property string connectedSsid: ""
    property int connectedSignal: 0
    property string ipAddress: ""
    readonly property bool connected: connectedSsid.length > 0
    property string errorKey: ""
    property string errorRaw: ""
    readonly property string errorText: root.errorKey !== ""
        ? I18n.t(root.errorKey) : root.errorRaw

    function _syncFromCtrl() {
        if (!CtrlService.active)
            return
        root.backendChecked = true
        root.backendAvailable = CtrlService.wifiAvailable
        root.hasAdapter = CtrlService.wifiHasAdapter
        root.wifiOn = CtrlService.wifiOn
        root.wifiDevice = CtrlService.wifiDevice
        root.activeSsid = CtrlService.wifiActiveSsid
        root.connectedSsid = CtrlService.wifiConnectedSsid
        root.connectedSignal = CtrlService.wifiConnectedSignal
        root.ipAddress = CtrlService.wifiIpAddress
    }

    property Connections ctrlConn: Connections {
        target: CtrlService
        function onSnapshotReceived() { root._syncFromCtrl() }
        function onWifiUpdated() { root._syncFromCtrl() }
        function onActiveChanged() {
            if (CtrlService.active)
                root._syncFromCtrl()
        }
    }

    function refreshSummary() {
        if (CtrlService.active)
            root._syncFromCtrl()
        else
            CtrlService.requestSnapshot()
    }

    function scheduleRefresh() {
        root.refreshSummary()
    }

    function setWifi(on) {
        root.errorKey = ""
        root.errorRaw = ""
        CtrlService.wifiToggle(on, function(ok, err) {
            if (!ok) {
                if (err && err.length > 0) {
                    root.errorKey = ""
                    root.errorRaw = err
                } else {
                    root.errorKey = "wifimenu.failed_to_switch_wi_fi"
                    root.errorRaw = ""
                }
            }
        })
    }

    function toggleWifi() {
        root.setWifi(!root.wifiOn)
    }

    Component.onCompleted: {
        if (CtrlService.active)
            root._syncFromCtrl()
    }
}
