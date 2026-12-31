pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../.."
import "../../.."

// ============================================================================
// LyricsControlOverlay — clean, unobtrusive hover toolbar + candidate switcher
// + manual search + full scrollable transcript view shared by LyricsWidget and
// MediaPlayerPanel.
//
// In normal viewing (mouse outside & picker closed), renders NOTHING on screen
// so lyrics remain completely clean and distraction-free.
// ============================================================================
Item {
    id: root

    property bool parentHovered: false
    property bool compactMode: false
    property bool expandedTranscript: false
    property color activeColor: Theme.accent
    property color textColor: Theme.textSub
    property string fontFamily: Theme.fontUi
    property int baseFontSize: 13

    property bool pickerOpen: false
    property string searchDraft: ""

    readonly property real hairline: DisplayScaleService.activeHairline
    readonly property bool controlsVisible: (root.parentHovered || barHover.hovered || root.pickerOpen)
        && LyricsService.eligible

    function openPicker(focusSearch) {
        root.searchDraft = LyricsService.suggestedSearchQuery()
        searchInput.text = root.searchDraft
        root.pickerOpen = true
        if (focusSearch) {
            Qt.callLater(function() {
                searchInput.forceActiveFocus()
                searchInput.selectAll()
            })
        }
    }

    function closePicker() {
        root.pickerOpen = false
    }

    function triggerManualSearch() {
        var q = String(searchInput.text || "").trim()
        if (q.length === 0)
            q = LyricsService.suggestedSearchQuery()
        if (q.length === 0)
            return
        LyricsService.manualSearch(q)
    }

    function formatDuration(sec) {
        var s = Math.round(Number(sec) || 0)
        if (s <= 0)
            return ""
        var m = Math.floor(s / 60)
        var r = s % 60
        return m + ":" + (r < 10 ? "0" + r : String(r))
    }

    Connections {
        target: LyricsService
        function onTrackKeyChanged() {
            if (root.pickerOpen)
                root.closePicker()
            root.expandedTranscript = false
        }
    }

    // ---------------- Full scrollable transcript view (when toggled on) ----------------
    Rectangle {
        id: transcriptBackdrop
        anchors.fill: parent
        visible: root.expandedTranscript && !root.pickerOpen && LyricsService.state === "ready"
        radius: root.compactMode ? Theme.radiusMd : 14
        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.94)

        ListView {
            id: transcriptList
            anchors.fill: parent
            anchors.topMargin: 36
            anchors.bottomMargin: 8
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            clip: true
            spacing: 4
            boundsBehavior: Flickable.StopAtBounds
            model: LyricsService.lines

            property bool userScrolling: dragging || flicking

            Connections {
                target: LyricsService
                function onActiveIndexChanged() {
                    if (transcriptBackdrop.visible
                            && !transcriptList.userScrolling
                            && LyricsService.activeIndex >= 0
                            && LyricsService.activeIndex < transcriptList.count) {
                        transcriptList.positionViewAtIndex(LyricsService.activeIndex, ListView.Center)
                    }
                }
            }

            delegate: Rectangle {
                id: lineDel
                required property int index
                required property var modelData
                readonly property bool isCurrent: LyricsService.timed && index === LyricsService.activeIndex

                width: transcriptList.width
                height: Math.max(20, lineTxt.implicitHeight + 6)
                radius: 6
                color: isCurrent
                    ? Qt.rgba(root.activeColor.r, root.activeColor.g, root.activeColor.b, 0.14)
                    : (lineMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")

                Text {
                    id: lineTxt
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: lineDel.modelData && lineDel.modelData.text !== undefined
                        ? String(lineDel.modelData.text) : ""
                    color: lineDel.isCurrent ? root.activeColor : root.textColor
                    font.family: root.fontFamily
                    font.pixelSize: Math.max(11, root.compactMode ? 12 : Math.min(16, root.baseFontSize))
                    font.weight: lineDel.isCurrent ? Font.DemiBold : Font.Normal
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }

                MouseArea {
                    id: lineMa
                    anchors.fill: parent
                    hoverEnabled: LyricsService.timed
                    enabled: LyricsService.timed && lineDel.modelData && Number(lineDel.modelData.time) >= 0
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        if (lineDel.modelData && Number(lineDel.modelData.time) >= 0)
                            MediaService.seekTo(Number(lineDel.modelData.time))
                    }
                }
            }
        }
    }

    // ---------------- Unobtrusive top hover control bar ----------------
    Rectangle {
        id: controlBar
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.left: root.compactMode ? parent.left : undefined
        anchors.margins: 6
        height: 26
        width: root.compactMode ? undefined : Math.min(parent.width - 12, barRow.implicitWidth + 14)
        radius: 8
        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.92)
        border.width: root.hairline
        border.color: Theme.glassBorder
        opacity: (root.controlsVisible && !root.pickerOpen) ? 1.0 : 0.0
        visible: opacity > 0.01 && !root.pickerOpen
        z: 10

        Behavior on opacity {
            enabled: Theme.animEnabled
            NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
        }

        HoverHandler { id: barHover }

        RowLayout {
            id: barRow
            anchors.fill: parent
            anchors.leftMargin: 7
            anchors.rightMargin: 7
            spacing: 5

            // Format badge: LRC / Plain / Searching
            Rectangle {
                Layout.preferredHeight: 18
                Layout.preferredWidth: badgeTxt.implicitWidth + 10
                radius: 5
                color: LyricsService.timed
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                    : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                border.width: root.hairline
                border.color: LyricsService.timed
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)
                    : Theme.softBorder

                Text {
                    id: badgeTxt
                    anchors.centerIn: parent
                    text: LyricsService.state === "loading"
                        ? "…"
                        : (LyricsService.timed
                            ? I18n.t("mediaplayerpanel.badge_lrc")
                            : I18n.t("mediaplayerpanel.badge_plain"))
                    color: LyricsService.timed ? Theme.accent : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.weight: Font.DemiBold
                }
            }

            Item {
                visible: root.compactMode
                Layout.fillWidth: true
            }

            // Timing shift cluster: -0.5s | offset | +0.5s (for synced LRC)
            RowLayout {
                visible: LyricsService.state === "ready" && LyricsService.timed
                spacing: 3

                Rectangle {
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 18
                    radius: 5
                    color: minusMa.containsMouse ? Theme.glassCardHover : "transparent"
                    border.width: root.hairline
                    border.color: Theme.softBorder

                    Text {
                        anchors.centerIn: parent
                        text: "−0.5s"
                        color: minusMa.containsMouse ? Theme.text : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                    MouseArea {
                        id: minusMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: LyricsService.adjustOffset(-500)
                    }
                }

                Rectangle {
                    Layout.preferredWidth: Math.max(34, offTxt.implicitWidth + 10)
                    Layout.preferredHeight: 18
                    radius: 5
                    color: LyricsService.offsetMs !== 0
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : (resetOffMa.containsMouse ? Theme.glassCardHover : "transparent")
                    border.width: root.hairline
                    border.color: LyricsService.offsetMs !== 0 ? Theme.accent : Theme.softBorder

                    Text {
                        id: offTxt
                        anchors.centerIn: parent
                        text: LyricsService.formatOffsetLabel()
                        color: LyricsService.offsetMs !== 0 ? Theme.accent : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.weight: LyricsService.offsetMs !== 0 ? Font.DemiBold : Font.Normal
                    }
                    MouseArea {
                        id: resetOffMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: LyricsService.setOffset(0)
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 18
                    radius: 5
                    color: plusMa.containsMouse ? Theme.glassCardHover : "transparent"
                    border.width: root.hairline
                    border.color: Theme.softBorder

                    Text {
                        anchors.centerIn: parent
                        text: "+0.5s"
                        color: plusMa.containsMouse ? Theme.text : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                    MouseArea {
                        id: plusMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: LyricsService.adjustOffset(500)
                    }
                }
            }

            // Divider
            Rectangle {
                visible: LyricsService.state === "ready"
                Layout.preferredWidth: root.hairline
                Layout.preferredHeight: 12
                color: Theme.softBorder
            }

            // Variants / Wrong lyrics? button
            Rectangle {
                Layout.preferredHeight: 18
                Layout.preferredWidth: varRow.implicitWidth + 10
                radius: 5
                color: varMa.containsMouse ? Theme.glassCardHover : "transparent"
                border.width: root.hairline
                border.color: LyricsService.manualBinding ? Theme.accent : Theme.softBorder

                RowLayout {
                    id: varRow
                    anchors.centerIn: parent
                    spacing: 4

                    Text {
                        text: "󰍉"
                        color: varMa.containsMouse || LyricsService.manualBinding ? Theme.accent : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                    Text {
                        text: root.compactMode
                            ? I18n.t("mediaplayerpanel.variants")
                            : I18n.t("mediaplayerpanel.wrong_lyrics")
                        color: varMa.containsMouse ? Theme.text : Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                    }
                }

                MouseArea {
                    id: varMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openPicker(LyricsService.candidates.length === 0)
                }
            }

            // Compact / Full view toggle (works for both synced and plain lyrics)
            Rectangle {
                visible: LyricsService.state === "ready"
                Layout.preferredWidth: 22
                Layout.preferredHeight: 18
                radius: 5
                color: root.expandedTranscript
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                    : (viewMa.containsMouse ? Theme.glassCardHover : "transparent")
                border.width: root.hairline
                border.color: root.expandedTranscript ? Theme.accent : Theme.softBorder

                Text {
                    anchors.centerIn: parent
                    text: root.expandedTranscript ? "󰡍" : "󰘖"
                    color: root.expandedTranscript ? Theme.accent : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }
                MouseArea {
                    id: viewMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.expandedTranscript = !root.expandedTranscript
                }
            }
        }
    }

    // ---------------- Candidate Switcher & Manual Search Sheet ----------------
    Rectangle {
        id: pickerSheet
        anchors.fill: parent
        visible: root.pickerOpen
        radius: root.compactMode ? Theme.radiusMd : 14
        color: Theme.glassPopupSolid
        border.width: root.hairline
        border.color: Theme.glassBorder
        clip: true
        z: 20

        // Absorb wheel/clicks so underlying panels do not scroll or close
        MouseArea {
            anchors.fill: parent
            onWheel: function(wheel) { wheel.accepted = true }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 8
            spacing: 6

            // Manual search row
            RowLayout {
                Layout.fillWidth: true
                spacing: 5

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 26
                    radius: 7
                    color: Theme.bgSurface
                    border.width: root.hairline
                    border.color: searchInput.activeFocus ? Theme.accent : Theme.softBorder
                    clip: true

                    TextInput {
                        id: searchInput
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                        selectedTextColor: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        clip: true
                        onAccepted: root.triggerManualSearch()
                        Keys.onEscapePressed: root.closePicker()

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            visible: searchInput.text.length === 0 && !searchInput.activeFocus
                            text: I18n.t("mediaplayerpanel.search_placeholder")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }
                }

                Rectangle {
                    Layout.preferredHeight: 26
                    Layout.preferredWidth: searchBtnTxt.implicitWidth + 14
                    radius: 7
                    color: searchBtnMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                        : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                    border.width: root.hairline
                    border.color: Theme.accent

                    Text {
                        id: searchBtnTxt
                        anchors.centerIn: parent
                        text: LyricsService.manualSearching
                            ? "…"
                            : I18n.t("mediaplayerpanel.search_btn")
                        color: Theme.accent
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: searchBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.triggerManualSearch()
                    }
                }

                // Reset manual override button (shown only if track has a saved manual binding)
                Rectangle {
                    visible: LyricsService.manualBinding
                    Layout.preferredHeight: 26
                    Layout.preferredWidth: autoTxt.implicitWidth + 12
                    radius: 7
                    color: autoMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface
                    border.width: root.hairline
                    border.color: Theme.softBorder

                    Text {
                        id: autoTxt
                        anchors.centerIn: parent
                        text: I18n.t("mediaplayerpanel.reset_binding")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                    }
                    MouseArea {
                        id: autoMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            LyricsService.resetManualBinding()
                            root.closePicker()
                        }
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 26
                    Layout.preferredHeight: 26
                    radius: 7
                    color: closeMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface
                    border.width: root.hairline
                    border.color: Theme.softBorder

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeMa.containsMouse ? Theme.text : Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.closePicker()
                    }
                }
            }

            // 1px hairline separator
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: root.hairline
                color: Theme.softBorder
            }

            // Candidate list
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 16
                    visible: LyricsService.manualSearching || LyricsService.candidates.length === 0
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: LyricsService.manualSearching
                        ? I18n.t("mediaplayerpanel.searching_for_lyrics")
                        : I18n.t("mediaplayerpanel.no_candidates_hint")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                }

                ListView {
                    id: candList
                    anchors.fill: parent
                    visible: !LyricsService.manualSearching && LyricsService.candidates.length > 0
                    clip: true
                    spacing: 3
                    boundsBehavior: Flickable.StopAtBounds
                    model: LyricsService.candidates

                    delegate: Rectangle {
                        id: candRow
                        required property var modelData
                        readonly property bool isActiveMatch: LyricsService.state === "ready"
                            && String(modelData.title || "") === LyricsService.matchedTitle
                            && String(modelData.artist || "") === LyricsService.matchedArtist
                            && String(modelData.source || "") === LyricsService.source

                        width: candList.width
                        height: 30
                        radius: 6
                        color: isActiveMatch
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                            : (candMa.containsMouse ? Theme.glassCardHover : "transparent")
                        border.width: isActiveMatch ? root.hairline : 0
                        border.color: Theme.accent

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 7
                            spacing: 6

                            Rectangle {
                                Layout.preferredHeight: 16
                                Layout.preferredWidth: 32
                                radius: 4
                                color: candRow.modelData.synced
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                    : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)

                                Text {
                                    anchors.centerIn: parent
                                    text: candRow.modelData.synced ? "LRC" : "TXT"
                                    color: candRow.modelData.synced ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 8
                                    font.weight: Font.DemiBold
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: {
                                    var t = String(candRow.modelData.title || "")
                                    var a = String(candRow.modelData.artist || "")
                                    return a.length > 0 ? (a + " — " + t) : t
                                }
                                color: candRow.isActiveMatch ? Theme.accent : Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: candRow.isActiveMatch ? Font.DemiBold : Font.Normal
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                            }

                            Text {
                                readonly property string durStr: root.formatDuration(candRow.modelData.duration)
                                text: (durStr.length > 0 ? durStr + " · " : "") + String(candRow.modelData.source || "")
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                        }

                        MouseArea {
                            id: candMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                LyricsService.selectCandidate(candRow.modelData)
                                root.closePicker()
                            }
                        }
                    }
                }
            }
        }
    }
}
