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
  <img src="assets/screenshots/control-center-monitoring.jpg" alt="QuickShellUA Control Center monitoring tab" width="74%">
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

- **Customizable Top Bar and Dashboard** — modular bar zones, workspaces, media, network, audio and quick controls.
- **Main Dashboard** — separate card-based overview with configurable layout, tasks, weather, media, system, network, storage and battery cards.
- **Control Center and Settings** — dashboard, system monitor, appearance, panel, media player, notifications, keyboard, displays, cursor, wallpapers, widgets, animations, language and an About page with QuickShellUA update checks.
- **Cursor Manager** — discover, preview, install and apply cursor themes with configurable size.
- **Update Checker** — checks only QuickShellUA stable releases through the official GitHub API; updates are never downloaded or installed automatically.
- **Command Palette and QuickLauncher** — fast search for applications, windows and shell actions.
- **Notification Center** — built-in notification daemon with history, Do Not Disturb, actions and toast styles.
- **Clipboard Manager** — searchable `cliphist` history with text and image filters.
- **Workspace Overview** — full-screen workspace switcher with window previews.
- **System Monitor** — CPU, GPU, memory, network, battery and storage information, plus a package manager.
- **Display Manager** — monitor layout, resolution, refresh rate, scaling and orientation with rollback confirmation.
- **Wallpaper Studio** — browse, preview and apply wallpapers per monitor.
- **Audio, MPRIS and Lyrics** — audio controls, media player popup and Lyrics 2.0 with synced lyrics.
- **Keyboard Layouts** — XKB layout switching, bar indicator and hotkey management.
- **Widgets and Customization** — desktop widgets, themes, gradients, visual effects and animations.
- **Local AI** — optional sidebar for OpenAI-compatible local endpoints such as LM Studio.
- **Ukrainian and English Interface** — switch languages instantly without restarting the shell.

## Requirements

- **Arch Linux or CachyOS** with **Hyprland** on Wayland.
- **Quickshell 0.3.2+** and Qt 6, plus `hyprctl`, Bash and standard coreutils.
- **Optional integrations** — NetworkManager, PipeWire audio tools, `brightnessctl`, `cliphist`/`wl-clipboard`, `hyprpaper`, ImageMagick, `cava`, `ffprobe`, Python 3, package/AUR/Flatpak helpers, hardware monitoring tools and a Nerd Font.

The installer only checks optional tools and reports what is missing; it never installs packages. Features without an optional dependency degrade gracefully.

## Installation

Run as your normal user — not as root.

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

The default install target is the standard Quickshell config directory, and existing user settings and widgets are preserved on updates. Run `./install.sh --help` for `--target`, `--dry-run` and `--force` options. To remove the shell while keeping your data, run `./uninstall.sh`.

## Localization

QuickShellUA includes **Ukrainian** (default) and **English** interfaces. Change the language in **Settings → Language** — open windows, panels and settings update immediately without restarting the shell. The choice is saved in `settings.json` under `Interface.language`.

## Documentation and License

- [Licensing and provenance](docs/LICENSING.md) — project materials, external services and license notes.
- [install.sh](install.sh) and [uninstall.sh](uninstall.sh) — run with `--help` for available options.

**License:** no `LICENSE` file has been added yet and no license has been selected. The source is publicly available, but reuse and redistribution are not licensed until the project owner adds a license.

---

<p align="center">
  <sub>QuickShellUA · <a href="https://github.com/un11on/QuickShellUA">github.com/un11on/QuickShellUA</a></sub>
</p>
