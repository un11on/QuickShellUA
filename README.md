<p align="center">
  <img src="assets/obriy-banner.webp" alt="Obriy — Linux Desktop Shell" width="100%">
</p>

<p align="center">
  <b>Minimalist Wayland desktop shell for Hyprland, Sway &amp; Niri — built with Quickshell &amp; Rust.</b>
</p>

<p align="center">
  <a href="https://un11on.github.io/Obriy/"><img src="https://img.shields.io/badge/Website%20%2F%20Docs-Obriy-1d4ed8?style=for-the-badge&logo=readthedocs&logoColor=white" alt="Website / Docs"></a>
  <a href="https://github.com/un11on/Obriy/releases/latest"><img src="https://img.shields.io/github/v/release/un11on/Obriy?style=for-the-badge&color=0057B7&labelColor=1e293b" alt="Latest Release"></a>
  <a href="https://github.com/un11on/Obriy/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/un11on/Obriy/ci.yml?style=for-the-badge&label=CI%20%2F%20Clippy&labelColor=1e293b" alt="CI / Clippy"></a>
  <img src="https://img.shields.io/badge/Hyprland%20%7C%20Sway%20%7C%20Niri-06b6d4?style=for-the-badge&logo=wayland&logoColor=white" alt="Hyprland | Sway | Niri">
</p>
<p align="center">
  <img src="https://img.shields.io/badge/Rust-ea580c?style=for-the-badge&logo=rust&logoColor=white" alt="Rust">
  <img src="https://img.shields.io/badge/QML%20%2F%20Qt6-41cd52?style=for-the-badge&logo=qt&logoColor=white" alt="QML / Qt6">
  <img src="https://img.shields.io/badge/NixOS%20Flake-5277c3?style=for-the-badge&logo=nixos&logoColor=white" alt="NixOS Flake">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0--only-f59e0b?style=for-the-badge&labelColor=1e293b" alt="GPL-3.0-only License"></a>
</p>

## Screenshots

<p align="center">
  <img src="assets/screenshots/hero.webp" alt="Obriy desktop with top bar, bottom app dock, desktop widgets, live audio visualizer, synced lyrics and QR / Dev Toolbox side panel" width="100%">
</p>

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="assets/screenshots/wallpaper-studio.webp" alt="Obriy Wallpaper Studio carousel with per-monitor targeting and Colors from wallpaper extraction" width="100%">
      <br>
      <sub><b>Wallpaper Studio</b> — instant carousel with per-monitor targeting and one-click Colors from wallpaper palettes.</sub>
    </td>
    <td width="50%" valign="top">
      <img src="assets/screenshots/control-center.webp" alt="Obriy Control Center popup with Wi-Fi, Bluetooth battery, microphone, Do Not Disturb, volume and brightness controls" width="100%">
      <br>
      <sub><b>Control Center</b> — quick toggles, Bluetooth battery, volume &amp; brightness sliders, calendar, monitoring and power tools.</sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td width="33.3%" valign="top">
      <img src="assets/screenshots/appearance-studio.webp" alt="Obriy Appearance Studio showing built-in light and dark theme library with Dragon Scale active" width="100%">
      <br>
      <sub><b>Appearance Studio</b> — built-in light and dark theme library, custom colors, gradients, shaders and seasonal themes.</sub>
    </td>
    <td width="33.3%" valign="top">
      <img src="assets/screenshots/panel-builder.webp" alt="Obriy Panel &amp; Workspace Layout &amp; Style constructor with Islands/Solid styles, four screen edges and auto-contrast" width="100%">
      <br>
      <sub><b>Panel Builder</b> — Islands/Solid bar styles, all four screen edges, auto-contrast for bar &amp; dock, and modular zones.</sub>
    </td>
    <td width="33.3%" valign="top">
      <img src="assets/screenshots/displays.webp" alt="Obriy Displays manager showing visual multi-monitor workspace layout with refresh rates and fractional scaling" width="100%">
      <br>
      <sub><b>Display Manager</b> — drag-and-drop multi-monitor layout, refresh rates, fractional scaling and safe rollback.</sub>
    </td>
  </tr>
</table>

## Installation

### Quick install (Arch / CachyOS / Fedora / openSUSE / Void)

```sh
curl -fsSL https://raw.githubusercontent.com/un11on/Obriy/main/install/get.sh | bash
```

Or clone and install manually:

```sh
git clone https://github.com/un11on/Obriy.git
cd Obriy
./install.sh
```

### NixOS / Home Manager (Flake)

```nix
# flake.nix
inputs.obriy.url = "github:un11on/Obriy";

# Home Manager
{ inputs, ... }: {
  imports = [ inputs.obriy.homeManagerModules.default ];
  programs.quickshellua = { enable = true; systemd.enable = true; };
}
```

## Keybinds

| Shortcut | Action |
| :--- | :--- |
| `Super + C` | Clipboard |
| `Super + D` | App Launcher |
| `Super + A` | Wallpapers |
| `Super + S` | Side Panel (Weather, Notes, Timer, QR / Dev) |
| `Super + Z` | Control Center |
| `Super + X` | Toggle Desktop Icons |
| `Super + 1..9, 0` / `Super + Shift + 1..9, 0` | Switch / move window to workspace 1..10 |
| `Super + Tab` / `Alt + Tab` (+ `Shift`) | Next / previous workspace |
| `Super + L` / `Super + Esc` / `Super + F1` | Lock / Power / Hotkey Cheatsheet |
| `Print` / `Super + Shift + S, C, Q, R` | Screenshot / Color Picker / QR / Record |

**Keybind configs:** [Hyprland](docs/quickshellua.lua) · [Niri](docs/niri.kdl) · [Sway](docs/sway.conf) · [Changelog](CHANGELOG.md) · [License](LICENSE)
