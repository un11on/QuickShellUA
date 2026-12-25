import QtQuick
import ".."

// ============================================================================
// SettingsSearchAnchor — легкий, layout-безпечний якір для глибокої навігації
// (deep-link) по налаштуваннях ControlCenter.
//
// Працює всередині будь-якої картки (Rectangle, InfoCard, ColumnLayout, Column):
// сам якір має visible: false і 0×0 розмір, тому не впливає на layout/spacing.
// При збігу SurfaceRouter.pendingSettingId:
//   1. Знаходить батьківський Flickable і плавно прокручує картку в кадр.
//   2. Накладає м'яку акцентну підсвітку (~1.2 с) поверх targetItem.
//   3. Скидає pendingSettingId у SurfaceRouter.
// ============================================================================
Item {
    id: anchorRoot

    // Один або кілька settingId через кому
    property string settingId: ""
    // Цільовий елемент (за замовчуванням батьківська картка)
    property Item targetItem: null
    // Опційний Flickable (якщо null — знаходиться автоматично)
    property Flickable scrollView: null

    visible: false
    width: 0
    height: 0

    property bool _highlighting: false
    property string _matchedId: ""
    property int _lastHandledSeq: -1

    readonly property Item _resolvedTarget: {
        if (anchorRoot.targetItem)
            return anchorRoot.targetItem
        var p = anchorRoot.parent
        var cur = p
        for (var depth = 0; depth < 4 && cur; ++depth) {
            if (cur.radius !== undefined && Number(cur.width) > 120 && Number(cur.height) > 28)
                return cur
            cur = cur.parent
        }
        return p
    }

    function _matches(candidate) {
        var id = String(candidate || "").trim()
        if (id === "" || anchorRoot.settingId === "")
            return false
        if (anchorRoot.settingId === id)
            return true
        var parts = anchorRoot.settingId.split(",")
        for (var i = 0; i < parts.length; ++i) {
            if (parts[i].trim() === id)
                return true
        }
        return false
    }

    function _findFlickable() {
        if (anchorRoot.scrollView)
            return anchorRoot.scrollView
        var cur = anchorRoot._resolvedTarget ? anchorRoot._resolvedTarget.parent : anchorRoot.parent
        var guard = 0
        while (cur && guard < 24) {
            if (cur.contentY !== undefined && cur.contentHeight !== undefined
                    && cur.contentItem !== undefined && typeof cur.flick === "function")
                return cur
            cur = cur.parent
            guard++
        }
        return null
    }

    function _scrollIntoView() {
        var flick = anchorRoot._findFlickable()
        var target = anchorRoot._resolvedTarget
        if (!flick || !target || !flick.contentItem)
            return
        var pt = target.mapToItem(flick.contentItem, 0, 0)
        var maxY = Math.max(0, flick.contentHeight - flick.height)
        var desired = Math.max(0, Math.min(maxY, pt.y - 24))
        scrollAnim.stop()
        scrollAnim.target = flick
        scrollAnim.from = flick.contentY
        scrollAnim.to = desired
        scrollAnim.start()
    }

    function _tryActivate() {
        var pending = SurfaceRouter.pendingSettingId
        if (!anchorRoot._matches(pending))
            return
        if (anchorRoot._lastHandledSeq === SurfaceRouter.pendingSettingSeq && anchorRoot._highlighting)
            return

        anchorRoot._matchedId = pending
        anchorRoot._lastHandledSeq = SurfaceRouter.pendingSettingSeq
        anchorRoot._highlighting = true
        pulseAnim.stop()
        anchorRoot._scrollIntoView()
        pulseAnim.start()
    }

    Rectangle {
        id: pulseOverlay
        parent: anchorRoot._highlighting ? anchorRoot._resolvedTarget : anchorRoot
        visible: anchorRoot._highlighting && parent !== null && parent !== anchorRoot
        z: 95
        x: 0
        y: 0
        width: parent ? parent.width : 0
        height: parent ? parent.height : 0
        radius: (parent && parent.radius !== undefined) ? Number(parent.radius) : Theme.radiusMd
        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
        border.width: 2
        border.color: Theme.accent
        opacity: 0
    }

    Timer {
        id: settleTimer
        interval: 75
        repeat: false
        onTriggered: anchorRoot._tryActivate()
    }

    Component.onCompleted: {
        if (anchorRoot._matches(SurfaceRouter.pendingSettingId))
            settleTimer.restart()
    }

    Connections {
        target: SurfaceRouter
        function onPendingSettingIdChanged() {
            if (anchorRoot._matches(SurfaceRouter.pendingSettingId))
                settleTimer.restart()
        }
        function onSettingJumpRequested(settingId, subTab, seq) {
            if (anchorRoot._matches(settingId))
                settleTimer.restart()
        }
    }

    NumberAnimation {
        id: scrollAnim
        property: "contentY"
        duration: Theme.animEnabled ? 220 : 0
        easing.type: Easing.OutCubic
    }

    SequentialAnimation {
        id: pulseAnim
        NumberAnimation { target: pulseOverlay; property: "opacity"; from: 0.0; to: 1.0; duration: 180; easing.type: Easing.OutCubic }
        NumberAnimation { target: pulseOverlay; property: "opacity"; from: 1.0; to: 0.35; duration: 240; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pulseOverlay; property: "opacity"; from: 0.35; to: 0.95; duration: 220; easing.type: Easing.InOutQuad }
        PauseAnimation { duration: 160 }
        NumberAnimation { target: pulseOverlay; property: "opacity"; from: 0.95; to: 0.0; duration: 400; easing.type: Easing.InCubic }
        onStopped: {
            anchorRoot._highlighting = false
            pulseOverlay.opacity = 0
            if (anchorRoot._matchedId !== "") {
                SurfaceRouter.clearPendingSetting(anchorRoot._matchedId)
                anchorRoot._matchedId = ""
            }
        }
    }
}
