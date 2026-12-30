pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// ============================================================================
// VpnService — керування WireGuard / OpenVPN (NetworkManager) та Tailscale.
// 0.0% idle CPU: жодного фонового поллінгу.
// - NM-профілі оновлюються при старті, подієво по CtrlService.wifiUpdated та при відкритті меню.
// - Tailscale опитується СТРОГО при відкритті меню або перемиканні.
// ============================================================================
QtObject {
    id: root

    property var profiles: [] // [{ name, uuid, type: "WG"|"OVPN"|"VPN", rawType, active }]
    property bool nmAvailable: true
    property bool _nmChecked: false
    property bool tailscaleAvailable: false
    property bool tailscaleConnected: false
    property string tailscaleIp: ""
    property string tailscaleExitNode: ""
    property string tailscaleHint: ""
    property bool busy: false
    property string lastError: ""

    readonly property var activeProfile: {
        var list = root.profiles || []
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].active)
                return list[i]
        }
        return null
    }
    readonly property bool anyActive: activeProfile !== null || tailscaleConnected
    readonly property string activeLabel: activeProfile
        ? String(activeProfile.name || "VPN")
        : (tailscaleConnected ? "Tailscale" : "")

    property string _nmBuf: ""
    property string _tsBuf: ""
    property string _actErr: ""

    // One-shot check for nmcli so iwd / systemd-networkd machines never spam spawn errors.
    property Process _nmCheckProc: Process {
        command: ["sh", "-c", "command -v nmcli >/dev/null 2>&1"]
        onExited: function(code) {
            root._nmChecked = true
            root.nmAvailable = (code === 0)
            if (root.nmAvailable) {
                root.refreshNm()
            } else {
                root.profiles = []
            }
        }
    }

    property Process _nmProc: Process {
        command: ["nmcli", "-t", "-f", "NAME,UUID,TYPE,ACTIVE", "connection", "show"]
        stdout: SplitParser {
            onRead: function(line) {
                root._nmBuf += line + "\n"
            }
        }
        onExited: function(code) {
            if (code === 0) {
                var out = []
                var lines = root._nmBuf.split("\n")
                for (var i = 0; i < lines.length; ++i) {
                    var ln = lines[i].trim()
                    if (!ln) continue
                    // Split from the right because NAME may contain escaped colons
                    var parts = ln.split(":")
                    if (parts.length < 4) continue
                    var activeStr = parts.pop()
                    var rawType = parts.pop()
                    var uuid = parts.pop()
                    var name = parts.join(":").replace(/\\:/g, ":")
                    var lt = String(rawType || "").toLowerCase()
                    if (lt !== "wireguard" && lt !== "vpn")
                        continue
                    var badge = lt === "wireguard" ? "WG" : "OVPN"
                    out.push({
                        name: name,
                        uuid: uuid,
                        type: badge,
                        rawType: lt,
                        active: activeStr === "yes"
                    })
                }
                out.sort(function(a, b) {
                    if (a.active !== b.active) return a.active ? -1 : 1
                    return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
                })
                root.profiles = out
            }
            root._nmBuf = ""
        }
    }

    property Process _tsProc: Process {
        command: ["sh", "-c", "command -v tailscale >/dev/null 2>&1 && tailscale status --json || exit 127"]
        stdout: SplitParser {
            onRead: function(line) {
                root._tsBuf += line + "\n"
            }
        }
        onExited: function(code) {
            if (code === 127) {
                root.tailscaleAvailable = false
                root.tailscaleConnected = false
                root.tailscaleIp = ""
                root.tailscaleExitNode = ""
                root._tsBuf = ""
                return
            }
            root.tailscaleAvailable = true
            try {
                var obj = JSON.parse(root._tsBuf)
                var state = String(obj.BackendState || "")
                root.tailscaleConnected = (state === "Running")
                var ips = (obj.TailscaleIPs && Array.isArray(obj.TailscaleIPs)) ? obj.TailscaleIPs : []
                root.tailscaleIp = ips.length > 0 ? String(ips[0]) : ""
                var exitName = ""
                if (obj.ExitNodeStatus && obj.ExitNodeStatus.TailscaleIPs && obj.ExitNodeStatus.TailscaleIPs.length > 0)
                    exitName = String(obj.ExitNodeStatus.TailscaleIPs[0])
                root.tailscaleExitNode = exitName
            } catch (e) {
                root.tailscaleConnected = false
            }
            root._tsBuf = ""
        }
    }

    property Process _actionProc: Process {
        stderr: SplitParser {
            onRead: function(line) {
                if (line && line.trim())
                    root._actErr += line.trim() + " "
            }
        }
        onExited: function(code) {
            root.busy = false
            var err = root._actErr.trim()
            root._actErr = ""
            if (code !== 0 && err.length > 0) {
                root.lastError = err
                if (err.toLowerCase().indexOf("operator") >= 0 || err.toLowerCase().indexOf("access denied") >= 0) {
                    root.tailscaleHint = "sudo tailscale set --operator=$USER"
                }
            } else {
                root.lastError = ""
            }
            root.refresh(root.tailscaleAvailable)
        }
    }

    property Timer _nmDebounce: Timer {
        interval: 350
        repeat: false
        onTriggered: root.refreshNm()
    }

    property Connections _ctrlConn: Connections {
        target: CtrlService
        function onWifiUpdated() {
            root._nmDebounce.restart()
        }
    }

    function refreshNm() {
        if (!root._nmChecked) {
            if (!_nmCheckProc.running)
                _nmCheckProc.running = true
            return
        }
        if (!root.nmAvailable || _nmProc.running)
            return
        root._nmBuf = ""
        _nmProc.running = true
    }

    function refreshTailscale() {
        if (_tsProc.running)
            return
        root._tsBuf = ""
        _tsProc.running = true
    }

    function refresh(includeTailscale) {
        root.refreshNm()
        if (includeTailscale === true)
            root.refreshTailscale()
    }

    function toggleConnection(uuid) {
        if (root.busy || !uuid || !root.nmAvailable)
            return false
        var target = null
        for (var i = 0; i < root.profiles.length; ++i) {
            if (root.profiles[i].uuid === uuid) {
                target = root.profiles[i]
                break
            }
        }
        var sub = (target && target.active) ? "down" : "up"
        root.busy = true
        root.lastError = ""
        root._actErr = ""
        _actionProc.command = ["nmcli", "connection", sub, "uuid", String(uuid)]
        _actionProc.running = true
        return true
    }

    function toggleTailscale() {
        if (root.busy || !root.tailscaleAvailable)
            return false
        var sub = root.tailscaleConnected ? "down" : "up"
        root.busy = true
        root.lastError = ""
        root.tailscaleHint = ""
        root._actErr = ""
        _actionProc.command = ["tailscale", sub]
        _actionProc.running = true
        return true
    }

    Component.onCompleted: {
        root.refreshNm()
    }
}
