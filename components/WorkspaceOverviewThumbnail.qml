import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "."

// ============================================================================
// WorkspaceOverviewThumbnail — реальне прев'ю вікна через Wayland Screencopy.
//
// captureSource = HyprlandToplevel.wayland (Toplevel із ToplevelManager).
// Hyprland 0.57 підтримує hyprland-toplevel-export-v1, тому захоплюються
// навіть вікна на неактивних столах.
//
// Економія ресурсів:
//   • статичний кадр — captureFrame() при появі;
//   • рідкісне оновлення статичного кадру (2.2 с активний / 4.5 с неактивний стіл);
//   • живий потік (live) — лише коли курсор наведено на конкретне прев'ю.
// ============================================================================

Item {
    id: root

    required property var toplevel               // HyprlandToplevel
    required property string workspaceName
    required property bool workspaceFocused
    required property bool overviewVisible
    required property bool dragMode
    required property bool isDragSource
    required property real cellWidth
    required property real cellHeight

    signal activated()
    signal dragStarted()
    signal dragMoved(real sceneX, real sceneY)
    signal dragFinished(real sceneX, real sceneY)
    signal dragCanceled()

    width: Math.max(1, root.cellWidth)
    height: Math.max(1, root.cellHeight)

    property bool hovered: false
    property bool dragging: false
    property point pressPos: Qt.point(0, 0)

    readonly property string address: root.toplevel
        ? String(root.toplevel.address || "") : ""
    readonly property var captureSource: (CompositorService.hasCapability("windowThumbnails")
        && root.toplevel && root.toplevel.wayland)
        ? root.toplevel.wayland : null
    readonly property string title: root.toplevel
        ? String(root.toplevel.title || "") : ""
    readonly property string appId: {
        if (!root.toplevel)
            return ""
        if (root.toplevel.wayland && root.toplevel.wayland.appId)
            return String(root.toplevel.wayland.appId)
        if (root.toplevel.lastIpcObject && root.toplevel.lastIpcObject.class)
            return String(root.toplevel.lastIpcObject["class"])
        return ""
    }

    readonly property string appLabel: {
        var n = root.appId
        if (n === "")
            return I18n.t("workspaceoverview.window")
        var base = n.split(".").pop()
        return base.length > 0 ? base.charAt(0).toUpperCase() + base.slice(1) : n
    }

    readonly property string iconSource: {
        var id = root.appId
        if (id === "")
            return ""
        var entry = null
        try {
            entry = DesktopEntries.heuristicLookup(id)
        } catch (e) {
            entry = null
        }
        if (!entry || !entry.icon)
            return ""
        var path = ""
        try {
            path = Quickshell.iconPath(String(entry.icon), true)
        } catch (e2) {
            path = ""
        }
        return path || ""
    }

    // Реальний aspect ratio вікна (не розтягуємо кадр).
    readonly property real aspect: {
        if (captureView.sourceSize && captureView.sourceSize.width > 0
                && captureView.sourceSize.height > 0)
            return captureView.sourceSize.width / captureView.sourceSize.height
        var ipc = root.toplevel ? root.toplevel.lastIpcObject : null
        if (ipc && ipc.size && ipc.size.length >= 2
                && ipc.size[0] > 0 && ipc.size[1] > 0)
            return ipc.size[0] / ipc.size[1]
        return 16.0 / 10.0
    }

    readonly property real frameW: {
        var a = Math.max(0.35, Math.min(4.0, root.aspect))
        var w = Math.min(root.width, root.height * a)
        return Math.max(1, w)
    }
    readonly property real frameH: Math.max(1, root.frameW
        / Math.max(0.35, Math.min(4.0, root.aspect)))

    readonly property bool liveNow: root.overviewVisible && root.hovered && !root.dragMode
    // «Праймінг»: поки першого кадру немає, вмикаємо live-потік. Це єдиний
    // надійний спосіб дочекатися готовності recording context без серії
    // попереджень "no recording context is ready" від captureFrame().
    readonly property bool priming: root.overviewVisible && root.captureSource !== null
        && !captureView.hasContent

    // ---------- Кадр ----------
    Rectangle {
        id: frame
        anchors.centerIn: parent
        width: root.frameW
        height: root.frameH
        radius: Math.max(3, Math.min(8, Math.min(root.frameW, root.frameH) * 0.07))
        clip: true
        color: Theme.bgCrust
        border.width: root.isDragSource ? 2 : 1
        border.color: root.isDragSource
            ? Theme.accent
            : (root.hovered ? Theme.accent : Theme.glassBorder)
        opacity: root.isDragSource ? 0.55 : 1.0

        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        // Реальний вміст вікна.
        ScreencopyView {
            id: captureView
            anchors.fill: parent
            captureSource: root.captureSource ? root.captureSource : null
            live: root.visible && (root.liveNow || root.priming)
            visible: captureSource !== null
            paintCursor: false
        }

        // Плейсхолдер, поки перший кадр ще не прийшов (не «помилка», а
        // короткий стан завантаження / ще не готовий Wayland-дескриптор).
        Rectangle {
            anchors.fill: parent
            color: Theme.bgMantle
            opacity: captureView.hasContent ? 0.0 : 1.0
            visible: opacity > 0.01

            Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g,
                                   Theme.accent.b, 0.10)
                }
                GradientStop {
                    position: 0.55
                    color: Qt.rgba(Theme.glassCard.r, Theme.glassCard.g,
                                   Theme.glassCard.b, 0.55)
                }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g,
                                   Theme.accentSecondary.b, 0.07)
                }
            }

            Column {
                anchors.centerIn: parent
                spacing: 5
                width: parent.width * 0.82

                Image {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: root.iconSource !== ""
                    source: root.iconSource
                    sourceSize.width: Math.round(Math.min(34, root.frameH * 0.32))
                    sourceSize.height: Math.round(Math.min(34, root.frameH * 0.32))
                    width: Math.min(34, root.frameH * 0.32)
                    height: width
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    opacity: 0.85
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: root.iconSource === ""
                    text: "\uf2d0"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: Math.round(Math.max(15,
                        Math.min(30, root.frameH * 0.30)))
                }

                Text {
                    width: parent.width
                    text: root.appLabel
                    color: Theme.textMuted
                    font.pixelSize: Math.round(Math.max(7,
                        Math.min(10, root.frameH * 0.11)))
                    font.family: Theme.fontMono
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                }
            }
        }

        // Затемнення/градієнт під заголовком, щоб текст читався на будь-якому кадрі.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.min(parent.height * 0.52,
                Math.max(20, parent.height * 0.34))
            visible: captureView.hasContent && root.frameH >= 34
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(Theme.bgCrust.r, Theme.bgCrust.g,
                                   Theme.bgCrust.b, 0.88)
                }
            }
        }

        // Іконка застосунку (маленький бейдж).
        Rectangle {
            visible: root.iconSource !== "" && captureView.hasContent
                && root.frameH >= 34
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.leftMargin: 5
            anchors.topMargin: 5
            width: 18
            height: 18
            radius: 5
            color: Qt.rgba(Theme.bgCrust.r, Theme.bgCrust.g,
                           Theme.bgCrust.b, 0.62)
            border.width: 1
            border.color: Qt.rgba(Theme.text.r, Theme.text.g,
                                  Theme.text.b, 0.18)

            Image {
                anchors.centerIn: parent
                width: 12
                height: 12
                source: root.iconSource
                sourceSize.width: 24
                sourceSize.height: 24
                fillMode: Image.PreserveAspectFit
                smooth: true
            }
        }

        // Живий індикатор на hover.
        Rectangle {
            visible: root.liveNow && captureView.hasContent && root.frameH >= 30
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: 5
            anchors.topMargin: 5
            width: 6
            height: 6
            radius: 3
            color: Theme.accentGreen
            border.width: 1
            border.color: Qt.rgba(Theme.bgCrust.r, Theme.bgCrust.g,
                                  Theme.bgCrust.b, 0.5)

            SequentialAnimation on opacity {
                running: root.liveNow && captureView.hasContent
                loops: Animation.Infinite
                NumberAnimation { to: 0.35; duration: 900; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 900; easing.type: Easing.InOutSine }
            }
        }

        // Заголовок вікна.
        Text {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 6
            anchors.rightMargin: 6
            anchors.bottomMargin: Math.max(3, Math.min(6, root.frameH * 0.035))
            text: root.title !== "" ? root.title : root.appLabel
            color: Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: Math.round(Math.max(6,
                Math.min(10, root.frameH * 0.105)))
            font.bold: true
            elide: Text.ElideRight
            maximumLineCount: 1
            visible: captureView.hasContent && root.frameH >= 34
        }
    }

    // ---------- Таймери захоплення ----------

    // Оновлення статичного кадру. Активний стіл — частіше, неактивний — рідше.
    Timer {
        id: refreshTimer
        interval: root.workspaceFocused ? 2200 : 4500
        repeat: true
        running: root.overviewVisible && !captureView.live
            && root.captureSource !== null && captureView.hasContent
        onTriggered: captureView.captureFrame()
    }

    onHoveredChanged: {
        if (!root.hovered && root.overviewVisible && root.captureSource
                && captureView.hasContent) {
            // Після вимкнення live залишаємо актуальний статичний кадр.
            Qt.callLater(function() {
                if (!captureView.live && captureView.hasContent)
                    captureView.captureFrame()
            })
        }
    }

    // Координати сцени для подій MouseArea. У Qt 6 QQuickMouseEvent має лише
    // локальні x/y (без scenePosition), тому переводимо їх у координати
    // кореня вікна — тим самим, у яких працює _workspaceAt() в Overview.
    function _scenePoint(mouseEvent) {
        if (!mouseEvent)
            return null
        var p = mouse.mapToItem(null, mouseEvent.x, mouseEvent.y)
        if (!p || isNaN(p.x) || isNaN(p.y))
            return null
        return Qt.point(p.x, p.y)
    }

    // ---------- Взаємодія ----------
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton
        enabled: !root.dragMode || root.isDragSource
        // Не віддаємо жест Flickable: перетягування вікна має пріоритет.
        preventStealing: true

        onEntered: root.hovered = true
        onExited: {
            root.hovered = false
            if (!root.dragging)
                root.pressPos = Qt.point(0, 0)
        }

        onPressed: function(ev) {
            if (ev.button !== Qt.LeftButton)
                return
            root.pressPos = Qt.point(ev.x, ev.y)
            root.dragging = false
        }

        onPositionChanged: function(ev) {
            if (!mouse.pressed)
                return
            var dx = Math.abs(ev.x - root.pressPos.x)
            var dy = Math.abs(ev.y - root.pressPos.y)
            if (!root.dragging && !root.dragMode && (dx > 9 || dy > 9)) {
                root.dragging = true
                root.dragStarted()
            }
            if (root.dragging || (root.dragMode && root.isDragSource)) {
                var sp = root._scenePoint(ev)
                if (sp)
                    root.dragMoved(sp.x, sp.y)
            }
        }

        onReleased: function(ev) {
            var wasDragging = root.dragging
                || (root.dragMode && root.isDragSource)
            var sp = root._scenePoint(ev)
            root.dragging = false
            root.pressPos = Qt.point(0, 0)
            if (wasDragging) {
                if (sp)
                    root.dragFinished(sp.x, sp.y)
                else
                    root.dragCanceled()
            } else if (ev.button === Qt.LeftButton && !root.dragMode) {
                root.activated()
            }
        }

        onCanceled: {
            root.dragging = false
            root.pressPos = Qt.point(0, 0)
            if (root.dragMode && root.isDragSource)
                root.dragCanceled()
        }
    }
}
