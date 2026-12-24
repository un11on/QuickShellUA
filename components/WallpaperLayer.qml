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
// ============================================================================
Scope {
    id: layerRoot

    Variants {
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
            readonly property string targetUrl: targetPath !== "" ? ("file://" + targetPath) : ""

            readonly property int imgFillMode: {
                var m = String(Config.wallpaperFillMode || "fill").toLowerCase()
                if (m === "fit") return Image.PreserveAspectFit
                if (m === "stretch") return Image.Stretch
                if (m === "center") return Image.Pad
                return Image.PreserveAspectCrop
            }

            readonly property real styleIndex: {
                var s = String(Config.wallpaperTransitionStyle || "circle").toLowerCase()
                if (s === "wipe") return 1.0
                if (s === "fade") return 2.0
                if (s === "none") return 3.0
                return 0.0
            }

            readonly property int decodedW: Math.max(1, Math.round(wallWin.width * Screen.devicePixelRatio))
            readonly property int decodedH: Math.max(1, Math.round(wallWin.height * Screen.devicePixelRatio))

            property string displayedUrl: ""
            property string pendingUrl: ""
            property bool waitingForNew: false
            property bool transitioning: false
            property real progress: 1.0

            function _finishTransition() {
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
            }

            function _maybeStartTransition() {
                if (!wallWin.waitingForNew)
                    return
                if (newImg.status !== Image.Ready)
                    return
                if (oldImg.source != "" && oldImg.status === Image.Loading)
                    return
                wallWin.waitingForNew = false
                if (wallWin.styleIndex >= 3.0 || Config.wallpaperTransitionDuration <= 0 || oldImg.source == "") {
                    wallWin._finishTransition()
                    return
                }
                wallWin.progress = 0.0
                wallWin.transitioning = true
                transitionAnim.restart()
            }

            function _applyTargetUrl(url, allowTransition) {
                if (url === "") {
                    wallWin._finishTransition()
                    wallWin.displayedUrl = ""
                    newImg.source = ""
                    return
                }
                if (url === wallWin.displayedUrl && !wallWin.waitingForNew && !wallWin.transitioning)
                    return
                if (url === wallWin.pendingUrl)
                    return

                var noAnim = !allowTransition
                    || wallWin.displayedUrl === ""
                    || wallWin.styleIndex >= 3.0
                    || Config.wallpaperTransitionDuration <= 0

                if (noAnim) {
                    wallWin._finishTransition()
                    wallWin.displayedUrl = url
                    newImg.source = url
                    return
                }

                // Prepare smooth transition: keep current wallpaper in oldImg while newImg decodes
                transitionAnim.stop()
                wallWin.transitioning = false
                wallWin.progress = 0.0
                oldImg.source = wallWin.displayedUrl
                wallWin.pendingUrl = url
                wallWin.waitingForNew = true
                newImg.source = url
                wallWin._maybeStartTransition()
            }

            onTargetUrlChanged: _applyTargetUrl(targetUrl, true)

            Component.onCompleted: {
                if (wallWin.targetUrl !== "")
                    _applyTargetUrl(wallWin.targetUrl, false)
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

            // Old wallpaper buffer (populated ONLY during transition, then cleared to free VRAM)
            Image {
                id: oldImg
                anchors.fill: parent
                asynchronous: true
                cache: false
                smooth: true
                fillMode: wallWin.imgFillMode
                sourceSize: Qt.size(wallWin.decodedW, wallWin.decodedH)
                visible: (wallWin.waitingForNew || (wallWin.transitioning && transitionShader.status === ShaderEffect.Error)) && source != ""
                layer.enabled: wallWin.transitioning && transitionShader.status !== ShaderEffect.Error
                layer.smooth: true
                onStatusChanged: {
                    if (status === Image.Ready || status === Image.Error)
                        wallWin._maybeStartTransition()
                }
            }

            // Active / incoming static wallpaper (sole item visible in idle -> 0% GPU/CPU)
            Image {
                id: newImg
                anchors.fill: parent
                asynchronous: true
                cache: false
                smooth: true
                fillMode: wallWin.imgFillMode
                sourceSize: Qt.size(wallWin.decodedW, wallWin.decodedH)
                visible: !wallWin.waitingForNew && (!wallWin.transitioning || transitionShader.status === ShaderEffect.Error)
                opacity: (wallWin.transitioning && transitionShader.status === ShaderEffect.Error) ? wallWin.progress : 1.0
                layer.enabled: wallWin.transitioning && transitionShader.status !== ShaderEffect.Error
                layer.smooth: true
                onStatusChanged: {
                    if (status === Image.Ready)
                        wallWin._maybeStartTransition()
                    else if (status === Image.Error && wallWin.waitingForNew)
                        wallWin._finishTransition()
                }
            }

            // GPU Transition ShaderEffect (active ONLY while transitioning === true)
            ShaderEffect {
                id: transitionShader
                anchors.fill: parent
                visible: wallWin.transitioning && status !== ShaderEffect.Error

                property variant oldTex: oldImg
                property variant newTex: newImg
                property real uProgress: wallWin.progress
                property real uStyle: wallWin.styleIndex
                property real uAspect: wallWin.height > 0 ? (wallWin.width / wallWin.height) : 1.7778

                fragmentShader: Qt.resolvedUrl("../shaders/wallpaper_transition.frag.qsb")
            }
        }
    }
}
