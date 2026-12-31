# QuickShellUA

**A customizable desktop shell for Hyprland, Sway, and Niri on Wayland, built with Quickshell.**

[![CI](https://github.com/un11on/QuickShellUA/actions/workflows/ci.yml/badge.svg)](https://github.com/un11on/QuickShellUA/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/un11on/QuickShellUA?style=flat-square&color=0891b2)](https://github.com/un11on/QuickShellUA/releases/latest)
![Stack](https://img.shields.io/badge/stack-Rust%20%2B%20QML-ea580c?style=flat-square)
![Platform](https://img.shields.io/badge/compositors-Hyprland%20%7C%20Sway%20%7C%20Niri-111827?style=flat-square)
![Languages](https://img.shields.io/badge/interface-English%20%7C%20Ukrainian-0ea5e9?style=flat-square)
![License](https://img.shields.io/badge/license-GPL--3.0--only-blue?style=flat-square)

<p align="center">
  <img src="assets/screenshots/hero.webp" alt="QuickShellUA desktop on Hyprland with top bar, clock, live media player and desktop widgets" width="100%">
</p>
<p align="center">
  <sub><b>QuickShellUA on Hyprland</b> — modular top bar, live media player and desktop widgets over a native wallpaper layer.</sub>
</p>

## Showcase

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="assets/screenshots/control-center.webp" alt="QuickShellUA Control Center with Wi-Fi, Bluetooth, microphone, Do Not Disturb, volume and brightness controls" width="100%">
      <br>
      <b>Control Center</b><br>
      <sub>Quick toggles and sliders over the desktop, with Calendar, Monitoring, Tools (Night Light & DDC/CI) and Power tabs.</sub>
    </td>
    <td width="50%" valign="top">
      <img src="assets/screenshots/panel-builder.webp" alt="QuickShellUA Panel Constructor with Classic preset, bar zones and workspace indicator styles" width="100%">
      <br>
      <b>Panel Builder</b><br>
      <sub>Arrange bar modules across left, center and right zones with spacing, padding and workspace style presets.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="assets/screenshots/system-monitor.webp" alt="QuickShellUA System Monitor overview with CPU, RAM, GPU, VRAM, temperature and network graphs" width="100%">
      <br>
      <b>System Monitor</b><br>
      <sub>Live CPU, memory, GPU, temperature and network telemetry alongside disks, processes, packages and battery views.</sub>
    </td>
    <td width="50%" valign="top">
      <img src="assets/screenshots/appearance-studio.webp" alt="QuickShellUA Appearance Studio showing the theme library with Arctic Frost presets" width="100%">
      <br>
      <b>Appearance Studio</b><br>
      <sub>Browse the built-in theme library, tune colors, gradients, shader effects, and 1-click independent Winter Atmosphere live.</sub>
    </td>
  </tr>
</table>

## Features

- **Customizable Top Bar and Dashboard Popup** — modular bar zones with **Islands** and **Solid** bar styles, workspaces with automatic `DesktopEntries` app icon resolution, media, network, audio, right-click quick popups from Control Center and quick controls.
- **Overlay Side Panel (`Super + S`)** — floats cleanly over active Hyprland windows without shifting tiling (`ExclusionMode.Ignore`, Pin toggle) with 4 lazy-loaded tabs:
  - **Intelligence** — multi-provider AI chat (**OpenRouter**, **Gemini**, **Local** LM Studio/Ollama, **Custom** OpenAI-compatible) with live model loading (`Free` filter & favorites), SSE streaming, Markdown rendering, and isolated `chmod 600` key storage in `ai_secrets.json`.
  - **Weather** — 24-hour and 7-day Open-Meteo forecast with metrics grid (wind, humidity, pressure, UV, sunrise/sunset) and 20-minute cache (`0%` idle CPU).
  - **Notes (Mini-Word)** — 2-row Word-style formatting Ribbon (`B`/`I`/`U`/`S`, styles, font size, lists, tables, Undo/Redo, `.md` export), interactive clickable checkboxes in Preview, and a left-docked **Markdown Templates Drawer** (4 document layouts + 6 blocks), stored in `~/.local/share/quickshell/notes/`.
  - **Timer & Stopwatch** — wall-clock `Date.now()` countdown (Pomodoro/presets, circular progress, sound & `notify-send`) and stopwatch with fastest/slowest lap highlights + compact `TopBar` badge (`0%` idle CPU).
- **Native GPU Wallpaper Layer (No `hyprpaper` Required)** — renders wallpapers directly on `WlrLayer.Background` for every monitor with single-pass GLSL transitions (**Circle**, **Wipe**, **Fade**, **None** via `shaders/wallpaper_transition.frag.qsb`), freeing ~140 MB RAM and dropping to `0%` GPU/CPU after transitions.
- **Built-in Native Lock Screen (`Super + L`)** — Wayland `WlSessionLock` multi-monitor lock screen styled with your live theme & blurred wallpaper + GPU theme shader, mini media player with GPU visualizer, keyboard layout & CapsLock indicators, automatic `IdleMonitor` (`ext-idle-notify-v1`) timer with fullscreen inhibit, suspend/lid-close auto-lock (`PrepareForSleep`), and zero-build-dep PAM authentication (`qsua auth` via `dlopen`). Configurable in **Settings → Displays → Lock Screen**.
- **Power Overlay (`Super + Esc`)** — lazy-loaded, blur-free power menu with keyboard navigation (`←/→`, `1–5`, `Enter`, `Esc`), live system uptime, instant Lock, and a 5-second cancellable countdown for Suspend, Reboot, Shutdown and Logout.
- **Native On-Screen Display (OSD)** — click-through Wayland layer-shell overlay on the focused Hyprland monitor for output volume (including >100% overdrive and mute), microphone, screen brightness (auto-detecting laptop `eDP`/`LVDS`/`DSI`/`raw` backlights), keyboard layout changes, CapsLock/NumLock, and power profiles (`power-saver`, `balanced`, `performance`).
- **Control Center and Settings** — scrollable sidebar navigation covering system monitor, appearance (including the 5-tab **Appearance Studio** with independent 1-click **Winter Atmosphere**), panel, media player, notifications & OSD, keyboard, displays, cursor, wallpapers, widgets, animations, language and an **About** page with QuickShellUA update checks, **Screenshot Mode**, **Video Showcase Mode** (OBS-friendly live `no_screen_share` & Privacy Auto-DND toggle), and a built-in **Keybinds** reference.
- **Cursor Manager** — discover, preview, install and apply cursor themes with configurable size.
- **Update Checker** — checks only QuickShellUA stable releases through the official GitHub API; updates are never downloaded or installed automatically.
- **Command Palette & Raycast Engine (`search-ctl`)** — `< 1 ms` instant math calculator (`= expr`, `256 * 16`, `sqrt(144)`, `0xff & 0x0f`), base/unit/currency converter (`0xff to bin`, `10 km to mi`, `100 c to f`, `100 usd to uah` with 12h cached FX rates), full-text Markdown notes search, Emoji & Nerd Fonts picker (`:fire`, `:arch`, `nf rust`), plus cached `.desktop` application indexing with frecency ranking and Latin/Cyrillic fuzzy search.
- **Notification Center** — built-in notification daemon with history, Do Not Disturb, actions and toast styles.
- **Native Wayland Screenshot Studio (`qsua shot`)** — zero-dependency `zwlr_screencopy_manager_v1` freeze-frame capture with Hyprland window auto-snap, HiDPI-accurate cropping, annotations (**Brush**, arrows, rectangles, highlighter, text, blur/pixelate redaction), **8× color picker** (`HEX`/`RGB`/`OKLCH`), pure-Rust **QR scanner** (`rqrr`), draggable **screen pins** (`ShotPinOverlay`), and preview toasts — no `grim`, `slurp`, `satty` or `zbar` required. Shot Studio is also available as a standalone drop-in module for any Quickshell: [`un11on/QuickShell-Shot`](https://github.com/un11on/QuickShell-Shot).
- **Native Wayland Clipboard Manager (`clip-d`)** — built-in `ext_data_control_v1` / `zwlr_data_control_v1` Wayland clipboard daemon with SHA-256 deduplication, password-manager secret filtering (`x-kde-passwordManagerHint`), pinned items, instant 320 px image thumbnails, direct `image/png` ingestion (`qsua clip set-image`), and local `$XDG_RUNTIME_DIR/qsua-clip.sock` IPC — zero `cliphist`, `wl-copy`, or `wl-paste` required.
- **Workspace Overview** — full-screen workspace switcher with window previews.
- **System Monitor (`sysmon-d`)** — CPU, GPU (hybrid dGPU sleep-aware), memory, network, battery, storage and package management.
- **Display Manager** — monitor layout, resolution, refresh rate, scaling and orientation with rollback confirmation.
- **Minimalist Wallpaper Studio (`wall-ctl`) & Official Online Pack** — compact blur-free carousel overlay to browse, preview, apply wallpapers per monitor, and extract WCAG-contrasted theme palettes directly from any wallpaper (`Colors from wallpaper`), plus a built-in **Official Pack** gallery in Settings → Wallpapers ([`un11on/QuickShellUA-wallpapers`](https://github.com/un11on/QuickShellUA-wallpapers)) with lightweight WebP previews, one-click download & instant apply, or full-pack download.
- **Audio, MPRIS and Lyrics** — audio controls, media player popup and Lyrics 2.0 with synced lyrics.
- **Keyboard Layouts** — XKB layout switching, bar indicator and hotkey management.
- **Widgets, GPU Theme Shaders & Customization** — desktop widgets, themes, gradients, single-pass GLSL `ShaderEffect` visual effects and animations.
- **Local AI** — optional sidebar for OpenAI-compatible local endpoints such as LM Studio.
- **Ukrainian and English Interface** — switch languages instantly without restarting the shell.

## QuickShellUA Architecture (`qsua`) — Thin QML / Fat Rust

QuickShellUA follows a **Thin QML / Fat Rust** architecture: a pure-QML UI backed by a **single unified multi-call Rust binary (`qsua`)** and precompiled **Qt 6 GLSL shaders** (`shaders/`, zero `clang`/`bindgen`/`openssl-sys` build deps). At runtime the entire desktop shell runs as strictly **2 OS processes** (`quickshell` + a single multiplexed **`qsua daemon`**) with **0.0% idle CPU**, **zero Python**, **zero `XMLHttpRequest`**, and **zero `hyprctl` / `curl` / `magick` / `cava` / `parec` / `cliphist` / `wl-copy` / `socat` / `nvidia-smi` / `lscpu` / `df` / `lsblk`** runtime dependencies:

- **`qsua daemon` (Unified Multiplexer & Panic-Isolated Supervisor)** — runs all 5 background services (`hypr`, `ctrl`, `media`, `sysmon`, `clip`) inside one OS process (~10 MB RSS, 20 FDs, **0.0% idle CPU**) over thread-safe NDJSON stdio (`DaemonService.qml`). Each service is isolated in its own `std::panic::catch_unwind` supervisor thread with automatic backoff restart (`200 ms → 1 s → 3 s`), so a fault in one subsystem never takes down the rest of the shell (`quickshell ipc call diag daemonStatus`).
- **`qsua shot` (`shot-ctl`)** — native Wayland screenshot studio (`zwlr_screencopy_manager_v1`), HiDPI annotation renderer (freehand brush, arrows, shapes, blur/pixelate), 8× pixel picker (`HEX`/`RGB`/`OKLCH`), pure-Rust QR scanner (`rqrr`), and direct `clip-d` PNG export.
- **`qsua clip` (`clip-d`)** — native Wayland clipboard daemon (`ext_data_control_v1` primary + `zwlr_data_control_v1` fallback) with `DataSource` ownership, SHA-256 content-addressed storage (`~/.cache/qsua/clip/`), automatic 320 px image thumbnails, password-manager secret protection (`x-kde-passwordManagerHint`), pinned entries, and `$XDG_RUNTIME_DIR/qsua-clip.sock` CLI IPC (`qsua clip set|set-image|copy|list|pin|delete|clear|status`).
- **`qsua media` (Native PipeWire FFI Visualizer)** — pure-Rust PipeWire-Pulse UNIX-socket audio controller, Session D-Bus MPRIS controller, 5-source Lyrics engine (Local → LRCLIB → NetEase → Genius → Lyrics.ovh), and a **60 fps radix-2 FFT spectrum engine** capturing audio directly via runtime `dlopen("libpipewire-0.3.so.0")` with a lock-free atomic ring buffer — **zero `parec`/`pw-cat`/`cava` child processes**, cleanly tearing down the `qsua-visualizer` PipeWire node when idle.
- **`qsua search` (Raycast-grade `< 1 ms` Engine)** — instant recursive-descent math calculator (`= expr` / auto-detect), base/unit/currency converter (`0xff to bin`, `10 km to mi`, `100 usd to uah` with 12h `~/.cache/qsua/rates.json`), full-text UTF-8/Cyrillic Markdown notes search, built-in Emoji & Nerd Fonts picker (`:` / `nf `), XDG/Flatpak `.desktop` indexer with frecency ranking, and direct `clip-d` clipboard fuzzy search.
- **`qsua wall` & `qsua theme`** — parallel wallpaper scanner with thumbnail cache, **OKLab / OKLCH k-means++ palette engine** (`< 10 ms`, 5 schemes, 6–8 clickable swatches, surface tint & vibrancy, WCAG 2.1), and a **Matugen-style system theme templater** (`qsua theme apply|status|reset`) live-syncing **Hyprland** (via direct UNIX socket), **GTK 3/4**, **Qt5/Qt6/KDE**, **Terminals** (Kitty, Foot, Alacritty, Ghostty, Konsole + live OSC 4/10/11/12 & `SIGUSR1`), and **Neovim / CSS**.
- **`qsua sysmon`** — direct `/proc`, `/sys`, `libc::statvfs`, and `libc::getifaddrs` monitoring engine (starts strictly paused at **0.0% idle CPU** inside `qsua daemon`), hybrid **Intel P/E-core** detection (`cpu_core`/`cpu_atom`), live **NVML (`dlopen("libnvidia-ml.so.1")`)** with hybrid dGPU **D3cold sleep protection**, DRM `/proc/*/fdinfo` GPU usage, per-disk I/O rates, network interfaces & IPv4/IPv6, and on-demand process telemetry.
- **`qsua http`, `cursor`, `pkg`, `notes`** — built-in `ureq` HTTP/HTTPS & SSE client (zero `curl`/`XMLHttpRequest`), Xcursor binary decoder & previewer, Pacman/AUR/Flatpak inspector, and atomic Markdown notes storage (zero runtime Python).
- **`qsua ctrl` & `qsua hypr` (`hypr-ipc`)** — unified System/Session D-Bus (`zbus`: Wi-Fi, BlueZ + headphone battery, PowerProfiles, Notifications, `PrepareForSleep`, `inotify` backlight) and direct Hyprland UNIX-socket IPC (`.socket.sock` / `.socket2.sock` + `< 1 ms` CapsLock/NumLock LEDs).
- **`wave` (`qsua wave`), `qsua doctor`, `qsua auth`** — standalone 60 fps TrueColor terminal visualizer (`~/.local/bin/wave`), one-command environment diagnostics (`--json`), and zero-build-dep PAM lock screen verifier (`stdin`-only + `write_volatile` zeroization).
- **GPU Shaders (`ShaderEffect` + `EffectGovernor`)** — single-pass procedural theme effects (`shaders/theme_effects.frag.qsb`), wallpaper transitions (`shaders/wallpaper_transition.frag.qsb`), and audio visualizer (`shaders/audio_visualizer.frag.qsb`) with automatic pause when hidden or fullscreen.

`./install.sh` automatically downloads the prebuilt **`qsua`** binary (~9.0 MB, `x86_64`) from [GitHub Releases](https://github.com/un11on/QuickShellUA/releases/latest) in a couple of seconds — **no Rust toolchain required** — performs fail-closed `manifest.json` / SHA256 and `glibc` compatibility verification, runs a `qsua --version` smoke test, and cleans up legacy split binaries. Pass `--build-from-source` to compile locally via `cargo build --release --locked`, or `--no-native` to skip the native binary (note: native-only features such as `qsua daemon`, `clip-d`, `wave`, `qsua doctor`, `qsua auth`, `qsua theme`, and native sysmon/media/search will be unavailable without `bin/qsua`).

## Requirements

- **Arch Linux or CachyOS** (or Arch derivatives) with **Hyprland** on Wayland — full automatic dependency installation via `pacman` / `paru` / `yay` (bootstrapping `yay-bin` if no AUR helper is present).
- **Fedora, Debian, Ubuntu, openSUSE** — `./install.sh` runs a cross-distro preflight check and prints the exact package installation commands for your package manager (`dnf` / `apt` / `zypper`) and `quickshell` build instructions.
- `./install.sh` automatically checks for **Quickshell** (`>= 0.3.0`), `glibc`, Qt 6 modules, Nerd Font icons and lightweight utilities (`brightnessctl`, `wireplumber`, `networkmanager`, `bluez-utils`, `playerctl`, `grim`, `slurp`, `zenity`, `jq`, `power-profiles-daemon`), skips anything already installed, and installs only what is missing on Arch-based distros.
- **Optional helpers** — `pavucontrol`, `flatpak`, `smartmontools`, `ffprobe` (features without an optional helper degrade gracefully).

## Installation

### One-line install (recommended)

Run as your normal user — not as root (`sudo` is used only when missing packages need to be installed on Arch-based systems):

```sh
curl -fsSL https://raw.githubusercontent.com/un11on/QuickShellUA/main/install/get.sh | bash
```

Pin a specific release with `--version` (or `QSUA_VERSION`); any other flags are forwarded to `install.sh`:

```sh
curl -fsSL https://raw.githubusercontent.com/un11on/QuickShellUA/main/install/get.sh \
  | bash -s -- --version v2.1.0
curl -fsSL https://raw.githubusercontent.com/un11on/QuickShellUA/main/install/get.sh \
  | QSUA_VERSION=v2.1.0 bash
```

`install/get.sh` resolves the latest GitHub release when no version is pinned, downloads the release source archive `quickshellua-<tag>.tar.gz`, and verifies its 64-hex SHA-256 against `manifest.json` (or `SHA256SUMS.txt`) **fail-closed** — a missing checksum or mismatch aborts before any installer code runs. Interactive prompts reopen `/dev/tty` when the bootstrap is piped from `curl`.

### Manual clone install

```sh
git clone https://github.com/un11on/QuickShellUA.git
cd QuickShellUA
./install.sh
```

Start the shell:

```sh
quickshell -p ~/.config/quickshell/shell.qml
```

Add it to Hyprland autostart:

```conf
exec-once = quickshell -p ~/.config/quickshell/shell.qml
```

The installer will also prompt you to:
1. **Configure Hyprland autostart** (`hyprland.lua` on Hyprland 0.57+ or legacy `hyprland.conf`), automatically backing up modified files (`*.quickshellua.bak`), commenting out conflicting bars (`waybar`, `hyprpanel`, `eww`, `ags`, `ironbar`, `ashell`, etc.) and notification daemons (`mako`, `dunst`, `swaync`, `fnott`), and wiring `quickshellua.lua` / `quickshellua.conf` to your target `shell.qml`.
2. **Stop conflicting bars/daemons (after listing them and asking for confirmation, unless `--no-conflicts` or `--keep-existing-shell` is passed) and launch QuickShellUA immediately** detached from the terminal.

The default install target is `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell`, and existing user settings and widgets are preserved on updates. The prebuilt `qsua` binary (~9.0 MB) is downloaded automatically from GitHub Releases with fail-closed `manifest.json` / SHA256 verification without requiring Rust; pass `--build-from-source` to compile it locally with `cargo` or `--no-native` to skip it. Run `./install.sh --help` for `--target`, `--dry-run`, `--force`, `--no-deps`, `--no-native`, `--build-from-source`, `--no-autostart`, `--no-launch`, `--no-conflicts`, `--keep-existing-shell` and `--yes` options. To remove the shell while keeping your data, run `./uninstall.sh`.

## Arch Linux / AUR packaging

AUR-ready packaging lives in `packaging/aur/` for both the stable release and VCS snapshots:

- `packaging/aur/quickshellua/PKGBUILD` — stable release package (`pkgver` matches `VERSION`, source archive verified with SHA-256; the release workflow publishes a ready-to-use `PKGBUILD` with the real digest attached to every GitHub Release alongside `quickshellua-v<version>.tar.gz`).
- `packaging/aur/quickshellua-git/PKGBUILD` — rolling package from `main` with a dynamic `pkgver` (`<VERSION>.r<commits>.g<hash>`).
- `packaging/aur/quickshellua/quickshellua.install` — post-install hints.

The package installs a read-only system tree under `/usr/share/quickshellua` plus `/usr/bin/qsua` and `/usr/bin/quickshellua-setup`. Nothing in `package()` mutates `$HOME`: after installing the package, run as your normal user:

```sh
quickshellua-setup
```

`quickshellua-setup` invokes `/usr/share/quickshellua/install.sh --no-deps "$@"` to deploy/update the per-user configuration in `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell` while preserving `settings.json`, widgets and AI keys. It verifies and copies the packaged `/usr/share/quickshellua/bin/qsua` into the target (SHA-256 + `--version` smoke test), so deployment works offline without downloading or compiling. QML runtime data stays per-user because the system tree is not writable and remains untouched. From a checkout you can build the package locally with `makepkg` after substituting the release archive SHA-256 (or use the `PKGBUILD` attached to the release).

## NixOS / Home Manager (Flakes)

QuickShellUA provides a declarative Nix flake (`x86_64-linux` and `aarch64-linux`) exporting `packages.{quickshellua,qsua,qsua-fast}`, `homeManagerModules.default`, and `nixosModules.default`. In immutable store mode, user config and state automatically live in `$XDG_CONFIG_HOME/quickshellua` and `$XDG_STATE_HOME/quickshellua` (with safe one-time migration from `~/.config/quickshell/settings.json`).

Add the flake input and enable the Home Manager module (and optional NixOS hardware/D-Bus module):

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    quickshellua.url = "github:un11on/QuickShellUA";
  };
}
```

```nix
# Home Manager configuration
{ inputs, ... }: {
  imports = [ inputs.quickshellua.homeManagerModules.default ];

  programs.quickshellua = {
    enable = true;
    systemd.enable = true;
    # Optional: written once only if settings.json does not exist yet
    # initialSettings = { Interface.language = "en"; };
  };
}
```

```nix
# Optional NixOS system configuration (i2c/DDC, input group, Polkit, UPower, power-profiles-daemon)
{ inputs, ... }: {
  imports = [ inputs.quickshellua.nixosModules.default ];

  programs.quickshellua.systemSupport = {
    enable = true;
    users = [ "your-username" ];
  };
}
```

Use the stable `quickshellua-ctl` wrapper in compositor keybinds so bindings never break when `/nix/store` hashes change after upgrades:

```conf
bind = SUPER, D,      exec, quickshellua-ctl call palette toggle
bind = SUPER, S,      exec, quickshellua-ctl call sidebar toggle
bind = SUPER, F1,     exec, quickshellua-ctl call cheatsheet toggle
bind = SUPER, Escape, exec, quickshellua-ctl call power toggle
```

## Diagnostics (`qsua doctor`) & Terminal Visualizer (`wave`)

Run the built-in environment doctor anytime (it also runs automatically at the end of `./install.sh`) to verify Quickshell/Qt6 ABI compatibility, Hyprland sockets, PipeWire-Pulse, System D-Bus services, conflicting daemons, fonts and shaders:

```sh
~/.config/quickshell/bin/qsua doctor
~/.config/quickshell/bin/qsua doctor --json
```

Launch the built-in terminal audio spectrum visualizer from any terminal (automatically linked to `~/.local/bin/wave` and synced with your current QuickShell theme/wallpaper colors):

```sh
wave
wave --style mirror --fps 60
```

## Multi-Compositor Support (`CompositorService`)

QuickShellUA v3 uses a compositor-agnostic `CompositorService` + native Rust `compositor` crate that automatically detects your running Wayland compositor (`QSUA_COMPOSITOR` override → `HYPRLAND_INSTANCE_SIGNATURE` → `NIRI_SOCKET` → `SWAYSOCK` → safe `GenericBackend`) and adapts UI controls via runtime capability flags:

- **Hyprland (`0.45–0.56` Classic & `0.57+` Lua)** — full native integration (`docs/quickshellua.lua`): Lua/classic autodetect, `GlobalShortcut`, `HyprlandFocusGrab`, window screencopy thumbnails, special workspaces, GPU cursor zoom, animation sync, and runtime monitor apply.
- **Sway (`i3-IPC`)** — native binary i3-IPC over `$SWAYSOCK` (`docs/sway.conf`): workspaces (including named), XWayland `window_properties.class` fallback, window geometry for Smart Dodge, fullscreen state, keyboard layouts, and runtime `output` apply.
- **Niri (`JSON IPC + EventStream`)** — native line-delimited JSON over `$NIRI_SOCKET` (`docs/niri.kdl`): stable workspace IDs + per-monitor indices, dynamic capability probing, keyboard layouts, and `config.kdl` keybind cheatsheet parsing.

Ready-to-use keybind configs:
- [docs/quickshellua.lua](docs/quickshellua.lua) — Hyprland 0.57+ Lua module
- [docs/niri.kdl](docs/niri.kdl) — Niri `config.kdl` binds & autostart (with NixOS `quickshellua-ctl` note)
- [docs/sway.conf](docs/sway.conf) — Sway `bindsym` & autostart include (with NixOS `quickshellua-ctl` note)

## Hyprland Keybinds (Shell & Native OSD)

> **Tip:** The full up-to-date list of all QuickShellUA keybinds and Control Center right-click shortcuts is always available directly inside the shell under **Settings → About → Keybinds**.

Example shell overlay bindings for `~/.config/hypr/hyprland.conf`:

```conf
bind = SUPER, S,      exec, quickshell ipc call sidebar toggle
bind = SUPER, L,      exec, quickshell ipc call lock lock
bind = SUPER, Escape, exec, quickshell ipc call power toggle
bind = SUPER, Z,      exec, quickshell ipc call dashboard toggle
bind = SUPER, D,      exec, quickshell ipc call palette toggle
bind = SUPER, C,      exec, quickshell ipc call clipboard toggle
bind = SUPER, A,      exec, quickshell ipc call wallpaper toggle
bind = SUPER, Tab,    exec, quickshell ipc call workspaceoverview toggle
bind = ,      Print,  exec, quickshell ipc call shot open region
bind = SHIFT, Print,  exec, quickshell ipc call shot open screen
bind = SUPER SHIFT, S, exec, quickshell ipc call shot open region
bind = SUPER SHIFT, C, exec, quickshell ipc call shot open picker
bind = SUPER SHIFT, Q, exec, quickshell ipc call shot open qr
```

> **Low-RAM & Hardware-Accelerated Rendering Tip:** `./install.sh` automatically configures `MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=131072` in Hyprland autostart while letting Wayland/EGL select the active hardware GPU natively (avoiding `llvmpipe` software fallback). Heavy overlays (`SidePanel`, `ControlCenter`, `ClipboardManager`, `MediaPlayerPanel`, `AppDock`) are lazy-loaded and unloaded with `gc()` when inactive.

Volume, brightness and keyboard layout changes inside QuickShellUA trigger the native OSD automatically. To connect hardware media, brightness and CapsLock/NumLock keys without background polling, add the snippet from [docs/hyprland-osd-binds.conf](docs/hyprland-osd-binds.conf) to `~/.config/hypr/hyprland.conf`:

```conf
bindel  = , XF86AudioRaiseVolume,  exec, wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+ && quickshell ipc call osd showVolume
bindel  = , XF86AudioLowerVolume,  exec, wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- && quickshell ipc call osd showVolume
bindl   = , XF86AudioMute,         exec, wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && quickshell ipc call osd showVolume
bindl   = , XF86AudioMicMute,      exec, wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && quickshell ipc call osd showMic
bindl   = , F20,                   exec, wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && quickshell ipc call osd showMic
bindel  = , XF86MonBrightnessUp,   exec, quickshell ipc call osd brightnessUp
bindel  = , XF86MonBrightnessDown, exec, quickshell ipc call osd brightnessDown
bindrln = , Caps_Lock,             exec, quickshell ipc call osd showCapsLock
bindrln = , Num_Lock,              exec, quickshell ipc call osd showNumLock
```

> **Note:** If you previously used `swayosd` (`swayosd-server`) or `wob`, disable their `exec-once` and `XF86*` bindings in `hyprland.conf` so two OSD overlays do not appear simultaneously. OSD position, timeout and per-event toggles can be customized in **Settings → Notifications → On-Screen Display (OSD)**.

## Localization

QuickShellUA includes **English** (default) and **Ukrainian** interfaces. Change the language in **Settings → Language** — open windows, panels and settings update immediately without restarting the shell. The choice is saved in `settings.json` under `Interface.language`.

## Documentation and License

- [Licensing and provenance](docs/LICENSING.md) — project materials, external services and license notes.
- [CHANGELOG.md](CHANGELOG.md) — release notes; [install.sh](install.sh), [uninstall.sh](uninstall.sh), [install/get.sh](install/get.sh) — installer entry points (`--help` lists options).

**License:** QuickShellUA is free software licensed under the **GNU General Public License v3.0 only** (`GPL-3.0-only`). See [LICENSE](LICENSE) for the full license text.

---

<p align="center">
  <sub>QuickShellUA · <a href="https://github.com/un11on/QuickShellUA">github.com/un11on/QuickShellUA</a></sub>
</p>
