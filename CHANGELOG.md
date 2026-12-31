# Changelog

All notable changes to QuickShellUA are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [3.0.0] - 2026-12-31

### Added

- **Multi-Compositor Architecture (`CompositorService` + `native/compositor`)** — compositor-agnostic
  Wayland abstraction backed by a new zero-extra-dependency Rust crate (`native/compositor`) with
  native backends for **Hyprland (`0.45–0.56` Classic & `0.57+` Lua)**, **Sway (binary i3-IPC over
  `$SWAYSOCK`)**, **Niri (line-delimited JSON IPC + `EventStream` over `$NIRI_SOCKET`)**, and a
  safe `GenericBackend` fallback, complete with one-shot startup autodetect (`QSUA_COMPOSITOR`
  override + `3 × 300 ms` retry), live daemon event streaming (`comp::run_embedded_service`),
  `comp.*` RPC (`comp.snapshot`, `comp.capabilities`, `comp.action`, `comp.raw`), CLI
  `qsua comp <focused-output|snapshot|capabilities>`, and fixture-backed unit tests for all 3
  backends.
- **Adapter Isolation (`FocusGrabAdapter` & `CompositorShortcuts`)** — isolated all direct
  `import Quickshell.Hyprland` usages into strictly 3 QML adapters (`CompositorService.qml`,
  `FocusGrabAdapter.qml`, `CompositorShortcuts.qml`) with a z-order-safe click-outside overlay on
  non-Hyprland compositors, migrated all consumer QML modules onto semantic `CompositorService`
  APIs, kept `HyprService.qml` as a thin compatibility shim, and eliminated direct `hyprctl` calls
  from QML.
- **Dynamic UI Capability Gating** — runtime capability flags adapt UI cleanly per compositor:
  `AppDock` Smart Dodge geometry fallback (`windowGeometry`), `WorkspaceOverview` clean tiles when
  screencopy thumbnails are unavailable (`windowThumbnails`), read-only `MonitorsPage` banner
  (`monitorApply`), and automatic gating for GPU cursor zoom (`cursorZoom`), Hyprland animation
  sync (`animSync`), special workspaces (`specialWorkspaces`), and screencast indicators
  (`screencastEvent`).
- **Multi-Compositor Scripts, Diagnostics & Docs** — extended `scripts/parse_keybinds.py` (with
  unit tests) to parse `~/.config/niri/config.kdl` (`binds { ... }`) and `~/.config/sway/config`
  (`set $var`, `include`, `bindsym`), switched `scripts/screen_record.sh` to
  `qsua comp focused-output`, expanded `WallpaperPage` keybind checks across all 4 compositor
  config formats, upgraded `qsua doctor` to report the active compositor backend, version, and
  capabilities, and added ready-to-use keybind configs in `docs/niri.kdl` and `docs/sway.conf`
  (including NixOS `quickshellua-ctl` instructions).

## [2.10.0] - 2026-12-30

### Added

- **Radial Cursor Pie Menu (`RadialPieMenu`)** — lazy-loaded (`IdleLazyLoader`) cursor-centered
  radial menu with configurable sectors (Apps, Screen Record, Screenshot by default), dead-zone
  detection, and IPC target `pie`.
- **Reliable Screen Recording (`ScreenRecordService` + `scripts/screen_record.sh` + Settings Card)** —
  fail-fast Wayland screen recorder (`gpu-screen-recorder` → `wf-recorder` with PipeWire monitor
  audio, optional mic, region/screen mode, clean `SIGINT` MP4 finalization, and Smart Capsule
  timer/toast) plus a dedicated **Screen Recording** card in `AboutPage` with custom output folder
  picker (normalized out of `.qsua-profile` exports).
- **Offline Dev/Sec Toolbox (`DevToolbox`) & Interactive Hotkey Cheatsheet (`HotkeyCheatsheet`, `Super+F1`)** —
  local Base64/URL/JWT/JSON/Hash/UUID/Regex utilities inside the `Super+S` QR tab and a searchable
  `Super+F1` keybinds cheatsheet parsing `hyprland.lua` / `hyprland.conf` via `scripts/parse_keybinds.py`.
- **Native 4-Harmony Wallpaper Palette Engine & 5-Region Auto-Contrast (`qsua palette` & `qsua wallpaper-luma`)** —
  single-pass OKLab/OKLCH palette extractor (`calm`, `vibrant`, `monochrome`, `contrast`) with
  optional Kitty/GTK include-file sync and adaptive WCAG contrast for translucent `TopBar` and `AppDock`.
- **Interactive Desktop Icons (`DesktopIconsLayer` + `qsua desktop`) with Full Drag-and-Drop** —
  event-driven (`inotify`, `0.0%` idle CPU) desktop grid with Freedesktop Trash, Wayland URI
  clipboard copy/cut/paste, folder/file templates, right-click menu, external Drag-and-Drop from
  file managers and `CommandPalette`, and internal Drag-and-Drop of single/multi-selected icons
  directly into desktop folders (`Ctrl` = copy, collision suffixing, self-nesting guard).
- **Winter Atmosphere Overhaul & Static `TopBar` Winter Decor** — removed cartoonish icicles and
  snow caps, added static `0%` CPU **Frost Glass**, **Winter Mood** (3 presets), 3-layer C++
  `FastParticles` snowfall + winter bokeh & diamond sparkles (`WallpaperLayer` & `LockScreen` only),
  minimalist micro-LED garland, opt-in single-instance **Festive Decor** (glass baubles + snowman,
  gifts & candy canes), and static **Panel Decor** (`WinterBarDecor`) across `solid`, `islands`,
  and all 4 bar orientations (`top`, `bottom`, `left`, `right`).
- **Declarative / Immutable Path Separation (`Paths.qml` + `native/qsua/src/paths.rs`) & Nix Flake** —
  clean separation of read-only `shellDir` from XDG `configDir`/`stateDir`/`dataDir`/`cacheDir`
  with one-time safe migration, `qsua doctor` layout reporting, immutable self-update/QsuaFast/Whisper
  gating, plus `flake.nix` (`qsua`, `qsua-fast`, `quickshellua`, `quickshellua-ctl`), Home Manager
  module (`nix/hm-module.nix`), optional NixOS hardware/D-Bus module (`nix/nixos-module.nix`), and
  a dedicated `nix` build job in GitHub Actions CI.

### Fixed

- **ControlCenter Header Reset Button Clipping** — fixed `SettingsPageHeader.qml` button sizing
  inside `RowLayout` (`Layout.preferredWidth` / `Layout.minimumWidth`) so the **Reset** action
  never clips on the right edge.

## [2.9.0] - 2026-12-30

### Added

- **Automatic Hyprland Mode Detection (`lua` 0.57+ vs `classic` 0.45–0.56)** — one-shot detection of
  `configMode` (`lua` / `classic`) and `hyprVersion` in `hypr-ipc`/`hypr-d` and `HyprService`;
  dual-mode `HyprService.keyword()` & `dispatch()`, `apply_monitors()` (`hl.monitor` vs `[[BATCH]]
  keyword monitor`), `anim.rs` (`quickshellua-animations.lua` vs `.conf` + `[[BATCH]] keyword`),
  dynamic `hyprland.lua`/`hyprland.conf` lookup in `WallpaperPage`, and full unit test coverage for
  both branches.
- **Hardware & System Capability Flags (Desktop / PulseAudio / `iwd`)** — added `hasPowerProfiles`,
  `hasBacklight`, and `hasBluetooth` in `ctrl-d`/`CtrlService` (checking `/sys/firmware/acpi/platform_profile`
  writability before writes), guarded `EcoModeService` and `DashboardMenu` brightness slider when
  absent, added one-shot `nmcli` detection in `VpnService` for `iwd`/`systemd-networkd` systems, and
  detected `audioBackend` (`pipewire` / `pulseaudio` / `none`) in `media-d` to hide PipeWire-only
  EQ/Voice Check UI on pure PulseAudio.
- **Cross-Distro Improvements (Fedora Atomic, openSUSE Tumbleweed, Void Linux, NixOS)** — added
  `rpm-ostree` detection and optional `QsuaFast` build deps (`qt6-qtdeclarative-devel`, `cmake`) in
  `dnf.sh`, updated Tumbleweed guidance in `zypper.sh`, and added `xbps-install -Mun` (Void) + clean
  NixOS skip in `scripts/check_sys_updates.sh`.

### Fixed

- **Compact Vertical Bar (`left` / `right`) & Unified 4-Edge Popup Anchoring** — fixed vertical bar
  thickness (`44–54 px`), adapted all 15 bar modules + `Workspaces.qml` for vertical layout without
  touching horizontal `top`/`bottom`, replaced dynamic `GridLayout` column flips and conflicting
  `QQuickAnchors` that collapsed horizontal zones after orientation switching, and unified native
  Wayland `PopupAnchor` (`edges`/`gravity`/`adjustment` + `10 px` gap + clamping) across all 8 bar
  popups, tray menus, `SidePanel`, `ControlCenter`, `UpdatesPopup`, `NotificationPopup`, and `AppDock`.
- **Cold-Boot Settings Persistence & Launcher Resilience** — added `_initialLoadComplete` write lock,
  queued early `setProp()` calls, `atomicWrites: true` (`QSaveFile`), and automatic `.last-good.bak`
  recovery in `Config.qml` and `WidgetStorage.qml`; added cold-start wallpaper re-sync in
  `WallpaperService.qml`; fixed `qsua daemon` spawning `current_exe()` with Linux `" (deleted)"`
  suffix after in-place binary updates (preventing empty `CommandPalette` app lists).

## [2.8.1] - 2026-12-30

### Fixed

- **Reliable Smart Dodge for Bottom AppDock** — synchronized per-monitor `activeWorkspace` and
  `specialWorkspace` updates in `HyprService`, reworked `DockService.shouldDodgeForScreen` to
  immediately dodge any tiled window, fullscreen window, or dock-intersecting floating window on
  the active monitor (with `0.0%` idle CPU), cleared stuck hover states in `AppDock` when
  switching into apps, and exposed `shouldDodge`/`revealed`/`activeWsClients` in `dock status` IPC.
- **Hardware EGL by Default in Installer** — dropped the forced `50_mesa.json` EGL vendor override
  from `install.sh` (preventing accidental 20-thread `llvmpipe` software rendering fallback on
  hybrid/NVIDIA setups) and added unified-repo support (`QSUA_IGNORE_BUNDLED_BIN`) for installer
  tests when a local `bin/qsua` exists in the working tree.

## [2.8.0] - 2026-12-30

### Added

- **Native Bottom AppDock & Dedicated Dock Settings Page** — floating/attached Wayland bottom
  dock (`AppDock`, `DockService`) with `IdleLazyLoader` lifecycle (`0.0%` CPU / `0` RAM when
  disabled), auto-hide/dodge visibility modes, parabolic hover magnification, running/pinned app
  indicators, context menu (new window, pin/unpin, send to scratchpad, close), dedicated
  `DockPage` in Settings, `dock` IPC commands, full `uk`/`en` translations, and portable
  `.qsua-profile` dock export/import.
- **Refined First-Run Onboarding** — aligned and updated `FirstRunOnboarding` wizard flow and
  layout polish.

### Fixed

- **Audit Stability & Runtime Fixes** — eliminated startup `TypeError` in `WallpaperService`
  (`_detectAvif`), merged duplicate `Updates` schema blocks in `Config.defaults` so update
  metadata persists cleanly, fixed 0-argument signal handlers in `AudioStreamRow` and
  `MediaPlayerPage` (`SwitchRow`), connected `LockScreen` media controls to `MediaService`
  (`artUrl`, `title`, `artist`, `playPause`), added `CtrlService.setPowerProfile` for
  `EcoModeService`, implemented `HyprService.keyword` over Hyprland 0.57+ Lua `eval` plus
  `Hyprland.rawEvent` `configreloaded` sync, and fixed `DaemonService.ready` hook in `shell.qml`.
- **IPC, Enum, Animation & Hygiene Polish** — fixed `theme` IPC keys (`Theme.activeTheme`,
  `Theme.gradientDirection`, `Theme.gradientApplySurf`, `Panel.blur`), updated `WifiMenu`
  `WifiSecurityType` enum mapping (`Sae`, `Wpa3SuiteB192`, `Wpa2Psk`, `WpaPsk`, `Owe`, `StaticWep`,
  `DynamicWep`), fixed missing `Theme`/`Config`/`HyprService` bindings (`BarNotifications`,
  `LanguagePage`, `WinterAtmosphereTab`, `BarVisualizer`, `WallpaperLayer`, `WidgetInstance`),
  gated `Animation.Infinite` loops on `visible`, resolved 9 `QQuickItem` property overrides,
  hardened `scripts/profile_io.py` leak patterns, and removed 5 unused legacy QML files.

## [2.7.0] - 2026-12-29

### Added

- **Per-App Volume Mixer, Voice Check & Native PipeWire Equalizer** — per-application stream
  volume/mute/sink routing in `AudioControlPopup`, on-demand 20 Hz microphone peak meter,
  2.8s Voice Check loop, RNNoise/builtin noise suppression, and zero-EasyEffects PipeWire
  `filter-chain` equalizer (`Flat`, `Bass Boost`, `Voice`, `Night`) with strict physical target
  sink routing (`target_physical_sink`) and `0.0%` idle overhead at `Flat`.
- **Event-Driven Bluetooth Peripheral Battery & Music Auto-Pause** — `org.bluez.Battery1` +
  `UPower` peripheral battery tracking (`headphones`, `headset`, `mouse`, `keyboard`,
  `gaming-input`) in `BluetoothMenu`/`TopBar` with one-shot `< 15%` low-battery alerts, plus
  MPRIS auto-pause on headphone disconnect and session lock (`login1.Session.Lock` / `LockScreen`)
  with a 1.5s manual-switch suppression window.
- **Native DDC/CI External Monitor Brightness & Eco Mode Auto-Trigger** — pure Rust `/dev/i2c-*`
  DDC/CI controller (`I2C_SLAVE 0x37`, VCP `0x10`, DRM connector mapping excluding `eDP-*`,
  coalescing writer, `qsua doctor` `i2c` check) integrated into unified + per-monitor sliders,
  and non-destructive Eco Mode auto-trigger (`<= 20%` battery).
- **Shot Studio OCR, Pixel Ruler, Redact/Pixelate & Clipboard Image Drag-and-Drop** — offline
  Tesseract OCR, interactive pixel ruler, irreversible RGBA pixelation in `shot-ctl`, and
  native Wayland image drag-and-drop from `ClipboardManager`.
- **Scratchpad Dock, Workspace Profiles & Command Palette Power Prefixes** — `Scratchpad` LEGO
  bar module (`Кишеня`), 3 customizable Workspace Profiles in `Super+Tab` + dedicated Settings
  tab, and on-demand `proc`/`kill`, `ssh`, `docker`, `svc` prefixes in `CommandPalette`.
- **VPN Switcher, Safe Mode Fault Isolation & Update Monitor (`Quiet Window`)** — WireGuard /
  OpenVPN / Tailscale controls (`VpnService`, `BarVpn`), `SafeModuleHost` error isolation with
  3-crash/30s crash-loop guard, and rootless cross-distro system update monitor in `Smart Capsule`
  with event-driven Quiet Window deferral.
- **Keystroke Visualizer, FastMagnifier, FastQrCode & Local Whisper Dictation** — on-demand
  evdev keystroke overlay, Hyprland GPU zoom + HiDPI pixel loupe, native C++ `FastQrCode` +
  Wi-Fi QR sharing, compact `Super+S` notes with `whisper-cli` dictation + rootless one-click
  installer (`scripts/install_whisper.sh`), MPRIS Cross-Player Switcher, and `DisplayScaleService`.
- **Human-Friendly `qsua` CLI, Shell Completions & `aarch64` Releases** — new `qsua` subcommands
  (`ipc`, `theme`, `notify`, `activity`, `profile`, `completions` for `bash`/`zsh`/`fish`),
  built-in self-update/rollback in `About`, `.qsua-profile` export/import without secrets,
  3-step First-Run Onboarding, and prebuilt `qsua-linux-aarch64` (`glibc 2.31`) release binaries.

## [2.6.0] - 2026-12-29

### Added

- **Optional `QsuaFast` C++ Qt6 Scene Graph Plugin** — zero-overhead native Qt6 Scene Graph
  components (`FastSpectrum`, `FastParticles`, `FastSparkline`, `FastWallpaperReveal`) with
  automatic graceful QML fallback, `scripts/build_qsuafast.sh`, and Qt6 ABI verification in
  `qsua doctor`.
- **Cross-Distro Installer Architecture** — modular package manager adapters
  (`scripts/lib/pm/{pacman,dnf,apt,zypper}.sh`), resilient `curl` retries with speed limits,
  background `sudo -v` keepalive, cross-init detection (`systemd`/`openrc`/`dinit`/`runit`),
  XDG `PICTURES` directory detection, atomic `bin/qsua` replacement with smoke testing,
  `.previous` rollback snapshots (`--rollback` + interactive startup crash auto-rollback),
  and structured installation summary.

### Changed & Fixed

- **Settings Redesign & Editorial Theme Library** — unified lightweight Settings primitives
  (`SettingsRow`, `SettingsSlider`, `SettingsSwitch`), redesigned `Appearance → Library` with
  active theme bar, flat filter toolbar, and editorial mini-shell preview cards; simplified
  wallpaper switching to circular `FastWallpaperReveal` with `PreserveAspectCrop`.
- **60 Curated Gradient Themes & Opacity/Blur Guarantees** — reworked all 60 gradient themes
  (55 dark + 5 light, WCAG AAA text contrast, smooth 3-stop HSL bridges, no gradient-on-gradient),
  preserved user `Theme.opacity` and kept compositor blur off when switching themes, enforced
  strict `alpha = 1.0` at `opacity = 1.00`, and tightened `IdleLazyLoader` overlay unload.
- **Window Corners, Winter Decor & Overlay Fixes** — fixed rounded corner clipping on popups
  and `ControlCenter`, fixed `DashboardMenu` bottom navigation alignment, fixed `Winter` garland
  theme-palette synchronization, and restored `Rectangle` root on `GradientBg` for
  `CommandPalette`, `ClipboardManager`, and `WorkspaceOverview`.

## [2.5.1] - 2026-12-27

### Added

- **10 Built-in UI Font Presets (`Language & Fonts`)** — 10 visually distinct Cyrillic-capable
  presets (`Clean Sans`, `Dense UI`, `Editorial Serif`, `Stylized`, `Terminal Mono`,
  `Terminal Bold`, `Classic Serif`, `Compact Narrow`, `Soft UI`, `Stylized Bold`) with
  global `Theme.fontFamily` / `Theme.fontWeight*` propagation across 95+ QML modules
  (keeping `Theme.iconFont` Nerd glyphs untouched) and a compact 2×5 `LanguagePage` layout.
- **Animations Overhaul & Hyprland 0.57.2 Lua Sync** — 5 presets (`Minimal`, `Snappy`,
  `Smooth`, `Bouncy`, `Cinematic`), prominent one-click disable toggle, `animations` IPC /
  Command Palette toggle, and live `hypr.animations.apply` RPC (`hypr_ipc::eval` without
  `reload`, persisting to `~/.config/hypr/quickshellua-animations.lua`, opt-in by default).
- **Audio Visualizer v2 (Desktop Widget + TopBar LEGO Module)** — new `audio-visualizer-v2`
  desktop widget (`Bars` / `Mirror` / `Wave`, optional track title, transparent mode, hide
  when idle) and `BarVisualizer` TopBar LEGO module (`visualizer`) with `PanelConstructor`
  inspector controls, `styleOverride` in `AudioVisualizer`, ref-counted spectrum subscription,
  and strict `0.0%` idle GPU/CPU when paused or hidden.

### Changed & Fixed

- **MediaPlayerPanel GPU Visualizer & Minimalist Lyrics Drawer** — embedded a lazy 32 px
  GPU `AudioVisualizer` strip in `MediaPlayerPanel`, disabled the overlapping bottom snowman,
  and replaced the bulky lyrics button with an ultra-minimalist 22 px chevron handle
  (Hover-to-peek + Click-to-pin / Click-again-to-close), fixing the `ColumnLayout`
  `visible: height > 1` expansion deadlock and `AudioVisualizer` `_vizId` binding loop.
- **Settings Sidebar Reorganization & `WidgetsPage` Overflow Fix** — promoted `Widgets` to a
  top-level sidebar tab, moved `Media Player` under `Panel & Workspace`, renamed `Language` to
  `Language & Fonts`, fixed horizontal overflow clipping of `MY WIDGETS` / settings toggles in
  `WidgetsPage`, and upgraded `<= 4`-option widget choices to segmented buttons.
- **MPRIS Music Seeking (Spotify & MPRIS2)** — added `[0, length - 0.5]` clamping and
  `SetPosition` → relative `Seek(offset)` fallback in `media-d`, unified `MediaService.seekTo`
  with an optimistic 1100 ms seek lock, and replaced `Slider` in `MediaPlayerPanel` with a
  22 px zero-spam scrub bar (1 seek on release + `±5 s` debounced wheel scrub).
- **Lyrics 2.0 Desktop Widget (`lyrics`)** — removed duplicate `sourceSize` properties in
  `ImmersiveStyle.qml` that broke widget loading and added `DaemonService` reconnect + fullscreen
  pause handling in `LyricsService.qml`.

## [2.5.0] - 2026-12-26

### Added

- **Smart Capsule + Live Activities (`BarCapsule`, `CapsulePopup`, `LiveActivityService`)** —
  first-class LEGO module in Panel Constructor (`capsule`) and unified live progress/activity
  hub with `quickshell ipc call activity ...` IPC, connected to notifications, wallpaper
  downloads, cursor downloads, timers, package updates, and AI streaming. Includes a compact
  Dynamic Island-style mini-hub with media/weather/workspace/quick controls and `trueFullscreen`
  awareness (stays visible over maximized windows, hides only in true fullscreen).
- **Memory & Performance Diagnostics (`qsua doctor --perf` & `memory.status` RPC)** —
  on-demand `/proc` + `cgroup v2` diagnostics (RSS, PSS, RssAnon, Qt V4 `JSGCHeap`/`JITCode`,
  threads, `qsua` daemon RSS/PSS, pressure threshold) exposed both in CLI (`--perf`, `--perf --json`)
  and in `Settings → About` (**Memory & Performance** card with **Check Memory / Perf** and **GC**).
- **Rust-backed Notification Archive (`notify.archive.*`)** — atomic `0600` text-only archive
  in `$XDG_STATE_HOME/quickshellua/notify_archive.json` (max 500 entries, zero binary image blobs).
- **Server-side Pagination (`wall.page`, `wall.stats`, `clip.page`, `clip.preview`)** —
  fast metadata-only pagination and filtered counts served directly by `qsua daemon`.
- **Unified Lyrics Engine in `media-d` (`media.lyrics.get`)** — consolidated LRCLIB / NetEase /
  Genius / Lyrics.ovh + local sidecar lookup with an in-memory LRU-24 cache; `LyricsService.qml`
  is now a thin ~200-line facade and legacy JS providers (`LyricsEngine.qml`, `LyricsMatcher.js`,
  `LyricsProviders.js`) are removed.

### Changed & Optimized

- **Major RAM & GPU Optimization (Phase 1 + Phase 2)** —
  - Replaced full-screen CPU Canvas snowfall on `WallpaperLayer` and `LockScreen` with
    single-pass GPU GLSL (`shaders/theme_effects.frag.qsb`), plus `0.5×` LockScreen wallpaper
    downscaling and `sourceSize` bounds across pins, wallpaper/cursor galleries, and lyrics styles.
  - Added analytical SDF rounded-corner clipping (`uRadius`) in `shaders/theme_effects.frag`
    and 2D `ctx.clip()` in all `ThemeEffectOverlay` canvases — perfectly clipped rounded corners
    on `ControlCenter`, `DashboardMenu`, `TopBar`, and popups with **0 extra FBOs / `layer.enabled`**.
  - Eliminated in-daemon wallpaper decoding and `rayon` thread pools from `wall.page`/`wall.stats`,
    added `libc::malloc_trim(0)` after heavy worker RPCs, and launched `qsua daemon` with
    `MALLOC_ARENA_MAX=2` — dropping post-stress `qsua` RSS from **299 MiB → 16.5 MiB** (`3.8 MiB RssAnon`).

## [2.4.1] - 2026-12-26

### Fixed

- **Screenshot clipboard copy via unified daemon socket** — `clip-d` now sends
  image copies through the embedded clip service in `$XDG_RUNTIME_DIR/qsua/daemon.sock`
  with correlated `reqId` replies and a 4-level fallback chain (`daemon.sock` → legacy
  `qsua-clip.sock` → direct Wayland data-control owner → `wl-copy --type <mime>`),
  plus inode-safe socket cleanup and daemon socket path self-healing. Export
  failures are now reported as `clipboard copy failed:`.
- **`ShotToast` error layout & headings** — separate `Copy error` / `Save error`
  headings based on the failed operation (`op`), a fixed `420px` card width, and
  single-line title + wrapped/elided 2-line subtitle so long errors never overflow.
- **`ShotPinLayerHost` `rebuildMask` guard** — deferred mask rebuild callbacks now
  capture the host root before model updates and guard against destroyed delegates,
  fixing `TypeError: Cannot read property 'rebuildMask' of undefined`.

## [2.4.0] - 2026-12-26

### Added

- **Independent Winter Atmosphere Studio (`Appearance Studio → ❄ Winter`)** — new 5th tab
  that layers a complete festive winter atmosphere over **any** active theme (200 Standard,
  50 Gradient, Custom, or Wallpaper-derived OKLCH palettes) without altering its colors, and
  automatically syncs with the upgraded thematic Winter presets (`Winter Pine`,
  `Northern Lights`, `Polar Night`, `Arctic Frost`, plus refined light winter themes):
  - **1-Click Master Switch** — enables all 5 festive elements at once (`Garland`,
    `Desktop Snowfall`, `Snowmen & Trees`, `Frost & Icicles`, `Aurora`), with individual
    toggle cards, 3 garland bulb palettes (`Festive`, `Match theme`, `Icy glow`), and 3
    richness presets (`Gentle`, `Festive`, `Maximum`).
  - **Clean Desktop Snowfall (`WallpaperLayer`)** — renders crisp 3-layer falling snow
    (sparkling snow dust, rotating 6-point carved snowflakes, and soft bokeh) strictly on
    `WlrLayer.Background` underneath app windows, pausing automatically in fullscreen
    while keeping `TopBar`, `DashboardMenu`, `ControlCenter`, `SidePanel`, and `LockScreen`
    festively decorated with GPU-cached snowmen/pines, glowing garlands, snow caps, icicles,
    and Aurora Borealis ribbons (`0%` idle GPU when disabled).
- **OBS Video Showcase Mode (`Settings → About`)** — live toggle that disables
  `no_screen_share` privacy rules in Hyprland `0.57+` via dynamic Lua handles
  (`_G.qsua_privacy_rules` / `_G.qsua_set_video_showcase` in `docs/quickshellua.lua`) and
  pauses Privacy Auto-DND during screen recording, preventing black screens on `ShotOverlay`
  and shell overlays in OBS.

### Fixed

- **`AppearancePage` Effects tab contrast** — fixed unreadable inactive `Effect preset`
  chips (`Gentle` / `Maximum`) by replacing an undefined surface token with `Theme.bgSurface`
  + `Theme.text` and high-contrast `Theme.accent` + `Theme.contrastText(Theme.accent)`.

## [2.3.1] - 2026-12-26

### Fixed

- **Shot Studio Save (`ShotOverlay` & `ShotPinOverlay`)** — unified screenshot
  output to `$XDG_PICTURES_DIR/Screenshots` (fallback `~/Pictures/Screenshots`)
  with collision-safe `shot-YYYY-MM-DD_HH-MM-SS.png` naming and a new native
  `shot.save_file` daemon RPC (eliminating `sh -c cp` from pins), plus error
  surfacing on export failure.
- **`ShotToast` UX** — now displays mini-preview, readable `~/...` saved path,
  and working **Open folder** (`search.reveal` → `FileManager1.ShowItems`),
  **Copy**, and **Pin** actions.
- **`ShotPinOverlay` smooth drag, reliable close & layer toggle** — rewritten
  onto two static fullscreen `ShotPinLayerHost` windows (`WlrLayer.Top` and
  `WlrLayer.Bottom`) with dynamic `mask: Region` restricted to pin cards:
  eliminates Wayland drag jitter, adds **Always on top ↔ On desktop** layer
  switching, instant UI-first close via `×` / middle-click / right-click menu,
  and removes the `Delegate must be of Item type` warning.
- **`AppearancePage` ScrollBar warning** — fixed invalid parent/sibling anchor
  warning in the Theme Library `GridView`.

## [2.3.0] - 2026-12-26

### Added

- **Unified Multi-Client Unix-Socket Daemon (`qsua daemon`, `apiVersion: 2`)** —
  single `bin/qsua daemon --socket $XDG_RUNTIME_DIR/qsua/daemon.sock` process
  hosting `hypr`, `ctrl`, `media`, `sysmon`, `clip`, and worker RPCs
  (`http`/`sse`, `fs.writeSecret`, `search.files`, `shot.prelock`, `wall.analyze`)
  with per-client `LeaseManager`, non-blocking `ClientHub`, and `0.0%` idle CPU.
- **Native Quickshell 0.3.2 & Hyprland 0.57.2+ Integration (Zero-CLI)** —
  native `PolkitPrompt` (`Quickshell.Services.Polkit`), `PamContext`, `UPower`,
  `Bluetooth`, `Pipewire`, `HyprlandFocusGrab`, 15 `GlobalShortcut`s
  (`hl.dsp.global("quickshell:<name>")`), Privacy Auto-DND on `screencast`
  events, and per-surface `hl.layer_rule` (`snake_case` fields) in
  `docs/quickshellua.lua`.
- **Hardware, Pairing & Audio Polish (Wave 9A)**:
  - Native **Night Light** via `hyprland-ctm-control-v1` v2 (BSD-3-Clause XML +
    MIT `wayland-scanner`, `1500K–6500K`, schedule, fullscreen pause, guaranteed
    `IDENTITY` matrix reset on disable);
  - Native **DPMS** (`zwlr-output-power-management-v1`) + **DDC/CI** external
    monitor brightness/contrast over `/dev/i2c-*`;
  - Native **BlueZ Pairing Agent** (`org.bluez.Agent1`) + `BluetoothPairDialog`;
  - Native **PipeWire sound playback** (`media.sound.play` via `dlopen` of
    `libpipewire-0.3.so.0`, zero `pw-play`/`paplay`/`pactl`).
- **Visuals & Everyday UX (Wave 9B)**:
  - **Seamless Pre-Lock** (`shot.prelock` 400 ms hard deadline + 320 ms
    freeze-to-blur in `LockScreen`, automatic fallback & cleanup);
  - **Live MRU `Alt+Tab` Window Switcher** (`SwitcherWindow.qml`, single
    `ScreencopyView` for focused item, `IdleLazyLoader`);
  - **`.gitignore`-aware File Search** (`f ` / `/` in `CommandPalette` via
    `search.files`, `search.open` via portal, `search.reveal` via `FileManager1`);
  - **Reactive Wallpaper & Widget Parallax** (zero timers) + **Calm-Zone
    Smart Widget Auto-Layout** (`wall.analyze`);
  - **Redesigned Control Center**: 5-tab `DashboardMenu` (`Home`, `Calendar`,
    `Monitoring`, `Tools`, `Power`), clean 3-row `MonitorPage`, full-width
    3-column `Theme Library` grid, and lower GPU/RAM footprint (`30/20 fps`
    spectrum cap + `20 s` `IdleLazyLoader` unload).
- **`qsua doctor` v2 & Cross-PC Installer Hardening** —
  distro-aware diagnostics (`schemaVersion: 2`, Arch/Fedora/Debian/Ubuntu/openSUSE/NixOS),
  `quickshell >= 0.3.2` enforcement, smart active-iGPU EGL detection, read-only
  `/nix/store` Hyprland guard, optional `systemd --user` `quickshellua.service`,
  live launch health-check, and clean `uninstall.sh --purge`.

## [2.2.0] - 2026-12-25

### Added

- **Native Wayland Screenshot Studio (`qsua shot` / `native/shot-ctl`)** —
  zero-dependency screenshot, annotation, color picker and QR scanner studio
  powered by `zwlr_screencopy_manager_v1` (replaces `grim`, `slurp`, `satty`
  and `zbar`):
  - instant freeze-frame capture with Hyprland window auto-snap and HiDPI
    physical-resolution cropping;
  - full annotation toolbar: freehand **Brush** (`B`, round caps/joins, 3
    stroke widths, smooth preview), arrows, rectangles, highlighter, inline
    text, blur/pixelate redaction, Undo (`Ctrl+Z`) and Clear;
  - **8× magnifier & screen color picker** (`HEX` / `RGB` / `OKLCH`);
  - pure-Rust **QR scanner** (`rqrr`) with one-click copy/open;
  - **screen pins (`ShotPinOverlay`)** floating above windows and compact
    preview toasts (`ShotToast`).
- **Direct PNG clipboard ingestion (`clip-d`)** — added `qsua clip set-image`
  CLI and Unix-socket IPC (`image/png`) for zero-spawn screenshot copying.

### Fixed

- **Screenshot Mode in `Settings → About`** — `SurfaceRouter.open` now
  supports `preserveOverlays`, and `ShotOverlay` stays hidden with
  `WlrKeyboardFocus.None` until `qsua shot session` emits `ready`, allowing
  you to capture open QuickShell overlays and popups without them closing
  before the freeze-frame is taken.

## [2.1.0] - 2026-12-25

### Added

- **Thin QML / Fat Rust architecture** — a single multiplexed `bin/qsua daemon`
  runs the `hypr`, `ctrl`, `media`, `sysmon` and `clip` services inside one
  process (2 OS processes total: `quickshell` + `qsua`), with per-service
  `catch_unwind` supervisor isolation and backoff restart (`200 ms -> 1 s -> 3 s`).
  The runtime uses zero Python; generated Hyprland integration and uninstall
  restoration use a pure-awk fallback when `python3` is absent.
- **Native Wayland clipboard (`clip-d`)** — `ext_data_control_v1` with
  `zwlr_data_control_v1` fallback, SHA-256 deduplicated storage, password-manager
  secret filtering, pinned entries and `$XDG_RUNTIME_DIR/qsua-clip.sock` IPC.
- **Native PipeWire FFI visualizer** — runtime `dlopen("libpipewire-0.3.so.0")`
  capture with a lock-free ring buffer and 60 fps FFT spectrum, with clean node
  teardown when idle.
- **Raycast-grade `search-ctl` engine** — `< 1 ms` recursive-descent calculator,
  base/unit/currency converter, Markdown notes search, Emoji/Nerd Fonts picker,
  XDG/Flatpak application indexer with frecency and Latin/Cyrillic fuzzy search.
- **Native `sysmon-d`** — hybrid Intel P/E-core detection, NVML via `dlopen`
  with dGPU `D3cold` sleep protection, DRM `fdinfo`, `/proc`/`/sys`, network,
  battery and per-disk telemetry with zero idle polling.
- **Direct Hyprland IPC (`hypr-ipc`)** — UNIX-socket clients replacing
  `hyprctl` subprocesses, including `< 1 ms` CapsLock/NumLock LED updates.
- **Native HTTP/SSE** — built-in `ureq` client replacing `curl`/XHR at runtime.
- **UI/UX** — `IdleLazyLoader` (unloads heavy overlays after 40 s of inactivity),
  `SurfaceRouter` + `ShellOverlayWindow`, a settings tree with subsections and
  fuzzy search, the horizontal `PanelBuilder`, a unified popup anchor, and the
  `kwrited` OSC filtering fix.
- **Cross-distro installer preflight** — `scripts/lib/os_release.sh` parses
  `os-release` (including quoted values, CRLF and `ID_LIKE`) and detects
  `pacman`, `dnf`, `apt` or `zypper`; non-Arch systems get exact package
  commands before any writes.
- **Fail-closed release manifest** — `manifest.json` (schema 1) records binary
  and source archive metadata (file, SHA-256, size, `glibc_min`, `qsua_version`);
  the installer verifies 64-hex SHA-256, size, `glibc` compatibility and a
  `qsua --version` smoke test before atomically installing `bin/qsua`.
- **Prebuilt binary baseline** — `qsua-linux-x86_64` is built under
  `debian:11` against `glibc 2.31`.
- **One-line installer** — `install/get.sh` resolves the latest release (or a
  pinned `--version` / `QSUA_VERSION`), verifies the source archive SHA-256
  against `manifest.json` or `SHA256SUMS.txt` fail-closed, and forwards flags to
  `install.sh`.
- **Arch packaging** — AUR `PKGBUILD` templates for stable `quickshellua` and
  VCS `quickshellua-git`, plus `quickshellua.install` and the
  `quickshellua-setup` per-user wrapper; the system tree in
  `/usr/share/quickshellua` stays read-only. `install.sh` verifies and deploys
  the bundled `bin/qsua` binary from that tree (SHA-256 + smoke test), so
  per-user deployment works offline without downloading or compiling.
- **Sandboxed installer tests** — `install/tests/` covers `os-release` parsing,
  dry-run plans (Arch/Fedora), install/update/uninstall lifecycle, no-Python
  restoration, fail-closed download rejection, `install/get.sh` bootstrap
  checksum verification and the read-only bundled system-tree flow, wired into
  CI.
- **GPL-3.0-only license** — full `LICENSE` text and SPDX license metadata in
  the Rust workspace and packaging.

### Changed

- `VERSION` is now the single source of truth for the binary version (injected
  into `qsua` at build time via `native/qsua/build.rs`), AUR packaging and
  release tags.
- `uninstall.sh` removes `bin/qsua` only when its SHA-256 matches the recorded
  manifest/state digest, removes `~/.local/bin/wave` only when it resolves
  inside the install target, and stops only processes belonging to that target.
- `--purge` preserves `ai_secrets.json` unless `--purge-secrets` is explicitly
  passed; XDG paths are respected when generating Hyprland configuration.
- Installer dry-run is read-only and prints the complete plan, including
  cross-distro dependency guidance.

## [2.0.0]

- Unified `qsua` daemon, native Wayland clipboard (`clip-d`), Raycast search,
  PipeWire FFI visualizer, Thin QML / Fat Rust overhaul, and UI redesign.

## [1.7.0]

- Thin QML / Fat Rust overhaul: direct Hyprland IPC, native HTTP/SSE, zero
  runtime Python, and native `sysmon-d`.
