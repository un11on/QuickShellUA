import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "../system/MonitorLayout.js" as MonitorLayout

ColumnLayout {
    id: root
    Layout.fillWidth: true
    spacing: 10

    property var manager: null
    property var monitor: null

    readonly property var resolutions: monitor ? MonitorLayout.resolutions(monitor) : []
    readonly property var refreshRates: monitor ? MonitorLayout.refreshRates(monitor, monitor.width, monitor.height) : []
    readonly property var scales: monitor ? MonitorLayout.scaleOptions(monitor.scale) : [1]
    readonly property var orientations: [0, 1, 2, 3]
    readonly property bool isPrimary: monitor && manager && manager.draftPrimary === monitor.name

    function orientationText(transform) {
        var _lang = I18n.language
        return MonitorLayout.orientationLabel(transform)
    }

    component Choice: ComboBox {
        id: cb
        property var labels: []
        property int currentChoice: -1
        signal chosen(int index)

        Layout.fillWidth: true
        implicitHeight: 32
        model: labels
        currentIndex: 0
        onActivated: function(index) { cb.chosen(index) }
        onCurrentChoiceChanged: syncChoice()
        onLabelsChanged: syncChoice()
        Component.onCompleted: syncChoice()

        function syncChoice() {
            if (currentChoice >= 0 && currentChoice < count)
                currentIndex = currentChoice
            else if (count > 0)
                currentIndex = 0
        }

        background: Rectangle {
            implicitHeight: 32
            radius: Theme.radiusSm
            color: Theme.glassCardHover
            border.width: 1
            border.color: cb.activeFocus ? Theme.accent : Theme.glassBorder
        }
        contentItem: Text {
            leftPadding: 10
            rightPadding: 26
            text: cb.currentIndex >= 0 && cb.currentIndex < cb.labels.length
                  ? cb.labels[cb.currentIndex] : "—"
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: 11
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
        indicator: Text {
            x: cb.width - width - 10
            anchors.verticalCenter: parent.verticalCenter
            text: "⌄"
            color: Theme.textSub
            font.pixelSize: 12
        }
        delegate: ItemDelegate {
            width: cb.width
            implicitHeight: 28
            contentItem: Text {
                text: modelData
                color: highlighted ? Theme.accent : Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 11
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
            }
            background: Rectangle {
                color: highlighted ? Theme.glassCardHover : "transparent"
            }
        }
        popup: Popup {
            y: cb.height + 2
            width: cb.width
            implicitHeight: Math.min(260, contentItem.implicitHeight + 8)
            padding: 4
            background: Rectangle {
                radius: Theme.radiusSm
                color: Theme.glassPopupSolid
                border.color: Theme.glassBorder
                border.width: 1
            }
            contentItem: ListView {
                clip: true
                implicitHeight: contentHeight
                model: cb.delegateModel
                currentIndex: cb.highlightedIndex
                ScrollIndicator.vertical: ScrollIndicator {}
            }
        }
    }

    component FieldRow: RowLayout {
        id: fr
        property string label: ""
        default property alias content: holder.data
        Layout.fillWidth: true
        spacing: 10
        Text {
            Layout.preferredWidth: 154
            text: fr.label
            color: Theme.textSub
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 12
        }
        RowLayout {
            id: holder
            Layout.fillWidth: true
            spacing: 6
        }
    }

    Text {
        visible: !monitor
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignHCenter
        text: I18n.t("settings.displaysettingspanel.select_a_display_in_the_layout_or_in_the_lis")
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.weight: Theme.fontWeightRegular
        font.pixelSize: 13
    }

    // ---------------------------------------------------------- Main settings
    Rectangle {
        visible: monitor !== null
        Layout.fillWidth: true
        implicitHeight: mainCol.implicitHeight + 28
        radius: Theme.radiusLg
        color: Theme.glassCard
        border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
        border.width: 1

        ColumnLayout {
            id: mainCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Text {
                        Layout.fillWidth: true
                        text: root.monitor ? root.monitor.name : ""
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 16
                        font.bold: true
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.monitor ? (root.monitor.description || "") : ""
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }
                }
                Rectangle {
                    visible: root.isPrimary
                    implicitWidth: primaryTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 12
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                    border.color: Theme.accent
                    border.width: 1
                    Text {
                        id: primaryTxt
                        anchors.centerIn: parent
                        text: I18n.t("settings.displaycanvas.primary")
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                    }
                }
                Rectangle {
                    visible: !root.isPrimary
                    implicitWidth: makePrimaryTxt.implicitWidth + 18
                    implicitHeight: 26
                    radius: Theme.radiusSm
                    color: makePrimaryMa.containsMouse ? Theme.glassCardHover : Theme.glassBg
                    border.color: Theme.glassBorder
                    border.width: 1
                    Text {
                        id: makePrimaryTxt
                        anchors.centerIn: parent
                        text: I18n.t("settings.displaysettingspanel.make_primary")
                        color: Theme.accent
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                    }
                    MouseArea {
                        id: makePrimaryMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.manager && root.monitor) root.manager.setDraftPrimary(root.monitor.name)
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.glassBorder }

            FieldRow {
                label: I18n.t("settings.displaysettingspanel.display_enabled")
                SolarSwitch {
                    checked: root.monitor ? !root.monitor.disabled : false
                    interactive: !(root.monitor && !root.monitor.disabled
                                   && root.manager && root.manager.activeCount(root.manager.draft) <= 1)
                    onToggled: {
                        if (root.manager && root.monitor)
                            root.manager.updateDraft(root.monitor.name, { disabled: !root.monitor.disabled })
                    }
                }
                Text {
                    Layout.fillWidth: true
                    text: root.monitor && root.monitor.disabled ? I18n.t("dashboardmenu.disabled") : I18n.t("dashboardmenu.enabled")
                    color: root.monitor && root.monitor.disabled ? Theme.accentRed : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }
            }

            FieldRow {
                label: I18n.t("settings.displaysettingspanel.resolution")
                Choice {
                    labels: root.resolutions.map(function(r) { return r.width + "×" + r.height })
                    currentChoice: {
                        if (!root.monitor) return -1
                        for (var i = 0; i < root.resolutions.length; ++i)
                            if (root.resolutions[i].width === root.monitor.width
                                    && root.resolutions[i].height === root.monitor.height) return i
                        return -1
                    }
                    onChosen: function(index) {
                        if (!root.monitor || index < 0 || index >= root.resolutions.length) return
                        var r = root.resolutions[index]
                        root.manager.updateDraft(root.monitor.name, { width: r.width, height: r.height })
                    }
                }
            }

            FieldRow {
                label: I18n.t("settings.displaysettingspanel.refresh_rate")
                Choice {
                    labels: root.refreshRates.map(function(rr) {
                        return I18n.t("settings.displaycanvas.hz_value", {
                            value: Math.round(rr * 100) / 100
                        })
                    })
                    currentChoice: {
                        if (!root.monitor) return -1
                        var best = -1, diff = 1e9
                        for (var i = 0; i < root.refreshRates.length; ++i) {
                            var d = Math.abs(root.refreshRates[i] - root.monitor.refreshRate)
                            if (d < diff) { diff = d; best = i }
                        }
                        return diff < 0.2 ? best : -1
                    }
                    onChosen: function(index) {
                        if (!root.monitor || index < 0 || index >= root.refreshRates.length) return
                        root.manager.updateDraft(root.monitor.name, { refreshRate: root.refreshRates[index] })
                    }
                }
            }

            FieldRow {
                label: I18n.t("settings.displaysettingspanel.scale")
                Choice {
                    labels: root.scales.map(function(s) { return Math.round(s * 100) + "%" })
                    currentChoice: {
                        if (!root.monitor) return -1
                        var best = -1, diff = 1e9
                        for (var i = 0; i < root.scales.length; ++i) {
                            var d = Math.abs(root.scales[i] - root.monitor.scale)
                            if (d < diff) { diff = d; best = i }
                        }
                        return diff < 0.01 ? best : -1
                    }
                    onChosen: function(index) {
                        if (!root.monitor || index < 0 || index >= root.scales.length) return
                        root.manager.updateDraft(root.monitor.name, { scale: root.scales[index] })
                    }
                }
            }

            FieldRow {
                label: I18n.t("settings.displaysettingspanel.orientation")
                Choice {
                    labels: root.orientations.map(function(t) {
                        var _lang = I18n.language
                        return MonitorLayout.orientationLabel(t)
                    })
                    currentChoice: {
                        if (!root.monitor) return -1
                        var t = Number(root.monitor.transform) || 0
                        return root.orientations.indexOf(t)
                    }
                    onChosen: function(index) {
                        if (!root.monitor || index < 0) return
                        root.manager.updateDraft(root.monitor.name, { transform: root.orientations[index] })
                    }
                }
            }
        }
    }

    // ---------------------------------------------------------- Info
    Rectangle {
        visible: monitor !== null
        Layout.fillWidth: true
        implicitHeight: infoCol.implicitHeight + 28
        radius: Theme.radiusLg
        color: Theme.glassCard
        border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
        border.width: 1

        ColumnLayout {
            id: infoCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 6

            Text {
                text: I18n.t("settings.displaysettingspanel.current_status_and_supported_modes")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
                font.bold: true
                font.letterSpacing: 1.0
            }
            Text {
                Layout.fillWidth: true
                text: root.monitor
                    ? I18n.t("settings.displaysettingspanel.mode_summary", {
                        width: root.monitor.width,
                        height: root.monitor.height,
                        refresh: Math.round(root.monitor.refreshRate * 100) / 100,
                        scale: Math.round((root.monitor.scale || 1) * 100),
                        orientation: root.orientationText(root.monitor.transform),
                        x: root.monitor.x,
                        y: root.monitor.y
                    })
                    : ""
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 11
                wrapMode: Text.WordWrap
            }
            Text {
                Layout.fillWidth: true
                text: root.monitor
                    ? I18n.t("settings.displaysettingspanel.supported_summary", {
                        modes: root.monitor.availableModes.length,
                        resolutions: root.resolutions.length,
                        rates: root.refreshRates.length
                    })
                    : ""
                color: Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 10
                wrapMode: Text.WordWrap
            }
            Text {
                Layout.fillWidth: true
                visible: root.resolutions.length > 0
                text: I18n.t("settings.displaysettingspanel.resolutions_value", {
                    list: root.resolutions.map(function(r) {
                        return r.width + "×" + r.height
                    }).join(", ")
                })
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
                wrapMode: Text.WordWrap
            }
            Text {
                Layout.fillWidth: true
                visible: root.refreshRates.length > 0
                text: I18n.t("settings.displaysettingspanel.rates_value", {
                    list: root.refreshRates.map(function(rr) {
                        return I18n.t("settings.displaycanvas.hz_value", {
                            value: Math.round(rr * 100) / 100
                        })
                    }).join(", ")
                })
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
                wrapMode: Text.WordWrap
            }
        }
    }
}
