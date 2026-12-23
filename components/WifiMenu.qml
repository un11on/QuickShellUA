import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "."

// ============================================================================
// Wi-Fi Solar System.
//
// • ПК у центрі, мережі — планети на орбітах; сильніший сигнал — більша
//   планета й ближча орбіта (мережі відсортовані за сигналом).
// • Кольори, карточки, рамки та анімації повністю похідні від Theme/Config.
// • Backend залишається той самий, що й у проєкті: nmcli/NetworkManager.
//   Другого механізму керування NetworkManager не створюється.
// ============================================================================
PopupWindow {
    id: root

    implicitWidth: Theme.solarWindowWidth
    implicitHeight: Theme.solarWindowHeight

    visible: false
    grabFocus: !Config.screenshotMode
    color: "transparent"

    // ---------- Radio / backend state ----------
    property bool wifiOn: false
    property bool hasAdapter: false
    property string wifiDevice: ""
    property bool backendAvailable: true
    property bool backendChecked: false

    // ---------- Scan / connection state ----------
    property bool scanning: false
    property bool connecting: false
    property string connectingSsid: ""
    property bool disconnecting: false
    property string disconnectingSsid: ""

    // [{ ssid, signal, security, open, inUse, known, hidden }]
    property var networks: []
    property var savedNames: []

    property string activeSsid: ""
    property string connectedSsid: ""
    property int connectedSignal: 0
    readonly property bool connected: connectedSsid.length > 0

    // Semantic error state; errorText is derived so it follows live language changes.
    property string errorKey: ""
    property var errorParams: ({})
    property string errorRaw: ""
    readonly property string errorText: root.errorKey.length > 0
        ? I18n.t(root.errorKey, root.errorParams)
        : root.errorRaw

    // ---------- View / dialog state ----------
    property string viewMode: "orbit"
    property string selectedSsid: ""
    property string pendingSsid: ""
    property bool passwordMode: false
    property string password: ""

    readonly property var selectedNetwork: root.networkBySsid(root.selectedSsid)
    readonly property var pendingNetwork: root.networkBySsid(root.pendingSsid)
    readonly property bool hasSelection: root.selectedSsid.length > 0

    readonly property var connectedNetworks: root.networks.filter(function(n) { return n.inUse })
    readonly property var availableNetworks: root.networks.filter(function(n) { return !n.inUse })
    readonly property var orbitNetworks: root.networks.slice(0, Theme.solarMaxOrbitItems)
    readonly property int orbitCount: root.orbitNetworks.length
    readonly property int ringCount: Theme.solarRingCount(root.orbitCount)

    readonly property bool interfaceReady: root.backendAvailable && root.hasAdapter
    readonly property string barIcon: {
        if (!root.wifiOn || !root.hasAdapter)
            return "󰤮"
        if (root.connected)
            return root.signalIcon(root.connectedSignal)
        return "󰖩"
    }

    readonly property string hintText: {
        if (root.errorText.length > 0)
            return root.errorText
        if (!root.backendAvailable)
            return I18n.t("wifimenu.network_manager_unavailable_nmcli")
        if (!root.hasAdapter)
            return I18n.t("wifimenu.no_wi_fi_adapter_found")
        if (!root.wifiOn)
            return I18n.t("wifimenu.wi_fi_is_off")
        if (root.connecting)
            return I18n.t("wifimenu.status_connecting", { ssid: root.connectingSsid })
        if (root.disconnecting)
            return I18n.t("wifimenu.status_disconnecting", { ssid: root.disconnectingSsid })
        if (root.connected)
            return I18n.t("wifimenu.status_connected", {
                ssid: root.connectedSsid, signal: root.connectedSignal
            })
        if (root.networks.length === 0)
            return root.scanning ? I18n.t("bluetoothmenu.scanning") : I18n.t("wifimenu.no_networks_found_press_refresh")
        if (root.networks.length > Theme.solarMaxOrbitItems)
            return I18n.t("wifimenu.showing_limited", {
                shown: Theme.solarMaxOrbitItems, total: root.networks.length
            })
        return I18n.t("wifimenu.click_on_a_planet_to_select_a_network")
    }

    readonly property int popupAnim: Theme.animDurFor("popup", Theme.animNormal)

    // =========================================================================
    // Processes (existing nmcli backend)
    // =========================================================================
    Process {
        id: radioGet
        command: ["nmcli", "radio", "wifi"]
        stdout: StdioCollector {
            onStreamFinished: root.applyRadio(text)
        }
        onExited: function(code) {
            root.backendChecked = true
            if (code !== 0)
                root.backendAvailable = false
        }
    }

    Process {
        id: radioSet
        stderr: StdioCollector { id: radioSetErr }
        onExited: function(code) {
            if (code !== 0) {
                var err = root.friendlyError(radioSetErr.text)
                if (err.length > 0)
                    root.setRawError(err)
                else
                    root.setError("wifimenu.failed_to_switch_wi_fi")
            }
            // Після ввімкнення одразу запускаємо свіже сканування,
            // після вимкнення достатньо перечитати порожній список.
            root.refreshAll(code === 0 && root.wifiOn)
        }
    }

    Process {
        id: deviceGet
        command: ["nmcli", "-t", "-f", "DEVICE,TYPE", "device"]
        stdout: StdioCollector {
            onStreamFinished: root.applyDevices(text)
        }
        onExited: function(code) {
            root.backendChecked = true
            root.backendAvailable = code === 0
            if (code !== 0)
                root.hasAdapter = false
        }
    }

    Process {
        id: listGet
        command: ["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY",
                  "device", "wifi", "list", "--rescan", "no"]
        stdout: StdioCollector {
            onStreamFinished: root.applyList(text)
        }
        stderr: StdioCollector { id: listErr }
        onExited: function(code) {
            root.scanning = false
            if (code !== 0 && root.interfaceReady && root.wifiOn) {
                var err = root.friendlyError(listErr.text)
                if (err.length > 0)
                    root.setRawError(err)
            }
        }
    }

    Process {
        id: rescanProc
        command: ["nmcli", "device", "wifi", "rescan"]
        stderr: StdioCollector { id: rescanErr }
        onExited: function(code) {
            if (code === 0) {
                if (root.visible)
                    rescanDelay.restart()
                else
                    root.scanning = false
            } else {
                root.scanning = false
                if (root.visible && root.interfaceReady && root.wifiOn) {
                    var err = root.friendlyError(rescanErr.text)
                    if (err.length > 0)
                        root.setRawError(err)
                    else
                        root.setError("wifimenu.failed_to_start_scan")
                    if (!listGet.running)
                        listGet.running = true
                }
            }
        }
    }

    Process {
        id: savedGet
        command: ["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n")
                var out = []
                for (var i = 0; i < lines.length; ++i) {
                    var line = String(lines[i]).trim()
                    if (line.length === 0)
                        continue
                    var idx = line.lastIndexOf(":")
                    if (idx < 0)
                        continue
                    var type = line.slice(idx + 1).trim()
                    if (type !== "802-11-wireless")
                        continue
                    var name = line.slice(0, idx).replace(/\\:/g, ":").trim()
                    if (name.length > 0)
                        out.push(name)
                }
                root.savedNames = out
                root.rebuildKnown()
            }
        }
    }

    Process {
        id: activeGet
        command: ["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show", "--active"]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n")
                var name = ""
                for (var i = 0; i < lines.length; ++i) {
                    var line = String(lines[i]).trim()
                    if (line.length === 0)
                        continue
                    var idx = line.lastIndexOf(":")
                    if (idx < 0)
                        continue
                    if (line.slice(idx + 1).trim() !== "802-11-wireless")
                        continue
                    name = line.slice(0, idx).replace(/\\:/g, ":").trim()
                    if (name.length > 0)
                        break
                }
                root.applyActive(name)
            }
        }
    }

    Process {
        id: connectProc
        stdout: StdioCollector { id: connectOut }
        stderr: StdioCollector { id: connectErr }
        onExited: function(code) {
            // Якщо процес зупинено таймаутом, стан уже скинуто —
            // не перезаписуємо повідомлення про помилку.
            if (!root.connecting)
                return
            connectTimeout.stop()
            var ssid = root.connectingSsid
            root.connecting = false
            root.connectingSsid = ""
            if (code === 0) {
                root.passwordMode = false
                root.pendingSsid = ""
                root.password = ""
                root.clearError()
                if (ssid.length > 0)
                    root.selectedSsid = ssid
                root.refreshAll(false)
                return
            }

            var err = root.friendlyError(connectErr.text)
            if (err.length === 0)
                err = root.friendlyError(connectOut.text)

            if (/secrets were required|no secrets|802-11-wireless-security|password|psk/i.test(err)) {
                var hadPasswordDialog = root.passwordMode
                root.passwordMode = root.pendingNetwork !== null
                if (root.pendingNetwork !== null) {
                    if (hadPasswordDialog)
                        root.setError("wifimenu.the_password_is_incorrect_or_additional_acce")
                    else
                        root.setError("wifimenu.password_required_for_ssid", {
                            ssid: root.pendingNetwork.ssid
                        })
                } else {
                    root.setError("wifimenu.failed_to_connect_password_required")
                }
            } else if (err.length > 0) {
                root.setRawError(err)
            } else {
                root.setError("wifimenu.could_not_connect")
            }
        }
    }

    Process {
        id: disconnectProc
        stdout: StdioCollector { id: disconnectOut }
        stderr: StdioCollector { id: disconnectErr }
        onExited: function(code) {
            if (!root.disconnecting)
                return
            disconnectTimeout.stop()
            root.disconnecting = false
            root.disconnectingSsid = ""
            if (code !== 0) {
                var err = root.friendlyError(disconnectErr.text)
                if (err.length === 0)
                    err = root.friendlyError(disconnectOut.text)
                if (err.length > 0)
                    root.setRawError(err)
                else
                    root.setError("wifimenu.could_not_disconnect")
            }
            root.refreshAll(false)
        }
    }

    Timer {
        id: rescanDelay
        interval: 1200
        repeat: false
        onTriggered: {
            if (root.visible)
                listGet.running = true
            else
                root.scanning = false
        }
    }

    // Запобіжники: nmcli інколи зависає на активації/деактивації
    // (наприклад, коли точка доступу не відповідає). Не дозволяємо
    // інтерфейсу застрягти в стані «Підключення…» назавжди.
    Timer {
        id: connectTimeout
        interval: 30000
        repeat: false
        onTriggered: {
            if (!root.connecting)
                return
            connectProc.running = false
            var ssid = root.connectingSsid
            root.connecting = false
            root.connectingSsid = ""
            if (ssid.length > 0)
                root.setError("wifimenu.failed_to_connect_to_ssid_timeout", { ssid: ssid })
            else
                root.setError("wifimenu.failed_to_connect_timed_out")
        }
    }

    Timer {
        id: disconnectTimeout
        interval: 12000
        repeat: false
        onTriggered: {
            if (!root.disconnecting)
                return
            disconnectProc.running = false
            var ssid = root.disconnectingSsid
            root.disconnecting = false
            root.disconnectingSsid = ""
            if (ssid.length > 0)
                root.setError("wifimenu.failed_to_disconnect_from_ssid_timeout", { ssid: ssid })
            else
                root.setError("wifimenu.failed_to_disconnect_timed_out")
        }
    }

    // Орбітальний час у градусах — спільний для всіх планет-мереж.
    // Один FrameAnimation замість NumberAnimation + Behavior on x/y:
    // Behavior перезапускався щокадру й фактично зупиняв рух планет.
    property real orbitAngle: 0
    readonly property real orbitDegreesPerSecond: 5.0   // повний оберт за 72 с

    FrameAnimation {
        running: root.visible && root.viewMode === "orbit" && Theme.animEnabled
        onTriggered: root.orbitAngle =
            (root.orbitAngle + frameTime * root.orbitDegreesPerSecond) % 360
    }

    // Вимкнені анімації → планети на канонічних позиціях слотів.
    Connections {
        target: Theme
        function onAnimEnabledChanged() {
            if (!Theme.animEnabled)
                root.orbitAngle = 0
        }
    }

    Connections {
        target: CtrlService
        function onSnapshotReceived() { root.syncFromCtrl() }
        function onWifiUpdated() { root.syncFromCtrl() }
        function onActiveChanged() {
            if (CtrlService.active)
                root.syncFromCtrl()
        }
    }

    function syncFromCtrl() {
        if (!CtrlService.active)
            return
        root.backendChecked = true
        root.backendAvailable = CtrlService.wifiAvailable
        root.hasAdapter = CtrlService.wifiHasAdapter
        root.wifiDevice = CtrlService.wifiDevice
        var wasOn = root.wifiOn
        root.wifiOn = CtrlService.wifiOn
        root.savedNames = CtrlService.wifiSavedNames ? CtrlService.wifiSavedNames.slice() : []
        root.activeSsid = CtrlService.wifiActiveSsid
        root.connectedSsid = CtrlService.wifiConnectedSsid
        root.connectedSignal = CtrlService.wifiConnectedSignal

        if (!root.wifiOn) {
            root.networks = []
            root.scanning = false
            root.passwordMode = false
            root.pendingSsid = ""
            root.password = ""
            root.selectedSsid = ""
            if (wasOn)
                root.clearError()
            return
        }

        var src = CtrlService.wifiNetworks || []
        var out = []
        for (var i = 0; i < src.length; ++i) {
            var n = src[i]
            if (!n || !n.ssid)
                continue
            out.push({
                ssid: String(n.ssid),
                signal: Number(n.signal || 0),
                security: String(n.security || ""),
                open: n.open === true,
                inUse: n.inUse === true,
                known: n.known === true,
                hidden: n.hidden === true
            })
        }
        root.networks = out
        if (root.scanning && out.length > 0)
            root.scanning = false
    }

    // =========================================================================
    // Backend parsing / state
    // =========================================================================
    function clearError() {
        root.errorKey = ""
        root.errorParams = ({})
        root.errorRaw = ""
    }

    function setError(key, params) {
        root.errorKey = String(key || "")
        root.errorParams = params || ({})
        root.errorRaw = ""
    }

    function setRawError(message) {
        root.errorKey = ""
        root.errorParams = ({})
        root.errorRaw = String(message || "")
    }

    function friendlyError(text) {
        var lines = String(text || "").split("\n")
        var out = ""
        for (var i = 0; i < lines.length; ++i) {
            var line = lines[i].trim()
            if (line.length > 0)
                out = line
        }
        return out.replace(/^Error:\s*/i, "").trim()
    }

    function applyRadio(text) {
        var on = String(text || "").trim() === "enabled"
        if (root.wifiOn === on)
            return
        root.wifiOn = on
        if (!on) {
            root.networks = []
            root.activeSsid = ""
            root.connectedSsid = ""
            root.connectedSignal = 0
            root.scanning = false
            root.passwordMode = false
            root.pendingSsid = ""
            root.password = ""
            root.selectedSsid = ""
            root.clearError()
        } else if (root.visible && root.networks.length === 0) {
            Qt.callLater(function() { root.refreshAll(true) })
        }
    }

    function applyDevices(text) {
        var lines = String(text || "").split("\n")
        var found = false
        var device = ""
        for (var i = 0; i < lines.length; ++i) {
            var line = String(lines[i]).trim()
            if (line.length === 0)
                continue
            var idx = line.indexOf(":")
            if (idx < 0)
                continue
            var type = line.slice(idx + 1).trim()
            if (type !== "wifi")
                continue
            if (!found) {
                found = true
                device = line.slice(0, idx).trim()
            }
        }
        root.hasAdapter = found
        root.wifiDevice = device
        if (!found) {
            root.networks = []
            root.connectedSsid = ""
            root.connectedSignal = 0
            root.activeSsid = ""
        }
    }

    function cloneNetwork(n) {
        return {
            ssid: n.ssid,
            signal: n.signal,
            security: n.security || "",
            open: n.open === true,
            inUse: n.inUse === true,
            known: n.known === true,
            hidden: n.hidden === true
        }
    }

    function pseudoActiveNetwork() {
        return {
            ssid: root.activeSsid,
            signal: root.connectedSignal,
            security: "",
            open: true,
            inUse: true,
            known: root.savedNames.indexOf(root.activeSsid) !== -1,
            hidden: true
        }
    }

    function applyList(text) {
        var lines = String(text || "").split("\n")
        var map = {}

        for (var i = 0; i < lines.length; ++i) {
            var line = String(lines[i])
            if (line.length === 0)
                continue
            var parts = line.split(":")
            if (parts.length < 4)
                continue

            var inUse = parts[0].indexOf("*") !== -1
            var signal = parseInt(parts[parts.length - 2], 10)
            var security = parts[parts.length - 1].trim()
            var ssid = parts.slice(1, parts.length - 2).join(":").replace(/\\:/g, ":")
            if (ssid.length === 0)
                continue

            var entry = {
                ssid: ssid,
                signal: isNaN(signal) ? 0 : signal,
                security: security,
                open: security.length === 0 || security === "--",
                inUse: inUse,
                known: root.savedNames.indexOf(ssid) !== -1,
                hidden: false
            }

            if (!map[ssid] || entry.inUse
                    || (!map[ssid].inUse && entry.signal > map[ssid].signal))
                map[ssid] = entry
        }

        var active = root.activeSsid
        if (active.length === 0) {
            for (var key in map) {
                if (map[key].inUse) {
                    active = map[key].ssid
                    break
                }
            }
        }

        var out = []
        for (var k in map) {
            var net = map[k]
            net.inUse = active.length > 0 && net.ssid === active
            if (net.inUse)
                root.connectedSignal = net.signal
            out.push(net)
        }

        if (active.length > 0) {
            var found = false
            for (var j = 0; j < out.length; ++j) {
                if (out[j].ssid === active) {
                    found = true
                    break
                }
            }
            if (!found) {
                root.connectedSignal = 0
                out.push(root.pseudoActiveNetwork())
            }
            root.activeSsid = active
            root.connectedSsid = active
        } else if (root.activeSsid.length === 0) {
            root.connectedSsid = ""
            root.connectedSignal = 0
        }

        out.sort(function(a, b) {
            if (a.inUse !== b.inUse)
                return a.inUse ? -1 : 1
            return b.signal - a.signal
        })

        root.networks = out
    }

    function applyActive(name) {
        var clean = String(name || "").trim()
        if (root.activeSsid === clean && root.connectedSsid === clean)
            return

        root.activeSsid = clean
        root.connectedSsid = clean

        var out = []
        var found = false
        for (var i = 0; i < root.networks.length; ++i) {
            var net = root.cloneNetwork(root.networks[i])
            net.inUse = clean.length > 0 && net.ssid === clean
            if (net.inUse) {
                found = true
                root.connectedSignal = net.signal
            }
            out.push(net)
        }

        if (clean.length === 0) {
            root.connectedSignal = 0
        } else if (!found) {
            root.connectedSignal = 0
            out.unshift(root.pseudoActiveNetwork())
        }

        out.sort(function(a, b) {
            if (a.inUse !== b.inUse)
                return a.inUse ? -1 : 1
            return b.signal - a.signal
        })
        root.networks = out
    }

    function rebuildKnown() {
        var out = []
        for (var i = 0; i < root.networks.length; ++i) {
            var net = root.cloneNetwork(root.networks[i])
            net.known = root.savedNames.indexOf(net.ssid) !== -1
            out.push(net)
        }
        root.networks = out
    }

    function networkBySsid(ssid) {
        if (!ssid)
            return null
        for (var i = 0; i < root.networks.length; ++i) {
            if (root.networks[i].ssid === ssid)
                return root.networks[i]
        }
        return null
    }

    function signalIcon(s) {
        return s >= 75 ? "󰤨"
            : (s >= 50 ? "󰤥"
            : (s >= 25 ? "󰤢"
            : (s >= 10 ? "󰤟" : "󰤯")))
    }

    function networkColor(net) {
        if (!net)
            return Theme.solarTextMuted
        if (net.inUse)
            return Theme.solarConnected
        return Theme.solarSignalColor(net.signal)
    }

    function netSubtitle(net) {
        if (!net)
            return ""
        if (net.hidden)
            return I18n.t("wifimenu.connected_hidden_network")
        if (net.inUse)
            return I18n.t("wifimenu.subtitle_connected", { signal: net.signal })
        if (net.open)
            return I18n.t("wifimenu.subtitle_open", { signal: net.signal })
        if (net.known)
            return I18n.t("wifimenu.subtitle_saved", { signal: net.signal })
        return I18n.t("wifimenu.subtitle_secured", {
            security: net.security.length > 0 ? net.security : I18n.t("wifimenu.secured"),
            signal: net.signal
        })
    }

    function netActionText(net) {
        if (!net)
            return I18n.t("bluetoothmenu.connect")
        if (root.disconnecting && root.disconnectingSsid === net.ssid)
            return I18n.t("bluetoothmenu.disconnecting")
        if (root.connecting && root.connectingSsid === net.ssid)
            return I18n.t("bluetoothmenu.connecting")
        return net.inUse ? I18n.t("bluetoothmenu.disconnect") : I18n.t("bluetoothmenu.connect")
    }

    function planetSize(signal) {
        var s = Number(signal)
        if (isNaN(s))
            s = 0
        return 34 + Math.round(Math.min(100, Math.max(0, s)) * 0.12)
    }

    // =========================================================================
    // Actions
    // =========================================================================
    function refreshAll(rescan) {
        if (CtrlService.active) {
            root.syncFromCtrl()
            if (rescan && root.interfaceReady && root.wifiOn) {
                root.scanning = true
                CtrlService.wifiScan(function(ok, err) {
                    if (!ok) {
                        root.scanning = false
                        if (root.visible && err && err.length > 0)
                            root.setRawError(err)
                    } else {
                        ctrlScanDoneTimer.restart()
                    }
                })
            }
            return
        }
        if (!radioGet.running)
            radioGet.running = true
        if (!deviceGet.running)
            deviceGet.running = true
        if (!savedGet.running)
            savedGet.running = true
        if (!activeGet.running)
            activeGet.running = true

        if (rescan) {
            if (root.interfaceReady && root.wifiOn) {
                if (!rescanProc.running && !listGet.running) {
                    root.scanning = true
                    rescanProc.running = true
                }
            } else if (!listGet.running) {
                listGet.running = true
            }
        } else if (!listGet.running) {
            listGet.running = true
        }
    }

    Timer {
        id: ctrlScanDoneTimer
        interval: 2500
        repeat: false
        onTriggered: root.scanning = false
    }

    function setWifi(on) {
        if (!root.hasAdapter) {
            root.setError("wifimenu.no_wi_fi_adapter_found")
            return
        }
        root.clearError()
        root.wifiOn = on
        if (CtrlService.active) {
            CtrlService.wifiToggle(on, function(ok, err) {
                if (!ok) {
                    if (err && err.length > 0)
                        root.setRawError(err)
                    else
                        root.setError("wifimenu.failed_to_switch_wi_fi")
                } else if (on && root.visible) {
                    root.refreshAll(true)
                }
            })
            return
        }
        WifiService.setWifi(on)
        radioSet.command = ["nmcli", "radio", "wifi", on ? "on" : "off"]
        radioSet.running = true
    }

    function selectNetwork(net) {
        if (!net)
            return
        root.clearError()
        root.selectedSsid = net.ssid
    }

    function requestConnect(net) {
        if (!net || root.connecting || root.disconnecting)
            return
        if (!root.hasAdapter) {
            root.setError("wifimenu.no_wi_fi_adapter_found")
            return
        }
        if (!root.wifiOn) {
            root.setError("wifimenu.turn_on_wi_fi_first")
            return
        }

        root.clearError()
        root.selectedSsid = net.ssid
        root.pendingSsid = net.ssid
        root.password = ""

        if (!net.open && !net.known) {
            root.passwordMode = true
            return
        }
        root.passwordMode = false
        root.connectNetwork(net, "")
    }

    function connectNetwork(net, psk) {
        if (!net || root.connecting || root.disconnecting)
            return
        root.clearError()
        root.pendingSsid = net.ssid
        root.connecting = true
        root.connectingSsid = net.ssid

        if (CtrlService.active) {
            connectTimeout.restart()
            var targetSsid = net.ssid
            CtrlService.wifiConnect(targetSsid, psk || "", function(ok, err) {
                if (!root.connecting || root.connectingSsid !== targetSsid)
                    return
                connectTimeout.stop()
                root.connecting = false
                root.connectingSsid = ""
                if (ok) {
                    root.passwordMode = false
                    root.pendingSsid = ""
                    root.password = ""
                    root.clearError()
                    root.selectedSsid = targetSsid
                    return
                }
                var msg = root.friendlyError(err)
                if (/secrets were required|no secrets|802-11-wireless-security|password|psk/i.test(msg)) {
                    var hadPasswordDialog = root.passwordMode
                    root.passwordMode = root.pendingNetwork !== null
                    if (root.pendingNetwork !== null) {
                        if (hadPasswordDialog)
                            root.setError("wifimenu.the_password_is_incorrect_or_additional_acce")
                        else
                            root.setError("wifimenu.password_required_for_ssid", {
                                ssid: root.pendingNetwork.ssid
                            })
                    } else {
                        root.setError("wifimenu.failed_to_connect_password_required")
                    }
                } else if (msg.length > 0) {
                    root.setRawError(msg)
                } else {
                    root.setError("wifimenu.could_not_connect")
                }
            })
            return
        }

        if (psk && psk.length > 0)
            connectProc.command = ["nmcli", "device", "wifi", "connect", net.ssid, "password", psk]
        else
            connectProc.command = ["nmcli", "device", "wifi", "connect", net.ssid]
        connectTimeout.restart()
        connectProc.running = true
    }

    function disconnectNetwork(net) {
        if (!net || root.disconnecting || root.connecting)
            return
        root.clearError()
        root.disconnecting = true
        root.disconnectingSsid = net.ssid

        if (CtrlService.active) {
            disconnectTimeout.restart()
            CtrlService.wifiDisconnect(function(ok, err) {
                if (!root.disconnecting)
                    return
                disconnectTimeout.stop()
                root.disconnecting = false
                root.disconnectingSsid = ""
                if (!ok) {
                    var msg = root.friendlyError(err)
                    if (msg.length > 0)
                        root.setRawError(msg)
                    else
                        root.setError("wifimenu.could_not_disconnect")
                }
            })
            return
        }

        // Відключаємо сам пристрій, а не профіль за назвою: назва збереженого
        // профілю не завжди збігається з SSID, і `connection down id <ssid>`
        // у такому разі завершується помилкою.
        if (root.wifiDevice.length > 0)
            disconnectProc.command = ["nmcli", "device", "disconnect", root.wifiDevice]
        else
            disconnectProc.command = ["nmcli", "connection", "down", "id", net.ssid]
        disconnectTimeout.restart()
        disconnectProc.running = true
    }

    function submitPassword() {
        if (!root.pendingNetwork)
            return
        if (root.password.length === 0) {
            root.setError("wifimenu.password_cannot_be_empty")
            return
        }
        root.connectNetwork(root.pendingNetwork, root.password)
    }

    function cancelPassword() {
        root.passwordMode = false
        root.pendingSsid = ""
        root.password = ""
        root.clearError()
    }

    // =========================================================================
    // Lifecycle
    // =========================================================================
    onVisibleChanged: {
        if (root.visible) {
            root.clearError()
            root.passwordMode = false
            root.pendingSsid = ""
            root.password = ""
            root.selectedSsid = ""
            root.refreshAll(true)
            return
        }
        root.passwordMode = false
        root.pendingSsid = ""
        root.password = ""
        root.selectedSsid = ""
    }

    onPasswordModeChanged: {
        if (!root.passwordMode)
            return
        pwdInput.text = ""
        root.password = ""
        Qt.callLater(function() { pwdInput.forceActiveFocus() })
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.visible
        onActivated: {
            if (root.passwordMode)
                root.cancelPassword()
            else
                root.visible = false
        }
    }

    // =========================================================================
    // UI
    // =========================================================================
    Rectangle {
        id: mainContainer
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.solarBg
        border.color: Theme.solarBorder
        border.width: 1
        clip: true

        opacity: root.visible ? 1 : 0
        scale: root.visible ? 1 : 0.96
        transform: Translate {
            y: root.visible ? 0 : -10
            Behavior on y {
                NumberAnimation { duration: root.popupAnim; easing.type: Theme.easingStandard }
            }
        }

        Behavior on opacity { NumberAnimation { duration: root.popupAnim; easing.type: Theme.easingStandard } }
        Behavior on scale {
            NumberAnimation {
                duration: root.popupAnim
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
            }
        }

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.solarBg
            radius: Theme.radiusXl
        }

        SolarBackdrop {
            anchors.fill: parent
            animate: root.visible && Theme.animEnabled
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            // ================= Header =================
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: root.wifiOn && root.hasAdapter ? "󰖩" : "󰤮"
                    color: root.wifiOn && root.hasAdapter ? Theme.accent : Theme.solarTextMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 17
                    verticalAlignment: Text.AlignVCenter
                }

                Text {
                    text: I18n.t("wifimenu.title")
                    color: Theme.solarText
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                    font.bold: true
                    elide: Text.ElideRight
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: 136
                    implicitHeight: 28
                    radius: 14
                    color: Theme.solarSurface
                    border.color: Theme.solarBorder
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        spacing: 0

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: root.viewMode === "orbit" ? Theme.accent : "transparent"
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                anchors.centerIn: parent
                                text: I18n.t("bluetoothmenu.orbits")
                                color: root.viewMode === "orbit"
                                    ? Theme.contrastText(Theme.accent) : Theme.solarTextSub
                                font.bold: true
                                font.pixelSize: 10
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.clearError()
                                    root.viewMode = "orbit"
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: root.viewMode === "list" ? Theme.accent : "transparent"
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                anchors.centerIn: parent
                                text: I18n.t("bluetoothmenu.list")
                                color: root.viewMode === "list"
                                    ? Theme.contrastText(Theme.accent) : Theme.solarTextSub
                                font.bold: true
                                font.pixelSize: 10
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.clearError()
                                    root.viewMode = "list"
                                }
                            }
                        }
                    }
                }

                SolarSwitch {
                    checked: root.wifiOn
                    interactive: root.interfaceReady && !root.connecting && !root.disconnecting
                    onToggled: root.setWifi(!root.wifiOn)
                }

                Rectangle {
                    implicitWidth: 28
                    implicitHeight: 28
                    radius: 14
                    color: closeMa.containsMouse ? Theme.glassCardHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeMa.containsMouse ? Theme.accentRed : Theme.solarTextMuted
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.visible = false
                    }
                }
            }

            // ================= Orbit view =================
            Item {
                id: orbitViewport
                visible: root.viewMode === "orbit"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Repeater {
                    model: root.interfaceReady && root.wifiOn ? root.ringCount : 0

                    delegate: Rectangle {
                        anchors.centerIn: parent
                        width: Theme.solarRingRadii[index] * 2
                        height: width
                        radius: width / 2
                        color: "transparent"
                        border.width: 1
                        border.color: (index === 0 && root.connected)
                            ? Theme.solarOrbitRingHi : Theme.solarOrbitRing
                        visible: root.interfaceReady && root.wifiOn && root.orbitCount > 0
                    }
                }

                Item {
                    id: homePlanet
                    anchors.centerIn: parent
                    width: Theme.solarCoreSize
                    height: Theme.solarCoreSize
                    visible: root.interfaceReady && root.wifiOn

                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width + 38
                        height: width
                        radius: width / 2
                        color: root.connected ? Theme.solarGlowOn : Theme.solarGlow

                        SequentialAnimation on scale {
                            running: root.visible && Theme.animEnabled
                            loops: Animation.Infinite
                            NumberAnimation { to: 1.12; duration: 2200; easing.type: Easing.InOutQuad }
                            NumberAnimation { to: 1.0; duration: 2200; easing.type: Easing.InOutQuad }
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        border.width: 2
                        border.color: root.connected ? Theme.solarConnected : Theme.solarBorderHi
                        scale: homeMa.pressed ? 0.96 : (homeMa.containsMouse ? 1.04 : 1.0)

                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Theme.cfgAccent }
                            GradientStop { position: 1.0; color: Theme.cfgSecondaryAccent }
                        }

                        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 0

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: "󰣇"
                                color: Theme.contrastText(Theme.cfgAccent)
                                font.family: Theme.fontMono
                                font.pixelSize: 26
                            }
                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: I18n.t("bluetoothmenu.pc")
                                color: Theme.contrastText(Theme.cfgAccent)
                                font.bold: true
                                font.pixelSize: 10
                                font.family: Theme.fontMono
                            }
                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: I18n.t(root.connected ? "wifimenu.online" : "wifimenu.standby")
                                color: root.connected
                                    ? Theme.solarConnected : Theme.contrastText(Theme.cfgAccent)
                                font.bold: true
                                font.pixelSize: 8
                                font.letterSpacing: 0.5
                            }
                        }

                        MouseArea {
                            id: homeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.connectedNetworks.length > 0)
                                    root.selectNetwork(root.connectedNetworks[0])
                            }
                        }
                    }
                }

                Repeater {
                    model: root.interfaceReady && root.wifiOn ? root.orbitNetworks : []

                    delegate: Item {
                        id: networkPlanet
                        required property var modelData
                        required property int index

                        readonly property string ssid: modelData.ssid
                        readonly property bool isSelected: root.selectedSsid === ssid
                        readonly property bool isConnected: modelData.inUse
                        readonly property bool isBusy: (root.connecting && root.connectingSsid === ssid)
                            || (root.disconnecting && root.disconnectingSsid === ssid)
                        readonly property var ring: Theme.solarRingInfo(index, root.orbitCount)
                        readonly property color planetColor: isConnected
                            ? Theme.solarConnected : Theme.solarSignalColor(modelData.signal)
                        readonly property real driftSign: (ring.ring % 2 === 0) ? 1 : -1
                        readonly property real angleRad: (-Math.PI / 2)
                            + (ring.slot / Math.max(1, ring.total)) * Math.PI * 2
                            + driftSign * root.orbitAngle * Math.PI / 180
                        readonly property real planetSize: root.planetSize(modelData.signal)

                        width: planetSize
                        height: planetSize
                        x: orbitViewport.width / 2 + Math.cos(angleRad) * ring.radius - width / 2
                        y: orbitViewport.height / 2 + Math.sin(angleRad) * ring.radius - height / 2

                        Rectangle {
                            anchors.centerIn: parent
                            width: parent.width + 14
                            height: width
                            radius: width / 2
                            visible: networkPlanet.isConnected || networkPlanet.isSelected
                            color: networkPlanet.isConnected ? Theme.solarGlowOn : Theme.solarGlow
                        }

                        Rectangle {
                            id: netSphere
                            anchors.centerIn: parent
                            width: networkPlanet.planetSize
                            height: networkPlanet.planetSize
                            radius: width / 2
                            border.width: (networkPlanet.isSelected || networkPlanet.isConnected) ? 2 : 1
                            border.color: networkPlanet.isSelected
                                ? Theme.solarText
                                : (netMa.containsMouse ? Theme.solarBorderHi
                                : (networkPlanet.isConnected ? Theme.solarConnected : Theme.solarBorder))

                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop {
                                    position: 0.0
                                    color: Qt.lighter(networkPlanet.planetColor, 1.12)
                                }
                                GradientStop {
                                    position: 1.0
                                    color: Theme.mixColor(networkPlanet.planetColor, Theme.cfgBg, 0.35)
                                }
                            }

                            scale: netMa.pressed ? 0.90
                                : (netMa.containsMouse ? 1.12 : (networkPlanet.isSelected ? 1.06 : 1.0))
                            Behavior on scale {
                                NumberAnimation {
                                    duration: Theme.animFast
                                    easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: root.signalIcon(networkPlanet.modelData.signal)
                                color: Theme.contrastText(networkPlanet.planetColor)
                                font.family: Theme.fontMono
                                font.pixelSize: Math.max(13, Math.round(networkPlanet.planetSize * 0.40))
                            }

                            // Замок для захищених мереж.
                            Rectangle {
                                visible: !networkPlanet.modelData.open && !networkPlanet.modelData.hidden
                                width: 14
                                height: 14
                                radius: 7
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: -2
                                anchors.rightMargin: -3
                                color: Theme.solarSurfaceHi
                                border.color: Theme.solarBorderHi
                                border.width: 1

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰌾"
                                    color: Theme.solarTextSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 8
                                }
                            }

                            Rectangle {
                                visible: networkPlanet.isConnected
                                width: 9
                                height: 9
                                radius: 4.5
                                anchors.left: parent.left
                                anchors.bottom: parent.bottom
                                anchors.leftMargin: 0
                                anchors.bottomMargin: 0
                                color: Theme.solarConnected
                                border.color: Theme.solarBg
                                border.width: 1
                            }

                            Text {
                                visible: networkPlanet.isBusy
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.bottom
                                anchors.topMargin: -2
                                text: "󰑐"
                                color: Theme.solarWarning
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                RotationAnimation on rotation {
                                    running: networkPlanet.isBusy && Theme.animEnabled
                                    from: 0
                                    to: 360
                                    duration: 900
                                    loops: Animation.Infinite
                                }
                            }

                            MouseArea {
                                id: netMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectNetwork(networkPlanet.modelData)
                            }
                        }

                        Rectangle {
                            anchors.top: netSphere.bottom
                            anchors.topMargin: 3
                            anchors.horizontalCenter: parent.horizontalCenter
                            implicitWidth: Math.min(
                                networkPlanet.ring.ring === 0 ? 78
                                    : (networkPlanet.ring.ring === 1 ? 68 : 60),
                                badgeText.implicitWidth + 12)
                            implicitHeight: 17
                            radius: 8
                            color: networkPlanet.isSelected ? Theme.solarSurfaceHi : Theme.solarSurface
                            border.width: 1
                            border.color: networkPlanet.isSelected
                                ? Theme.solarBorderFocus
                                : (networkPlanet.isConnected ? Theme.solarConnected : Theme.solarBorder)
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                id: badgeText
                                anchors.centerIn: parent
                                width: parent.width - 8
                                text: networkPlanet.modelData.ssid
                                color: networkPlanet.isSelected || networkPlanet.isConnected
                                    ? Theme.solarText : Theme.solarTextSub
                                font.pixelSize: 9
                                font.bold: true
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignHCenter
                            }
                        }
                    }
                }

                ColumnLayout {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: (root.interfaceReady && root.wifiOn
                        && root.orbitNetworks.length === 0) ? 82 : 0
                    width: Math.min(parent.width - 48, 320)
                    spacing: 6
                    visible: !root.interfaceReady || !root.wifiOn || root.orbitNetworks.length === 0

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.wifiOn && root.hasAdapter ? "󰖩" : "󰤮"
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 30
                    }
                    Text {
                        Layout.fillWidth: true
                        text: !root.backendAvailable
                            ? I18n.t("wifimenu.network_manager_unavailable_nmcli")
                            : (!root.hasAdapter
                                ? I18n.t("wifimenu.no_wi_fi_adapter_found")
                                : (!root.wifiOn ? I18n.t("wifimenu.wi_fi_is_off") : I18n.t("wifimenu.no_networks_found")))
                        color: Theme.solarTextSub
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: root.interfaceReady && root.wifiOn && root.orbitNetworks.length === 0
                        text: root.scanning ? I18n.t("bluetoothmenu.scanning") : I18n.t("wifimenu.click_update_at_the_bottom")
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }

            // ================= List view =================
            ScrollView {
                id: listScroll
                visible: root.viewMode === "list" && root.interfaceReady && root.wifiOn
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true

                Column {
                    width: listScroll.availableWidth
                    spacing: 10

                    Text {
                        text: I18n.t("wifimenu.current_connection")
                        color: Theme.solarText
                        font.bold: true
                        font.pixelSize: 12
                    }

                    Text {
                        visible: root.connectedNetworks.length === 0
                        text: I18n.t("wifimenu.no_active_wi_fi_connection")
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }

                    Rectangle {
                        visible: root.connectedNetworks.length > 0
                        width: parent.width
                        radius: Theme.radiusMd
                        color: Theme.solarSurface
                        border.color: Theme.solarBorder
                        border.width: 1
                        implicitHeight: connectedCol.implicitHeight + 8

                        Column {
                            id: connectedCol
                            width: parent.width
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: root.connectedNetworks

                                delegate: Item {
                                    id: connectedRow
                                    required property var modelData
                                    width: connectedCol.width
                                    height: 54

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        radius: Theme.radiusSm
                                        color: rowMa.containsMouse ? Theme.glassCardHover : "transparent"
                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 9
                                        spacing: 9
                                        z: 1

                                        Rectangle {
                                            implicitWidth: 34
                                            implicitHeight: 34
                                            radius: 17
                                            color: Theme.solarGlowOn
                                            border.color: Theme.solarConnected
                                            border.width: 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.signalIcon(connectedRow.modelData.signal)
                                                color: Theme.solarConnected
                                                font.family: Theme.fontMono
                                                font.pixelSize: 16
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                Layout.fillWidth: true
                                                text: connectedRow.modelData.ssid
                                                color: Theme.solarText
                                                font.bold: true
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: root.netSubtitle(connectedRow.modelData)
                                                color: Theme.solarTextMuted
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Text {
                                            visible: !connectedRow.modelData.open && !connectedRow.modelData.hidden
                                            text: "󰌾"
                                            color: Theme.solarTextMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 13
                                        }

                                        Rectangle {
                                            implicitWidth: 98
                                            implicitHeight: 30
                                            radius: Theme.radiusSm
                                            color: disconnectMa.containsMouse
                                                ? Qt.rgba(Theme.solarError.r, Theme.solarError.g,
                                                          Theme.solarError.b, 0.28)
                                                : Qt.rgba(Theme.solarError.r, Theme.solarError.g,
                                                          Theme.solarError.b, 0.14)
                                            border.color: Theme.solarError
                                            border.width: 1
                                            opacity: (root.connecting || root.disconnecting) ? 0.55 : 1

                                            Text {
                                                anchors.centerIn: parent
                                                width: parent.width - 8
                                                text: root.netActionText(connectedRow.modelData)
                                                color: Theme.solarError
                                                font.bold: true
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                                horizontalAlignment: Text.AlignHCenter
                                            }
                                            MouseArea {
                                                id: disconnectMa
                                                anchors.fill: parent
                                                enabled: !root.connecting && !root.disconnecting
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.disconnectNetwork(connectedRow.modelData)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: rowMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectNetwork(connectedRow.modelData)
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        text: I18n.plural("wifimenu.available_networks_count",
                                          root.availableNetworks.length)
                        color: Theme.solarText
                        font.bold: true
                        font.pixelSize: 12
                        topPadding: 2
                    }

                    Text {
                        visible: root.availableNetworks.length === 0
                        text: root.scanning ? I18n.t("bluetoothmenu.scanning") : I18n.t("wifimenu.no_networks_found")
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }

                    Rectangle {
                        visible: root.availableNetworks.length > 0
                        width: parent.width
                        radius: Theme.radiusMd
                        color: Theme.solarSurface
                        border.color: Theme.solarBorder
                        border.width: 1
                        implicitHeight: availableCol.implicitHeight + 8

                        Column {
                            id: availableCol
                            width: parent.width
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: root.availableNetworks

                                delegate: Item {
                                    id: availableRow
                                    required property var modelData
                                    width: availableCol.width
                                    height: 54

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        radius: Theme.radiusSm
                                        color: availMa.containsMouse ? Theme.glassCardHover : "transparent"
                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 9
                                        spacing: 9
                                        z: 1

                                        Rectangle {
                                            implicitWidth: 34
                                            implicitHeight: 34
                                            radius: 17
                                            color: Theme.solarGlow
                                            border.color: Theme.solarBorderHi
                                            border.width: 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.signalIcon(availableRow.modelData.signal)
                                                color: root.networkColor(availableRow.modelData)
                                                font.family: Theme.fontMono
                                                font.pixelSize: 16
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                Layout.fillWidth: true
                                                text: availableRow.modelData.ssid
                                                color: Theme.solarText
                                                font.bold: true
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: root.netSubtitle(availableRow.modelData)
                                                color: Theme.solarTextMuted
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Text {
                                            visible: !availableRow.modelData.open && !availableRow.modelData.hidden
                                            text: "󰌾"
                                            color: Theme.solarTextMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 13
                                        }

                                        Rectangle {
                                            implicitWidth: 98
                                            implicitHeight: 30
                                            radius: Theme.radiusSm
                                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                                           connectMa.containsMouse ? 0.32 : 0.18)
                                            border.color: Theme.accent
                                            border.width: 1
                                            opacity: (root.connecting || root.disconnecting) ? 0.55 : 1

                                            Text {
                                                anchors.centerIn: parent
                                                width: parent.width - 8
                                                text: root.netActionText(availableRow.modelData)
                                                color: Theme.solarText
                                                font.bold: true
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                                horizontalAlignment: Text.AlignHCenter
                                            }
                                            MouseArea {
                                                id: connectMa
                                                anchors.fill: parent
                                                enabled: !root.connecting && !root.disconnecting
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.requestConnect(availableRow.modelData)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: availMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectNetwork(availableRow.modelData)
                                    }
                                }
                            }
                        }
                    }

                    Item { width: 1; height: 4 }
                }
            }

            // Список при вимкненому Wi-Fi / без адаптера.
            Item {
                visible: root.viewMode === "list" && (!root.interfaceReady || !root.wifiOn)
                Layout.fillWidth: true
                Layout.fillHeight: true

                ColumnLayout {
                    anchors.centerIn: parent
                    width: Math.min(parent.width - 48, 320)
                    spacing: 6

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.wifiOn && root.hasAdapter ? "󰖩" : "󰤮"
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 30
                    }
                    Text {
                        Layout.fillWidth: true
                        text: !root.backendAvailable
                            ? I18n.t("wifimenu.network_manager_unavailable_nmcli")
                            : (!root.hasAdapter
                                ? I18n.t("wifimenu.no_wi_fi_adapter_found")
                                : I18n.t("wifimenu.wi_fi_is_off"))
                        color: Theme.solarTextSub
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // ================= Bottom dock =================
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 64
                radius: Theme.radiusLg
                color: Theme.solarSurface
                border.color: root.hasSelection ? Theme.solarBorderFocus : Theme.solarBorder
                border.width: 1

                Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 10
                    visible: root.hasSelection

                    Rectangle {
                        implicitWidth: 38
                        implicitHeight: 38
                        radius: 19
                        color: root.selectedNetwork
                            ? (root.selectedNetwork.inUse ? Theme.solarGlowOn : Theme.solarGlow)
                            : Theme.solarSurfaceHi
                        border.color: root.selectedNetwork
                            ? (root.selectedNetwork.inUse ? Theme.solarConnected : Theme.solarBorderHi)
                            : Theme.solarBorder
                        border.width: 1

                        Text {
                            anchors.centerIn: parent
                            text: root.selectedNetwork
                                ? root.signalIcon(root.selectedNetwork.signal) : "󰤮"
                            color: root.selectedNetwork
                                ? (root.selectedNetwork.inUse ? Theme.solarConnected : Theme.solarText)
                                : Theme.solarTextMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 18
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            text: root.selectedNetwork
                                ? root.selectedNetwork.ssid : I18n.t("wifimenu.network_not_found")
                            color: root.selectedNetwork ? Theme.solarText : Theme.solarTextMuted
                            font.bold: true
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.errorText.length > 0
                                ? root.errorText
                                : (root.selectedNetwork
                                    ? root.netSubtitle(root.selectedNetwork)
                                    : I18n.t("wifimenu.update_the_list_or_choose_another_planet"))
                            color: root.errorText.length > 0
                                ? Theme.solarError
                                : (root.selectedNetwork && root.selectedNetwork.inUse
                                    ? Theme.solarConnected : Theme.solarTextMuted)
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        visible: root.selectedNetwork !== null
                        implicitWidth: 104
                        implicitHeight: 34
                        radius: Theme.radiusSm
                        opacity: (root.connecting || root.disconnecting || !root.interfaceReady || !root.wifiOn)
                            ? 0.55 : 1
                        color: root.selectedNetwork && root.selectedNetwork.inUse
                            ? Qt.rgba(Theme.solarError.r, Theme.solarError.g,
                                      Theme.solarError.b,
                                      actionMa.containsMouse ? 0.30 : 0.16)
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                      actionMa.containsMouse ? 0.34 : 0.20)
                        border.color: root.selectedNetwork && root.selectedNetwork.inUse
                            ? Theme.solarError : Theme.accent
                        border.width: 1

                        Text {
                            anchors.centerIn: parent
                            width: parent.width - 8
                            text: root.netActionText(root.selectedNetwork)
                            color: root.selectedNetwork && root.selectedNetwork.inUse
                                ? Theme.solarError : Theme.solarText
                            font.bold: true
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            horizontalAlignment: Text.AlignHCenter
                        }
                        MouseArea {
                            id: actionMa
                            anchors.fill: parent
                            enabled: !root.connecting && !root.disconnecting
                                && root.interfaceReady && root.wifiOn
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!root.selectedNetwork)
                                    return
                                if (root.selectedNetwork.inUse)
                                    root.disconnectNetwork(root.selectedNetwork)
                                else
                                    root.requestConnect(root.selectedNetwork)
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: 14
                        color: dockCloseMa.containsMouse ? Theme.glassCardHover : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: Theme.solarTextMuted
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: dockCloseMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectedSsid = ""
                        }
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 10
                    visible: !root.hasSelection

                    Rectangle {
                        implicitWidth: 148
                        implicitHeight: 36
                        radius: Theme.radiusSm
                        enabled: root.interfaceReady && root.wifiOn && !root.scanning
                        opacity: enabled ? 1 : 0.5
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                       refreshMa.containsMouse && enabled ? 0.34 : 0.16)
                        border.color: root.scanning ? Theme.accent : Theme.solarBorderHi
                        border.width: 1

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                text: "󰑐"
                                color: root.scanning ? Theme.accent : Theme.solarTextSub
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                                RotationAnimation on rotation {
                                    running: root.scanning && Theme.animEnabled
                                    from: 0
                                    to: 360
                                    duration: 900
                                    loops: Animation.Infinite
                                }
                            }
                            Text {
                                text: root.scanning ? I18n.t("bluetoothmenu.scanning") : I18n.t("wallpaperpicker.refresh")
                                color: Theme.solarText
                                font.bold: true
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: refreshMa
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: root.interfaceReady && root.wifiOn && !root.scanning
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.clearError()
                                root.refreshAll(true)
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.hintText
                        color: root.errorText.length > 0 ? Theme.solarError : Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        text: I18n.plural("wifimenu.networks_count", root.networks.length)
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }
            }
        }

        // ================= Password dialog =================
        Item {
            anchors.fill: parent
            visible: root.passwordMode
            z: 100

            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b, 0.58)
                radius: Theme.radiusXl
            }
            MouseArea { anchors.fill: parent }

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - 48, 360)
                height: dialogCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCardActive
                border.color: Theme.solarBorderFocus
                border.width: 1

                ColumnLayout {
                    id: dialogCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 9

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("wifimenu.wi_fi_connection")
                        color: Theme.solarText
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.pendingNetwork
                            ? root.pendingNetwork.ssid + " · " + root.netSubtitle(root.pendingNetwork)
                            : root.pendingSsid
                        color: Theme.solarTextSub
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 36
                        radius: Theme.radiusSm
                        color: Theme.glassCard
                        border.color: pwdInput.activeFocus ? Theme.solarBorderFocus : Theme.solarBorder
                        border.width: 1

                        TextInput {
                            id: pwdInput
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.solarText
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            echoMode: TextInput.Password
                            passwordCharacter: "•"
                            selectByMouse: true
                            clip: true
                            onTextChanged: root.password = text
                            onAccepted: root.submitPassword()
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            visible: pwdInput.text.length === 0
                            text: I18n.t("wifimenu.password")
                            color: Theme.solarTextMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.errorText.length > 0
                        text: root.errorText
                        color: Theme.solarError
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: 92
                            implicitHeight: 30
                            radius: Theme.radiusSm
                            color: dialogCancelMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                            border.color: Theme.solarBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: I18n.t("wifimenu.cancel")
                                color: Theme.solarTextSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                            MouseArea {
                                id: dialogCancelMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.cancelPassword()
                            }
                        }

                        Rectangle {
                            implicitWidth: 100
                            implicitHeight: 30
                            radius: Theme.radiusSm
                            opacity: root.connecting ? 0.55 : 1
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                           dialogConnectMa.containsMouse ? 0.34 : 0.20)
                            border.color: Theme.accent
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: root.connecting ? I18n.t("bluetoothmenu.connecting") : I18n.t("bluetoothmenu.connect")
                                color: Theme.solarText
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.bold: true
                            }
                            MouseArea {
                                id: dialogConnectMa
                                anchors.fill: parent
                                enabled: !root.connecting
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.submitPassword()
                            }
                        }
                    }
                }
            }
        }
    }
}
