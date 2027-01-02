import QtQuick
import Quickshell
import Quickshell.Wayland

// ============================================================================
// WallpaperLayer — нативний рендеринг шпалер на шарі `WlrLayer.Background`
// для кожного монітора з GPU-переходами (`shaders/wallpaper_transition.frag.qsb`).
//
// Повністю замінює зовнішній демон `hyprpaper` (~140 MB RAM):
//   • Завжди знаходиться суворо під десктопними віджетами (`WlrLayer.Bottom`)
//     і не перехоплює кліки (`mask: Region {}`, `WlrKeyboardFocus.None`).
//   • `ShaderEffect` і буфер `oldImg` активні ЛИШЕ під час переходу (~0.65 с),
//     після завершення стара текстура звільняється (`oldImg.source = ""`),
//     залишаючи 1 статичний `Image` і 0.0% CPU/GPU у простої.
//   • Watchdog-таймер (1400 мс) і коректна обробка швидких кліків / `Image.Error`
//     унеможливлюють зависання в `transitioning` або `waitingForNew`.
// ============================================================================
Scope {
    id: layerRoot

    function diagState() {
        var out = []
        for (var i = 0; i < screenVariants.instances.length; ++i) {
            var w = screenVariants.instances[i]
            if (!w) continue
            out.push({
                screen: w.screenName,
                targetPath: w.targetPath,
                targetUrl: w.targetUrl,
                displayedUrl: w.displayedUrl,
                pendingUrl: w.pendingUrl,
                waitingForNew: w.waitingForNew,
                transitioning: w.transitioning,
                progress: w.progress,
                newImgStatus: w.newImgStatus,
                oldImgStatus: w.oldImgStatus,
                shaderStatus: w.shaderStatus
            })
        }
        return out
    }

    Variants {
        id: screenVariants
        model: Config.nativeWallpaperEnabled ? Quickshell.screens : []

        PanelWindow {
            id: wallWin
            required property var modelData

            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.exclusionMode: ExclusionMode.Ignore
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            WlrLayershell.namespace: "quickshell-wallpaper"
            color: Theme.bgCrust

            // Never intercept pointer events (click-through to desktop / widgets)
            mask: Region {}

            readonly property string screenName: modelData && modelData.name ? String(modelData.name) : ""
            readonly property string targetPath: {
                var _rev = WallpaperService.wallpaperRevision
                var _cur = WallpaperService.currentPath
                var _map = WallpaperService.monitorPaths
                return WallpaperService.wallpaperForScreen(wallWin.screenName)
            }
            readonly property string targetUrl: targetPath !== "" ? WallpaperService.toImageUrl(targetPath) : ""

            // Always fill the screen cleanly (PreserveAspectCrop)
            readonly property int imgFillMode: Image.PreserveAspectCrop

            // Use screen geometry as fallback so initial decode before Wayland configure is never 1x1
            readonly property real effW: wallWin.width > 1 ? wallWin.width : (modelData && modelData.width > 0 ? modelData.width : 1920)
            readonly property real effH: wallWin.height > 1 ? wallWin.height : (modelData && modelData.height > 0 ? modelData.height : 1080)
            readonly property int decodedW: Math.max(1, Math.round(wallWin.effW * Screen.devicePixelRatio))
            readonly property int decodedH: Math.max(1, Math.round(wallWin.effH * Screen.devicePixelRatio))

            property string displayedUrl: ""
            property string pendingUrl: ""
            property bool waitingForNew: false
            property bool transitioning: false
            property real progress: 1.0
            property real revealOriginX: 0.5
            property real revealOriginY: 0.5

            property Item _fastReveal: null
            readonly property bool usingFastReveal: _fastReveal !== null

            readonly property int newImgStatus: newImg.status
            readonly property int oldImgStatus: oldImg.status
            readonly property int shaderStatus: transitionShader.status
            readonly property bool shaderOk: transitionShader.status !== ShaderEffect.Error

            function _tryLoadFastReveal() {
                if (wallWin._fastReveal !== null)
                    return
                try {
                    var obj = Qt.createQmlObject(
                        'import QtQuick\nimport QsuaFast 1.0\nFastWallpaperReveal { anchors.fill: parent }',
                        fastRevealHost,
                        "FastWallpaperRevealDynamic"
                    )
                    if (obj)
                        wallWin._fastReveal = obj
                } catch (e) {
                    wallWin._fastReveal = null
                }
            }

            function _finishTransition() {
                transitionWatchdog.stop()
                transitionAnim.stop()
                wallWin.transitioning = false
                wallWin.waitingForNew = false
                wallWin.progress = 1.0
                if (wallWin.pendingUrl !== "") {
                    wallWin.displayedUrl = wallWin.pendingUrl
                    wallWin.pendingUrl = ""
                }
                // Immediately release old texture from RAM/VRAM
                oldImg.source = ""
                Qt.callLater(gc)
            }

            function _maybeStartTransition() {
                if (!wallWin.waitingForNew)
                    return
                if (newImg.status !== Image.Ready)
                    return
                if (String(oldImg.source) !== "" && oldImg.status === Image.Loading)
                    return
                wallWin.waitingForNew = false
                if (Config.wallpaperTransitionDuration <= 0 || String(oldImg.source) === "") {
                    wallWin._finishTransition()
                    return
                }
                wallWin.progress = 0.0
                wallWin.transitioning = true
                transitionWatchdog.restart()
                transitionAnim.restart()
            }

            function _applyTargetUrl(url, allowTransition) {
                if (url === "") {
                    wallWin._finishTransition()
                    wallWin.displayedUrl = ""
                    newImg.source = ""
                    return
                }
                if (url === wallWin.displayedUrl && !wallWin.waitingForNew && !wallWin.transitioning && newImg.status === Image.Ready)
                    return
                if (url === wallWin.pendingUrl && (wallWin.waitingForNew || wallWin.transitioning))
                    return

                // If a transition was already in progress, commit whatever is ready as the current frame
                if (wallWin.transitioning || wallWin.waitingForNew) {
                    transitionAnim.stop()
                    wallWin.transitioning = false
                    wallWin.waitingForNew = false
                    if (wallWin.pendingUrl !== "" && newImg.status === Image.Ready) {
                        wallWin.displayedUrl = wallWin.pendingUrl
                    }
                    wallWin.pendingUrl = ""
                }

                var noAnim = !allowTransition
                    || !Theme.animEnabled
                    || wallWin.displayedUrl === ""
                    || Config.wallpaperTransitionDuration <= 0

                if (noAnim) {
                    wallWin._finishTransition()
                    wallWin.displayedUrl = url
                    newImg.source = url
                    return
                }

                // Prepare smooth transition: keep current wallpaper in oldImg while newImg decodes
                wallWin.progress = 0.0
                oldImg.source = wallWin.displayedUrl
                wallWin.pendingUrl = url
                wallWin.waitingForNew = true
                transitionWatchdog.restart()
                newImg.source = url
                wallWin._maybeStartTransition()
            }

            onTargetUrlChanged: _applyTargetUrl(targetUrl, true)

            Component.onCompleted: {
                wallWin._tryLoadFastReveal()
                if (wallWin.targetUrl !== "")
                    _applyTargetUrl(wallWin.targetUrl, false)
            }

            Component.onDestruction: {
                if (wallWin._fastReveal !== null) {
                    wallWin._fastReveal.destroy()
                    wallWin._fastReveal = null
                }
            }

            // Safety watchdog: never allow waitingForNew or transitioning to deadlock
            Timer {
                id: transitionWatchdog
                interval: Math.max(1300, Config.wallpaperTransitionDuration + 700)
                repeat: false
                onTriggered: {
                    if (wallWin.waitingForNew || wallWin.transitioning) {
                        console.warn("WallpaperLayer: transition watchdog triggered for", wallWin.screenName, wallWin.pendingUrl)
                        wallWin._finishTransition()
                    }
                }
            }

            NumberAnimation {
                id: transitionAnim
                target: wallWin
                property: "progress"
                from: 0.0
                to: 1.0
                duration: Math.max(120, Config.wallpaperTransitionDuration)
                easing.type: Easing.OutCubic
                onFinished: wallWin._finishTransition()
            }

            // Reactive zero-timer workspace parallax container (overscan scale 1.06)
            readonly property bool parallaxEnabled: !!(Config.settings && Config.settings.Wallpaper && Config.settings.Wallpaper.parallax !== false)
            readonly property real parallaxStrength: Number((Config.settings && Config.settings.Wallpaper && Config.settings.Wallpaper.parallaxStrength !== undefined) ? Config.settings.Wallpaper.parallaxStrength : 1.0)
            readonly property real parallaxNorm: {
                var ws = Math.max(1, Number((CompositorService.activeWorkspace && CompositorService.activeWorkspace.id !== undefined) ? CompositorService.activeWorkspace.id : (CompositorService.activeWorkspace || 1)))
                return Math.max(-1.0, Math.min(1.0, (((ws - 1) % 7) - 3) / 3.0))
            }
            readonly property real parallaxMaxPx: Math.round(wallWin.effW * 0.025 * Math.max(0.0, Math.min(1.5, parallaxStrength)))

            Item {
                id: parallaxContainer
                width: wallWin.width
                height: wallWin.height
                y: 0
                x: wallWin.parallaxEnabled ? (-wallWin.parallaxNorm * wallWin.parallaxMaxPx) : 0
                scale: wallWin.parallaxEnabled ? 1.06 : 1.0
                transformOrigin: Item.Center

                Behavior on x {
                    enabled: Theme.animEnabled
                    NumberAnimation { duration: Theme.animDurFor("panel", 450); easing.type: Theme.easingStandard }
                }
                Behavior on scale {
                    enabled: Theme.animEnabled
                    NumberAnimation { duration: Theme.animDurFor("panel", 320); easing.type: Theme.easingStandard }
                }

                // Active / incoming static wallpaper (stays visible beneath oldImg during FastWallpaperReveal
                // so its native QSGTextureProvider stays warm without any extra FBO / layer.enabled!)
                Image {
                    id: newImg
                    z: 0
                    anchors.fill: parent
                    asynchronous: true
                    cache: false
                    smooth: true
                    fillMode: wallWin.imgFillMode
                    sourceSize: Qt.size(wallWin.decodedW, wallWin.decodedH)
                    visible: String(source) !== "" && !(wallWin.transitioning && !wallWin.usingFastReveal && wallWin.shaderOk)
                    opacity: wallWin.usingFastReveal
                        ? 1.0
                        : (wallWin.waitingForNew
                            ? 0.0
                            : ((wallWin.transitioning && !wallWin.shaderOk) ? wallWin.progress : 1.0))
                    layer.enabled: wallWin.transitioning && !wallWin.usingFastReveal && wallWin.shaderOk
                    layer.smooth: true
                    onStatusChanged: {
                        if (status === Image.Ready) {
                            WallpaperService.reportLayerReady(wallWin.screenName, wallWin.targetPath)
                            wallWin._maybeStartTransition()
                        } else if (status === Image.Error) {
                            console.warn("WallpaperLayer: Image.Error for", wallWin.screenName, source)
                            WallpaperService.reportLayerError(wallWin.screenName, wallWin.targetPath)
                            if (wallWin.waitingForNew || wallWin.transitioning)
                                wallWin._finishTransition()
                            // Fall back to Obriy's bundled wallpaper if a saved path is missing/unreadable
                            var fallbackUrl = WallpaperService.defaultWallpaperPath !== ""
                                ? WallpaperService.toImageUrl(WallpaperService.defaultWallpaperPath)
                                : ""
                            if (fallbackUrl !== "" && String(source) !== fallbackUrl) {
                                wallWin.displayedUrl = fallbackUrl
                                newImg.source = fallbackUrl
                            }
                        }
                    }
                }

                // Old wallpaper buffer (populated ONLY during transition, then cleared to free VRAM)
                Image {
                    id: oldImg
                    z: 1
                    anchors.fill: parent
                    asynchronous: true
                    cache: false
                    smooth: true
                    fillMode: wallWin.imgFillMode
                    sourceSize: Qt.size(wallWin.decodedW, wallWin.decodedH)
                    visible: String(source) !== "" && (wallWin.waitingForNew
                        || (wallWin.transitioning && (wallWin.usingFastReveal || !wallWin.shaderOk)))
                    layer.enabled: wallWin.transitioning && !wallWin.usingFastReveal && wallWin.shaderOk
                    layer.smooth: true
                    onStatusChanged: {
                        if (status === Image.Ready || status === Image.Error)
                            wallWin._maybeStartTransition()
                    }
                }

                // Native C++ GPU Reveal (QSGClipNode + glowing wave ring, 0 FBO, 0% idle)
                Item {
                    id: fastRevealHost
                    z: 2
                    anchors.fill: parent
                    visible: wallWin.transitioning && wallWin.usingFastReveal
                }

                Binding { target: wallWin._fastReveal; property: "sourceItem"; value: newImg; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "fillMode"; value: Image.PreserveAspectCrop; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "active"; value: wallWin.transitioning && wallWin.usingFastReveal; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "progress"; value: wallWin.progress; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "mode"; value: "circle"; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "originX"; value: wallWin.revealOriginX; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "originY"; value: wallWin.revealOriginY; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "ringColor"; value: Theme.accent; when: wallWin._fastReveal !== null }
                Binding { target: wallWin._fastReveal; property: "ringWidth"; value: 3.0; when: wallWin._fastReveal !== null }

                // Fallback circular GPU Transition ShaderEffect (used only when QsuaFast is absent)
                ShaderEffect {
                    id: transitionShader
                    z: 3
                    anchors.fill: parent
                    visible: wallWin.transitioning && !wallWin.usingFastReveal && wallWin.shaderOk

                    property variant oldTex: (wallWin.transitioning && !wallWin.usingFastReveal) ? oldImg : null
                    property variant newTex: (wallWin.transitioning && !wallWin.usingFastReveal) ? newImg : null
                    property real uProgress: wallWin.progress
                    property real uStyle: 0.0
                    property real uAspect: wallWin.height > 0 ? (wallWin.width / wallWin.height) : 1.7778

                    fragmentShader: Qt.resolvedUrl("../shaders/wallpaper_transition.frag.qsb")
                }
            }

            // Winter atmosphere on wallpaper (3-layer snowfall / bokeh & sparkles / winter mood):
            // Lives on WlrLayer.Background (strictly UNDER all app windows).
            // Pauses on fullscreen or wallpaper transition; zero timers when disabled or mood-only.
            readonly property bool _fullscreenPaused: EffectGovernor.fullscreenActive || CompositorService.fullscreen

            WinterBackdropEffect {
                anchors.fill: parent
                z: 5
                active: Theme.winterWallpaperActive && !wallWin._fullscreenPaused && !wallWin.transitioning
                showTopGarland: false
                allowAurora: false
                allowBokeh: true
                allowMood: true
                allowStars: false
            }
        }
    }
}
