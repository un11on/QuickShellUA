# QuickShellUA

**A customizable desktop shell for Hyprland, built with Quickshell.**

![Platform](https://img.shields.io/badge/platform-Hyprland%20%2F%20Wayland-111827?style=flat-square)
![Quickshell](https://img.shields.io/badge/Quickshell-0.3.2-0891b2?style=flat-square)
![Languages](https://img.shields.io/badge/interface-English%20%7C%20Ukrainian-0ea5e9?style=flat-square)
![License](https://img.shields.io/badge/license-not%20specified-6b7280?style=flat-square)

<p align="center">
  <img src="assets/screenshots/control-center-home.png" alt="QuickShellUA Control Center home screen on Hyprland" width="86%">
</p>

## Screenshots

### Control Center

<p align="center">
  <img src="assets/screenshots/photo_2026-12-23_15-23-45.jpg" alt="QuickShellUA Control Center monitoring tab" width="74%">
</p>

### System Monitor

<p align="center">
  <img src="assets/screenshots/system-monitor-disks.jpg" alt="QuickShellUA System Monitor disks tab" width="49%">
  <img src="assets/screenshots/system-monitor-graphics.jpg" alt="QuickShellUA System Monitor graphics tab" width="49%">
</p>

### Appearance and Widgets

<p align="center">
  <img src="assets/screenshots/settings-appearance.jpg" alt="QuickShellUA Appearance settings and theme library" width="49%">
  <img src="assets/screenshots/widgets-catalog.jpg" alt="QuickShellUA widget catalog" width="49%">
</p>

### Interface Language

<p align="center">
  <img src="assets/screenshots/interface-language.jpg" alt="QuickShellUA interface language settings" width="70%">
</p>

## Features

- **Customizable Top Bar and Dashboard Popup** — modular bar zones with **Islands** and **Solid** bar styles, workspaces with automatic `DesktopEntries` app icon resolution, media, network, audio, right-click quick popups from Control Center and quick controls.
- **Power Overlay (`Super + Esc`)** — lazy-loaded, blur-free power menu with keyboard navigation (`←/→`, `1–5`, `Enter`, `Esc`), live system uptime, instant Lock, and a 5-second cancellable countdown for Suspend, Reboot, Shutdown and Logout.
- **Native On-Screen Display (OSD)** — click-through Wayland layer-shell overlay on the focused Hyprland monitor for output volume (including >100% overdrive and mute), microphone, screen brightness (auto-detecting laptop `eDP`/`LVDS`/`DSI`/`raw` backlights), keyboard layout changes, CapsLock/NumLock, and power profiles (`power-saver`, `balanced`, `performance`).
- **Control Center and Settings** — scrollable sidebar navigation covering system monitor, appearance, panel, media player, notifications & OSD, keyboard, displays, cursor, wallpapers, widgets, animations, language and an **About** page with QuickShellUA update checks, **Screenshot Mode** (keep windows and popups open during `slurp`/`hyprshot`), and a built-in **Keybinds** reference.
- **Cursor Manager** — discover, preview, install and apply cursor themes with configurable size.
- **Update Checker** — checks only QuickShellUA stable releases through the official GitHub API; updates are never downloaded or installed automatically.
- **Command Palette and QuickLauncher** — fast search for applications, windows and shell actions.
- **Notification Center** — built-in notification daemon with history, Do Not Disturb, actions and toast styles.
- **Clipboard Manager** — searchable `cliphist` history with text and image filters.
- **Workspace Overview** — full-screen workspace switcher with window previews.
- **System Monitor + Native Rust Daemon (`sysmon-d`)** — CPU, GPU (hybrid dGPU sleep-aware), memory, network, battery and storage information, plus a package manager. Backed by a lightweight zero-spawn Rust daemon (`sysmon-d`) reading `/proc` and `/sys` directly over NDJSON stdio with smart sleep modes (`mode full`, `mode bar`, and `pause` at 0% idle CPU) and automatic fallback.
- **Display Manager** — monitor layout, resolution, refresh rate, scaling and orientation with rollback confirmation.
- **Minimalist Wallpaper Studio + Native Rust Backend (`wall-ctl`)** — compact blur-free carousel overlay to browse, preview and apply wallpapers per monitor, backed by a multi-threaded Rust CLI (`wall-ctl`) for instant cached scanning and thumbnail generation (with a reliable Wayland folder picker via `zenity` / `kdialog` / `yad` and editable path input). `./install.sh` builds both native Rust backends (`wall-ctl` + `sysmon-d`) automatically when `cargo` is present, offers to install `rust` once if missing, and falls back gracefully if skipped.
- **Audio, MPRIS and Lyrics** — audio controls, media player popup and Lyrics 2.0 with synced lyrics.
- **Keyboard Layouts** — XKB layout switching, bar indicator and hotkey management.
- **Widgets and Customization** — desktop widgets, themes, gradients, visual effects and animations.
- **Local AI** — optional sidebar for OpenAI-compatible local endpoints such as LM Studio.
- **Ukrainian and English Interface** — switch languages instantly without restarting the shell.

## Requirements

- **Arch Linux or CachyOS** (or Arch derivatives) with **Hyprland** on Wayland.
- `./install.sh` automatically checks for **Quickshell**, Qt 6 modules, Nerd Font icons and runtime utilities (`hyprpaper`, `brightnessctl`, `wireplumber`, `networkmanager`, `bluez-utils`, `playerctl`, `wl-clipboard`, `cliphist`, `grim`, `slurp`, `zenity`, `jq`, `python`, `imagemagick`, `cava`, `power-profiles-daemon`), skips anything already installed, and installs only what is missing via `pacman` / `paru` / `yay` (bootstrapping `yay-bin` if no AUR helper is present).
- **Optional helpers** — `pavucontrol`, `flatpak`, `smartmontools`, `lm_sensors`, `nvidia-utils`, `intel-gpu-tools`, `ffprobe` (features without an optional helper degrade gracefully).

## Installation

Run as your normal user — not as root (`sudo` is used only when missing packages need to be installed):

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
1. **Configure Hyprland autostart** (`hyprland.conf` / sourced `autostart.conf`), automatically backing up modified files (`*.quickshellua.bak`), commenting out conflicting bars (`waybar`, `hyprpanel`, `eww`, `ags`, `ironbar`, `ashell`, etc.) and notification daemons (`mako`, `dunst`, `swaync`, `fnott`), and adding `exec-once = quickshell -p ~/.config/quickshell/shell.qml`.
2. **Stop conflicting bars/daemons and launch QuickShellUA immediately** detached from the terminal.

The default install target is the standard Quickshell config directory, and existing user settings and widgets are preserved on updates. Run `./install.sh --help` for `--target`, `--dry-run`, `--force`, `--no-deps`, `--no-native`, `--no-autostart`, `--no-launch` and `--yes` options. To remove the shell while keeping your data, run `./uninstall.sh`.

## Hyprland Keybinds (Shell & Native OSD)

> **Tip:** The full up-to-date list of all QuickShellUA keybinds and Control Center right-click shortcuts is always available directly inside the shell under **Settings → About → Keybinds**.

Example shell overlay bindings for `~/.config/hypr/hyprland.conf`:

```conf
bind = SUPER, Escape, exec, quickshell ipc call power toggle
bind = SUPER, Z,      exec, quickshell ipc call dashboard toggle
bind = SUPER, D,      exec, quickshell ipc call palette toggle
bind = SUPER, C,      exec, quickshell ipc call clipboard toggle
bind = SUPER, A,      exec, quickshell ipc call wallpaper toggle
bind = SUPER, Tab,    exec, quickshell ipc call workspaceoverview toggle
```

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
- [install.sh](install.sh) and [uninstall.sh](uninstall.sh) — run with `--help` for available options.

**License:** no `LICENSE` file has been added yet and no license has been selected. The source is publicly available, but reuse and redistribution are not licensed until the project owner adds a license.

---

<p align="center">
  <sub>QuickShellUA · <a href="https://github.com/un11on/QuickShellUA">github.com/un11on/QuickShellUA</a></sub>
</p>
