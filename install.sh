#!/usr/bin/env bash
# QuickShellUA installer. Supports Arch Linux and CachyOS (auto-installs
# quickshell and missing runtime dependencies unless --no-deps is passed).
set -euo pipefail
export LC_ALL=C

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
SRC_DIR=$SCRIPT_DIR
TARGET=""
TARGET_SET=0
STATE_BASE=""
FORCE=0
DRY=0
NO_DEPS=0
NO_NATIVE=0
BUILD_FROM_SOURCE=0
NO_AUTOSTART=0
NO_LAUNCH=0
KEEP_EXISTING_SHELL=0
AUTO_YES=0
STAGE=""
OLD=""
MOVED=0

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# shellcheck source=scripts/lib/target_safety.sh
[ -r "$SCRIPT_DIR/scripts/lib/target_safety.sh" ] || die "Missing scripts/lib/target_safety.sh next to install.sh."
. "$SCRIPT_DIR/scripts/lib/target_safety.sh"

usage() {
    local home_display="${HOME:-<HOME>}"
    local config_display="${XDG_CONFIG_HOME:-$home_display/.config}"
    cat <<EOF
Usage: ./install.sh [--target DIR] [--dry-run] [--force] [--no-deps] [--no-native] [--build-from-source] [--no-autostart] [--no-launch] [--keep-existing-shell] [--yes] [--uninstall]
Installs QuickShellUA source files into ${config_display}/quickshell.
Supports Arch Linux and CachyOS. Automatically installs quickshell and missing
runtime dependencies (Qt6 modules, Hyprland tools, brightnessctl, wireplumber,
fonts) unless --no-deps is passed, and installs the unified native Rust binary
(qsua) by downloading the prebuilt binary from GitHub Releases (or building
from source with cargo if --build-from-source is passed or download fails)
unless --no-native is passed.
Configures ~/.config/hypr/quickshellua.conf (autostart, keybinds, OSD) and
disables conflicting shells/daemons (Caelestia, Waybar, AGS, Hyprpanel, SwayNC,
Dunst, Mako, Hyprpaper, etc.) with backups unless --keep-existing-shell or
--no-autostart is passed (--yes accepts prompts automatically; --uninstall
invokes uninstall.sh and restores disabled Hyprland lines).
EOF
}
while [ $# -gt 0 ]; do
    case "$1" in
        --uninstall)
            shift
            exec "$SCRIPT_DIR/uninstall.sh" "$@"
            ;;
        --target) [ $# -ge 2 ] || die "--target needs a directory"; TARGET="$2"; TARGET_SET=1; shift 2 ;;
        --target=*) TARGET="${1#*=}"; TARGET_SET=1; shift ;;
        --dry-run) DRY=1; shift ;;
        --force) FORCE=1; shift ;;
        --no-deps) NO_DEPS=1; shift ;;
        --no-native) NO_NATIVE=1; shift ;;
        --build-from-source) BUILD_FROM_SOURCE=1; shift ;;
        --no-autostart) NO_AUTOSTART=1; shift ;;
        --no-launch) NO_LAUNCH=1; shift ;;
        --keep-existing-shell) KEEP_EXISTING_SHELL=1; shift ;;
        -y|--yes) AUTO_YES=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done

[ "${EUID:-$(id -u)}" -ne 0 ] || die "Do not run as root. Run as your normal user."
qsua_validate_home
qsua_init_xdg
STATE_BASE=$(qsua_resolve_state_base)
if [ "$TARGET_SET" -eq 1 ]; then
    TARGET=$(qsua_canonicalize_path "$TARGET" "Target")
else
    TARGET=$(qsua_canonicalize_path "$XDG_CONFIG_CANON/quickshell" "Target")
fi
qsua_validate_target_safety "$TARGET" "$SRC_DIR" "$STATE_BASE"

# Distribution check: supported on Arch Linux and CachyOS (and Arch derivatives).
[ -r /etc/os-release ] || die "/etc/os-release not found; cannot determine the distribution."
OS_ID=""; OS_LIKE=""
while IFS='=' read -r key value; do
    value="${value%\"}"; value="${value#\"}"
    case "$key" in
        ID) OS_ID="$value" ;;
        ID_LIKE) OS_LIKE="$value" ;;
    esac
done < <(grep -E '^(ID|ID_LIKE)=' /etc/os-release)
IS_ARCH=0
case " $OS_ID $OS_LIKE " in
    *" arch "*|*" cachyos "*)
        IS_ARCH=1
        say "Distribution: ${OS_ID:-unknown} (Arch-compatible)" ;;
    *)
        warn "Unsupported distribution (${OS_ID:-unknown}). QuickShellUA targets Arch Linux and CachyOS; continuing anyway." ;;
esac
[ -f "$SRC_DIR/shell.qml" ] && [ -f "$SRC_DIR/components/Config.qml" ] || die "Run install.sh from a release tree."

find_aur_helper() {
    if command -v paru >/dev/null 2>&1; then
        printf 'paru\n'
        return 0
    elif command -v yay >/dev/null 2>&1; then
        printf 'yay\n'
        return 0
    fi
    return 1
}

ensure_aur_helper() {
    local helper=""
    if helper=$(find_aur_helper); then
        printf '%s\n' "$helper"
        return 0
    fi
    say "No AUR helper (paru/yay) found. Bootstrapping yay-bin..."
    sudo pacman -S --needed git base-devel || die "Failed to install git and base-devel for yay-bin."
    local tmp_aur=""
    tmp_aur=$(mktemp -d "${TMPDIR:-/tmp}/qsua-yay.XXXXXX")
    if ! git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$tmp_aur/yay-bin"; then
        rm -rf -- "$tmp_aur"
        die "Failed to clone yay-bin from AUR."
    fi
    if ! ( cd "$tmp_aur/yay-bin" && makepkg -si --needed ); then
        rm -rf -- "$tmp_aur"
        die "Failed to build/install yay-bin."
    fi
    rm -rf -- "$tmp_aur"
    helper=$(find_aur_helper) || die "yay-bin installation finished, but yay is still not in PATH."
    printf '%s\n' "$helper"
}

install_quickshell() {
    if command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1; then
        say "quickshell: already installed (skipping)."
        return 0
    fi
    if [ "$DRY" -eq 1 ]; then
        say "Dry run: quickshell is not installed and would be installed automatically."
        return 0
    fi
    if pacman -Si quickshell >/dev/null 2>&1; then
        say "Installing quickshell from pacman repositories..."
        sudo pacman -S --needed quickshell
    elif pacman -Si quickshell-git >/dev/null 2>&1; then
        say "Installing quickshell-git from pacman repositories..."
        sudo pacman -S --needed quickshell-git
    else
        local helper=""
        helper=$(ensure_aur_helper)
        if "$helper" -Si quickshell >/dev/null 2>&1; then
            say "Installing quickshell from AUR via $helper..."
            "$helper" -S --needed quickshell
        else
            say "Installing quickshell-git from AUR via $helper..."
            "$helper" -S --needed quickshell-git
        fi
    fi
    command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1 \
        || die "quickshell is still not available in PATH after installation."
    say "quickshell installed successfully."
}

install_dependencies() {
    local -a CORE_PKGS=(
        hyprland
        qt6-base
        qt6-declarative
        qt6-wayland
        qt6-svg
        qt6-imageformats
        qt6-shadertools
        qt6-5compat
        brightnessctl
        wireplumber
        networkmanager
        bluez
        bluez-utils
        playerctl
        wl-clipboard
        cliphist
        grim
        slurp
        zenity
        jq
        python
        imagemagick
        cava
        power-profiles-daemon
    )

    local -a REPO_MISSING=()
    local -a AUR_MISSING=()
    local skipped=0
    local pkg=""

    for pkg in "${CORE_PKGS[@]}"; do
        if pacman -Q "$pkg" >/dev/null 2>&1; then
            skipped=$((skipped + 1))
        elif pacman -Si "$pkg" >/dev/null 2>&1; then
            REPO_MISSING+=("$pkg")
        else
            AUR_MISSING+=("$pkg")
        fi
    done

    # Nerd Font icons (any of these packages satisfies icon rendering)
    if pacman -Q ttf-jetbrains-mono-nerd >/dev/null 2>&1 \
            || pacman -Q ttf-nerd-fonts-symbols-common >/dev/null 2>&1 \
            || pacman -Q ttf-nerd-fonts-symbols >/dev/null 2>&1; then
        skipped=$((skipped + 1))
    elif pacman -Si ttf-jetbrains-mono-nerd >/dev/null 2>&1; then
        REPO_MISSING+=("ttf-jetbrains-mono-nerd")
    else
        AUR_MISSING+=("ttf-jetbrains-mono-nerd")
    fi

    say "Dependency check: $skipped already installed (skipped)."
    if [ "${#REPO_MISSING[@]}" -eq 0 ] && [ "${#AUR_MISSING[@]}" -eq 0 ]; then
        say "All required packages and fonts are already installed."
        return 0
    fi

    if [ "$DRY" -eq 1 ]; then
        [ "${#REPO_MISSING[@]}" -eq 0 ] || say "Dry run: would install via pacman: ${REPO_MISSING[*]}"
        [ "${#AUR_MISSING[@]}" -eq 0 ] || say "Dry run: would install via AUR: ${AUR_MISSING[*]}"
        return 0
    fi

    if [ "${#REPO_MISSING[@]}" -gt 0 ]; then
        say "Installing missing repository packages: ${REPO_MISSING[*]}"
        sudo pacman -S --needed "${REPO_MISSING[@]}"
    fi

    if [ "${#AUR_MISSING[@]}" -gt 0 ]; then
        local helper=""
        helper=$(ensure_aur_helper)
        say "Installing missing AUR packages via $helper: ${AUR_MISSING[*]}"
        "$helper" -S --needed "${AUR_MISSING[@]}"
    fi
}

if [ "$NO_DEPS" -eq 1 ]; then
    say "Skipping automatic dependency installation (--no-deps)."
    command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1 \
        || die "quickshell is not installed (re-run without --no-deps to install automatically)."
    command -v hyprctl >/dev/null 2>&1 \
        || die "hyprctl is not installed (Hyprland is required)."
elif [ "$IS_ARCH" -eq 1 ] && command -v pacman >/dev/null 2>&1; then
    install_quickshell
    install_dependencies
    if [ "$DRY" -eq 0 ]; then
        command -v hyprctl >/dev/null 2>&1 || die "hyprctl is not installed (Hyprland is required)."
    fi
else
    warn "Non-Arch distribution or pacman not found; skipping automatic package installation."
    command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1 || die "quickshell is not installed (required)."
    command -v hyprctl >/dev/null 2>&1 || die "hyprctl is not installed (Hyprland is required)."
fi

if [ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    say "Wayland/Hyprland session detected."
else
    warn "No Wayland/Hyprland session detected in this shell; installation can continue."
fi

# Optional tools. Missing tools never block installation; affected features
# show an unavailable state or fall back to alternative commands in the UI.
OPTIONAL_MISSING=()
check_optional() {
    command -v "$1" >/dev/null 2>&1 || OPTIONAL_MISSING+=("$1 — $2")
}
check_optional python3 "Command Palette applications and System Monitor packages tab"
check_optional nmcli "Wi-Fi menu (NetworkManager)"
check_optional wpctl "PipeWire volume/microphone keybinds and audio device switching (wireplumber)"
check_optional pactl "per-stream audio routing"
check_optional pavucontrol "open system audio settings from the popup"
check_optional brightnessctl "display brightness control and OSD"
check_optional powerprofilesctl "power profile OSD indicator (power-profiles-daemon)"
check_optional cava "Audio Visualizer widget and Wave lyrics style"
check_optional cliphist "Clipboard Manager history"
check_optional wl-copy "Clipboard Manager copy"
check_optional wl-paste "cliphist watchers for capture"
check_optional socat "live updates in Workspace Overview widget"
check_optional hyprpaper "wallpaper backend (via hyprctl hyprpaper)"
check_optional magick "Wallpaper Studio previews/scaling and image checks"
check_optional ffprobe "embedded lyrics tags in local audio files"
check_optional checkupdates "faster package update check (falls back to pacman -Qu)"
check_optional paru "AUR packages in System Monitor → Packages"
check_optional yay "AUR packages in System Monitor → Packages"
check_optional flatpak "Flatpak packages in System Monitor → Packages"
check_optional pkexec "graphical Polkit elevation for package actions"
check_optional smartctl "SMART disk health in System Monitor"
check_optional sensors "temperature sensors in System Monitor"
check_optional nvidia-smi "NVIDIA GPU telemetry"
check_optional intel_gpu_top "Intel GPU usage telemetry"
if [ "${#OPTIONAL_MISSING[@]}" -gt 0 ]; then
    say "Optional dependencies not found (features degrade gracefully; nothing is installed automatically):"
    for item in "${OPTIONAL_MISSING[@]}"; do printf '    - %s\n' "$item"; done
else
    say "All optional tools checked by the installer are available."
fi

# Warn about external OSD daemons that may conflict with QuickShellUA's native OSD.
if pgrep -x swayosd-server >/dev/null 2>&1 || pgrep -x wob >/dev/null 2>&1; then
    warn "An external OSD daemon (swayosd-server or wob) is currently running."
    warn "If you bind QuickShellUA native OSD keys, disable swayosd-server/wob in hyprland.conf to avoid duplicate OSD popups."
elif command -v swayosd-server >/dev/null 2>&1 || command -v wob >/dev/null 2>&1; then
    say "Note: swayosd/wob detected on the system. Disable its autostart/binds in hyprland.conf if using QuickShellUA native OSD."
fi

# Project files only. Runtime state and repository metadata are excluded.
list_files() {
    ( cd "$SRC_DIR" && find . \( -path './.git' -o -path './.git/*' \) -prune -o -type f -print | sed 's|^\./||' | sort | while IFS= read -r f; do
        case "$f" in
            install.sh|uninstall.sh|.quickshellua-manifest|README.md|.gitignore|.gitattributes|.github/*|docs/*|assets/*|scripts/*|native/*|bin/*) ;;
            settings.json|widgets.json|widgets.json.bak|palette.json|ai_secrets.json|ai_secrets.json.tmp|widget-notes-*.txt|widget-tasks-*.json|widget-cava-*.conf) ;;
            *.bak*|*.orig|*.rej|*~|*.pyc|*.pyo|__pycache__/*|*/__pycache__/*) ;;
            *) printf '%s\n' "$f" ;;
        esac
    done )
}
mapfile -t FILES < <(list_files)
[ "${#FILES[@]}" -gt 0 ] || die "No project files found."

STATE="absent"; OWN=0
if [ -L "$TARGET" ]; then die "Target is a symlink: $TARGET"; fi
if [ -e "$TARGET" ] && [ ! -d "$TARGET" ]; then die "Target exists and is not a directory: $TARGET"; fi
if [ -d "$TARGET" ]; then
    [ -z "$(find "$TARGET" -mindepth 1 -maxdepth 1 -print -quit)" ] && STATE="empty" || STATE="occupied"
    if [ -f "$TARGET/.quickshellua-manifest" ] && head -n1 "$TARGET/.quickshellua-manifest" | grep -q '^# QuickShellUA manifest'; then
        OWN=1
    elif [ -f "$TARGET/shell.qml" ] && [ -f "$TARGET/components/Config.qml" ] \
            && grep -q 'target: "clipboard"' "$TARGET/shell.qml" 2>/dev/null \
            && grep -q 'target: "workspaceoverview"' "$TARGET/shell.qml" 2>/dev/null; then
        # Legacy QuickShellUA installation created before the manifest existed.
        OWN=1
        warn "Existing QuickShellUA installation has no manifest; updating and preserving runtime data."
    elif [ -n "$(find "$TARGET" -mindepth 1 -maxdepth 1 -print -quit)" ]; then
        # Reinstall after uninstall: only known QuickShellUA runtime files remain.
        RUNTIME_ONLY=1
        while IFS= read -r -d '' p; do
            b=$(basename -- "$p")
            case "$b" in
                settings.json|widgets.json|widgets.json.bak|palette.json|ai_secrets.json|ai_secrets.json.tmp|widget-notes-*.txt|widget-tasks-*.json|widget-cava-*.conf) ;;
                *) RUNTIME_ONLY=0; break ;;
            esac
        done < <(find "$TARGET" -mindepth 1 -maxdepth 1 -print0)
        if [ "$RUNTIME_ONLY" -eq 1 ]; then
            OWN=1
            warn "Existing QuickShellUA runtime data without application files; installing and preserving user data."
        fi
    fi
fi
say "Source: $SRC_DIR"
say "Target: $TARGET ($STATE; QuickShellUA=$OWN)"
if [ "$STATE" = "occupied" ] && [ "$OWN" -eq 0 ] && [ "$FORCE" -eq 0 ]; then
    die "Target contains a non-QuickShellUA configuration. Re-run with --force to back it up and replace it."
fi
if [ "$DRY" -eq 1 ]; then
    say "Dry run: ${#FILES[@]} project files would be installed. No changes made."
    exit 0
fi

mkdir -p -- "$(dirname -- "$TARGET")"
qsua_recheck_target "$TARGET"
STAGE=$(mktemp -d "$(dirname -- "$TARGET")/.quickshellua-stage.XXXXXX")
cleanup() {
    [ -z "$STAGE" ] || [ ! -d "$STAGE" ] || rm -rf -- "$STAGE"
    if [ "$MOVED" -eq 1 ] && [ ! -e "$TARGET" ] && [ -n "$OLD" ] && [ -d "$OLD" ]; then mv -- "$OLD" "$TARGET" 2>/dev/null || true; fi
}
trap cleanup EXIT

# Preserve existing user data / unknown files only for an owned installation.
if [ "$OWN" -eq 1 ]; then cp -a -- "$TARGET/." "$STAGE/"; fi
for rel in "${FILES[@]}"; do
    qsua_validate_rel_path "$rel" "Project file"
    if bad=$(qsua_first_symlink_parent "$STAGE" "$rel"); then
        die "Refusing to write through symlinked directory inside target: $bad"
    fi
    dest="$STAGE/$rel"; mkdir -p -- "$(dirname -- "$dest")"
    [ ! -L "$dest" ] || rm -f -- "$dest"
    cp -p -- "$SRC_DIR/$rel" "$dest"; chmod 644 -- "$dest"
done
{
    printf '# QuickShellUA manifest v1\n'
    for rel in "${FILES[@]}"; do printf '%s  %s\n' "$(sha256sum -- "$STAGE/$rel" | awk '{print $1}')" "$rel"; done
} > "$STAGE/.quickshellua-manifest"
chmod 644 "$STAGE/.quickshellua-manifest"

if [ -d "$TARGET" ] && [ "$STATE" != "empty" ]; then
    [ "$OWN" -eq 1 ] || [ "$FORCE" -eq 1 ] || die "Refusing to replace $TARGET"
    mkdir -p -- "$STATE_BASE"
    chmod 700 -- "$STATE_BASE" 2>/dev/null || true
    OLD=$(mktemp -d "$STATE_BASE/install-$(date +%Y%m%d-%H%M%S).XXXXXX")
    mv -- "$TARGET" "$OLD/quickshell" || die "Could not back up existing target"
    OLD="$OLD/quickshell"; MOVED=1
    say "Existing target backed up to: $OLD"
elif [ "$STATE" = "empty" ]; then rmdir -- "$TARGET"; fi

if ! mv -- "$STAGE" "$TARGET"; then die "Could not activate staged installation"; fi
STAGE=""; MOVED=0
say "Installed ${#FILES[@]} project files."

ask_yes_no() {
    local prompt=$1
    if [ "$AUTO_YES" -eq 1 ]; then
        return 0
    fi
    if [ ! -t 0 ] && [ ! -r /dev/tty ]; then
        return 1
    fi
    local reply=""
    if [ -t 0 ]; then
        printf '==> %s [Y/n] ' "$prompt"
        IFS= read -r reply || return 1
    else
        printf '==> %s [Y/n] ' "$prompt" >/dev/tty
        IFS= read -r reply </dev/tty || return 1
    fi
    case "$reply" in
        ""|[yY]|[yY][eE][sS]) return 0 ;;
        *) return 1 ;;
    esac
}

cleanup_legacy_native_bins() {
    # Remove legacy split binaries from older QuickShellUA versions
    rm -f -- \
        "$TARGET/bin/wall-ctl" \
        "$TARGET/bin/sysmon-d" \
        "$TARGET/bin/search-ctl" \
        "$TARGET/bin/ctrl-d" \
        "$TARGET/bin/media-d" \
        "$TARGET/bin/hypr-d"
}

install_wave_symlink() {
    local local_bin="$HOME/.local/bin"
    mkdir -p -- "$local_bin"
    ln -sf -- "$TARGET/bin/qsua" "$local_bin/wave"
    say "Installed terminal visualizer command: $local_bin/wave"
    case ":${PATH:-}:" in
        *":$local_bin:"*) ;;
        *) say "Tip: add ~/.local/bin to PATH (e.g. export PATH=\"\$HOME/.local/bin:\$PATH\") to run 'wave' anywhere." ;;
    esac
}

download_prebuilt_qsua() {
    local arch
    arch=$(uname -m 2>/dev/null || printf 'unknown')
    if [ "$arch" != "x86_64" ]; then
        say "Architecture is $arch (prebuilt binary is x86_64); falling back to local build."
        return 1
    fi
    if ! command -v curl >/dev/null 2>&1; then
        say "curl not found; falling back to local build."
        return 1
    fi

    local base_url="https://github.com/un11on/QuickShellUA/releases/latest/download"
    local dl_dir="/tmp/quickshellua-dl"
    rm -rf -- "$dl_dir"
    mkdir -p -- "$dl_dir"

    say "Downloading prebuilt native binary (qsua-linux-x86_64) from GitHub Releases..."
    if ! curl -fsSL --connect-timeout 10 --max-time 60 \
        -o "$dl_dir/qsua-linux-x86_64" \
        "$base_url/qsua-linux-x86_64"; then
        rm -rf -- "$dl_dir"
        warn "Could not download prebuilt qsua binary; falling back to local cargo build."
        return 1
    fi

    if curl -fsSL --connect-timeout 10 --max-time 30 \
        -o "$dl_dir/SHA256SUMS.txt" \
        "$base_url/SHA256SUMS.txt" 2>/dev/null; then
        if command -v sha256sum >/dev/null 2>&1; then
            if ! (cd "$dl_dir" && sha256sum -c SHA256SUMS.txt >/dev/null 2>&1); then
                rm -rf -- "$dl_dir"
                warn "Checksum verification failed for downloaded qsua binary; falling back to local cargo build."
                return 1
            fi
            say "SHA256 checksum verified."
        fi
    fi

    chmod 755 -- "$dl_dir/qsua-linux-x86_64"
    if ! "$dl_dir/qsua-linux-x86_64" --version >/dev/null 2>&1; then
        rm -rf -- "$dl_dir"
        warn "Downloaded qsua binary failed compatibility test (e.g. glibc mismatch); falling back to local cargo build."
        return 1
    fi

    mkdir -p -- "$TARGET/bin"
    install -m 755 -- "$dl_dir/qsua-linux-x86_64" "$TARGET/bin/qsua"
    cleanup_legacy_native_bins
    install_wave_symlink
    rm -rf -- "$dl_dir"
    say "Installed prebuilt unified native backend: $TARGET/bin/qsua (no Rust toolchain required)"
    return 0
}

build_native_backends() {
    local ws_manifest="$SRC_DIR/native/Cargo.toml"
    if [ "$NO_NATIVE" -eq 1 ]; then
        say "Skipping native Rust backend qsua (--no-native); built-in fallbacks will be used."
        return 0
    fi

    if [ "$BUILD_FROM_SOURCE" -eq 0 ]; then
        if download_prebuilt_qsua; then
            return 0
        fi
    else
        say "Building qsua from source (--build-from-source)."
    fi

    if [ ! -f "$ws_manifest" ]; then
        return 0
    fi

    if ! command -v cargo >/dev/null 2>&1; then
        if [ "$NO_DEPS" -eq 1 ] || [ "$IS_ARCH" -eq 0 ] || ! command -v pacman >/dev/null 2>&1; then
            say "cargo not found; skipping native Rust backend (qsua). Built-in fallbacks will be used."
            return 0
        fi
        say "Optional unified native Rust binary (qsua) powers wallpaper scanning + WCAG palettes, /proc monitoring, app/clipboard search + launcher, System D-Bus (Wi-Fi/Bluetooth/Power/Brightness), PipeWire-Pulse + MPRIS + 5-source Lyrics, Hyprland UNIX-socket IPC, and environment diagnostics (qsua doctor)."
        if ask_yes_no "cargo is not installed. Install rust via pacman and build qsua?"; then
            if ! sudo pacman -S --needed rust; then
                warn "Failed to install rust; continuing without native backend (built-in fallbacks will be used)."
                return 0
            fi
        else
            say "Skipping native Rust backend; built-in fallbacks will be used without loss of functionality."
            return 0
        fi
    fi

    if ! command -v cargo >/dev/null 2>&1; then
        warn "cargo still not in PATH; continuing without native backend (built-in fallbacks will be used)."
        return 0
    fi

    local build_dir="/tmp/quickshellua-native-target"
    rm -rf -- "$build_dir"
    mkdir -p -- "$TARGET/bin"

    say "Building unified native Rust binary (qsua) in $build_dir..."
    if CARGO_TARGET_DIR="$build_dir" cargo build --release --manifest-path "$ws_manifest" -p qsua; then
        if [ -f "$build_dir/release/qsua" ]; then
            install -m 755 -- "$build_dir/release/qsua" "$TARGET/bin/qsua"
            cleanup_legacy_native_bins
            install_wave_symlink
            say "Installed unified native backend: $TARGET/bin/qsua"
        else
            warn "qsua binary not found after build; built-in fallbacks will be used."
        fi
    else
        warn "qsua build failed (offline or toolchain issue); continuing with built-in fallbacks."
    fi

    rm -rf -- "$build_dir"
}

build_native_backends

build_quickshell_env_prefix() {
    local env_prefix="MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=131072"
    # On hybrid-GPU laptops (Intel/AMD iGPU + NVIDIA dGPU), keep QuickShell on Mesa EGL
    # so the discrete NVIDIA GPU stays in D3cold sleep. Never set on NVIDIA-only desktops.
    if [ -f /usr/share/glvnd/egl_vendor.d/50_mesa.json ]; then
        local has_igpu=0 has_nvidia=0 vfile="" vendor=""
        for vfile in /sys/bus/pci/devices/*/vendor; do
            [ -r "$vfile" ] || continue
            IFS= read -r vendor < "$vfile" || continue
            case "$vendor" in
                0x8086|0x1002) has_igpu=1 ;;
                0x10de) has_nvidia=1 ;;
            esac
        done
        if [ "$has_igpu" -eq 1 ] && [ "$has_nvidia" -eq 1 ]; then
            env_prefix="__EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json $env_prefix"
        fi
    fi
    printf '%s\n' "$env_prefix"
}

check_backlight_permissions() {
    local has_bl=0 can_write=0 bl=""
    for bl in /sys/class/backlight/*/brightness; do
        [ -e "$bl" ] || continue
        has_bl=1
        if [ -w "$bl" ]; then
            can_write=1
            break
        fi
    done
    [ "$has_bl" -eq 1 ] || return 0
    if [ "$can_write" -eq 1 ]; then
        return 0
    fi
    if command -v brightnessctl >/dev/null 2>&1 && brightnessctl -q set +0% >/dev/null 2>&1; then
        return 0
    fi
    local cur_user="${USER:-$(id -un)}"
    if id -nG "$cur_user" 2>/dev/null | grep -qw video; then
        warn "Backlight device exists, but brightness write test failed. Log out and back in if you were just added to the 'video' group."
        return 0
    fi
    warn "Current user ($cur_user) cannot adjust display brightness directly and is not in the 'video' group."
    if [ "$DRY" -eq 1 ]; then
        say "Dry run: would offer to run: sudo usermod -aG video $cur_user"
        return 0
    fi
    if ask_yes_no "Add '$cur_user' to the 'video' group so brightness keys and OSD work reliably?"; then
        if sudo usermod -aG video "$cur_user"; then
            say "Added '$cur_user' to the 'video' group (takes full effect after next login)."
        else
            warn "Could not add '$cur_user' to 'video'. Run manually: sudo usermod -aG video $cur_user"
        fi
    else
        say "Hint: if brightness keys do not respond, run: sudo usermod -aG video $cur_user"
    fi
}

disable_conflicting_user_services() {
    if [ "$KEEP_EXISTING_SHELL" -eq 1 ]; then
        say "Keeping existing shell services (--keep-existing-shell)."
        return 0
    fi
    command -v systemctl >/dev/null 2>&1 || return 0

    local pattern='(caelestia|noctalia|dms|quickshell|waybar|ags|hyprpanel|swaync|dunst|mako|hyprpaper)'
    local -a matched_units=()
    local unit=""

    while IFS= read -r unit; do
        [ -n "$unit" ] || continue
        # Skip bare template definitions like quickshell@.service (only concrete/instantiated units)
        case "$unit" in
            *@.service) continue ;;
        esac
        matched_units+=("$unit")
    done < <(
        {
            systemctl --user list-unit-files --no-legend --no-pager --type=service 2>/dev/null | awk '{print $1}'
            systemctl --user list-units --state=running,activating --no-legend --no-pager --type=service 2>/dev/null | awk '{print $1}'
        } | grep -iE "$pattern" | sort -u
    )

    local disabled=()
    for unit in "${matched_units[@]}"; do
        if systemctl --user is-active --quiet "$unit" 2>/dev/null \
                || systemctl --user is-enabled --quiet "$unit" 2>/dev/null; then
            if [ "$DRY" -eq 1 ]; then
                disabled+=("$unit")
            else
                systemctl --user disable --now "$unit" >/dev/null 2>&1 || true
                systemctl --user stop "$unit" >/dev/null 2>&1 || true
                disabled+=("$unit")
            fi
        fi
    done
    if [ "${#disabled[@]}" -gt 0 ]; then
        if [ "$DRY" -eq 1 ]; then
            say "Dry run: would disable conflicting systemd user units: ${disabled[*]}"
        else
            say "Disabled & stopped conflicting systemd user units: ${disabled[*]}"
        fi
    fi
}

disable_conflicting_xdg_autostart() {
    if [ "$KEEP_EXISTING_SHELL" -eq 1 ]; then
        return 0
    fi
    local autostart_dir="$XDG_CONFIG_CANON/autostart"
    [ -d "$autostart_dir" ] || return 0

    local backup_dir="$STATE_BASE/autostart-disabled"
    local pattern='(caelestia|noctalia|dms|quickshell|qs[[:space:]]+-c|waybar|ags|astal|hyprpanel|swaync|dunst|mako|eww|hyprpaper|swww-daemon)'
    local moved=()
    local f="" bn="" exec_line=""

    for f in "$autostart_dir"/*.desktop; do
        [ -f "$f" ] || continue
        bn=$(basename -- "$f")
        exec_line=$(grep -i '^Exec=' "$f" 2>/dev/null || true)
        # Never disable a desktop entry pointing to our own shell.qml
        case "$exec_line" in
            *"$TARGET/shell.qml"*) continue ;;
        esac
        if printf '%s\n%s\n' "$bn" "$exec_line" | grep -iqE "$pattern"; then
            if [ "$DRY" -eq 1 ]; then
                moved+=("$bn")
            else
                mkdir -p -- "$backup_dir"
                chmod 700 -- "$STATE_BASE" 2>/dev/null || true
                mv -- "$f" "$backup_dir/$bn"
                moved+=("$bn")
            fi
        fi
    done

    if [ "${#moved[@]}" -gt 0 ]; then
        if [ "$DRY" -eq 1 ]; then
            say "Dry run: would move conflicting XDG autostart entries to $backup_dir: ${moved[*]}"
        else
            say "Disabled conflicting XDG autostart entries (backed up in $backup_dir): ${moved[*]}"
        fi
    fi
}

stop_conflicting_processes() {
    local include_own_qs="${1:-0}"
    if [ "$KEEP_EXISTING_SHELL" -eq 1 ] && [ "$include_own_qs" -eq 0 ]; then
        return 0
    fi
    local -a CONFLICT_PROCS=(
        caelestia
        dms
        noctalia-shell
        noctalia
        waybar
        ags
        astal
        hyprpanel
        swaync
        dunst
        mako
        eww
        hyprpaper
        swww-daemon
        ironbar
        ashell
        swaybar
        yambar
        fnott
    )
    local stopped=()
    local proc=""
    if [ "$KEEP_EXISTING_SHELL" -eq 0 ]; then
        for proc in "${CONFLICT_PROCS[@]}"; do
            if pgrep -x "$proc" >/dev/null 2>&1; then
                pkill -x "$proc" 2>/dev/null || true
                stopped+=("$proc")
            fi
        done
        if pgrep -f 'gjs.*(ags|hyprpanel)' >/dev/null 2>&1; then
            pkill -f 'gjs.*(ags|hyprpanel)' 2>/dev/null || true
            stopped+=("gjs(ags/hyprpanel)")
        fi
        # Stop ALL foreign qs/quickshell instances via /proc/[0-9]*/cmdline
        local pdir="" pid="" comm="" cmd=""
        for pdir in /proc/[0-9]*; do
            pid="${pdir#/proc/}"
            [ "$pid" != "$$" ] || continue
            [ -r "$pdir/comm" ] && [ -r "$pdir/cmdline" ] || continue
            IFS= read -r comm < "$pdir/comm" 2>/dev/null || continue
            case "$comm" in
                quickshell|qs|quickshell-*) ;;
                *) continue ;;
            esac
            cmd=$(tr '\0' ' ' < "$pdir/cmdline" 2>/dev/null || true)
            case "$cmd" in
                *"$TARGET/shell.qml"*)
                    if [ "$include_own_qs" -eq 1 ]; then
                        kill "$pid" 2>/dev/null || true
                        stopped+=("quickshell(previous)")
                    fi
                    ;;
                *)
                    kill "$pid" 2>/dev/null || true
                    stopped+=("${comm}(foreign:${pid})")
                    ;;
            esac
        done
    elif [ "$include_own_qs" -eq 1 ]; then
        if pgrep -f "$TARGET/shell.qml" >/dev/null 2>&1; then
            pkill -f "$TARGET/shell.qml" 2>/dev/null || true
            stopped+=("quickshell(previous)")
        fi
    fi
    if [ "${#stopped[@]}" -gt 0 ]; then
        say "Stopped conflicting/previous processes: ${stopped[*]}"
    fi
}

configure_hyprland_lua() {
    local hypr_dir="$XDG_CONFIG_CANON/hypr"
    local main_lua="$hypr_dir/hyprland.lua"
    local qsua_lua="$hypr_dir/quickshellua.lua"

    local env_prefix=""
    env_prefix=$(build_quickshell_env_prefix)

    local lua_shell_expr='(os.getenv("HOME") or "") .. "/.config/quickshell/shell.qml"'
    if [ "$TARGET" != "$XDG_CONFIG_CANON/quickshell" ]; then
        lua_shell_expr=$(printf '"%s/shell.qml"' "$TARGET")
    fi

    mkdir -p -- "$hypr_dir"

    # 1. Generate idempotent ~/.config/hypr/quickshellua.lua
    cat > "$qsua_lua" <<EOF
-- ============================================================================
-- QuickShellUA — Managed Hyprland Lua Module (autostart, keybinds, OSD)
-- Generated by QuickShellUA install.sh. Safe to re-run; loaded at the very
-- end of ~/.config/hypr/hyprland.lua via:
--   pcall(require, "quickshellua") -- [QuickShellUA]
-- ============================================================================

local shell_path = $lua_shell_expr
local ipc = 'quickshell ipc -p "' .. shell_path .. '" call '
local env_prefix = "$env_prefix"

local function qsua_bind(key, cmd, opts)
    pcall(hl.unbind, key)
    if opts then
        hl.bind(key, hl.dsp.exec_cmd(cmd), opts)
    else
        hl.bind(key, hl.dsp.exec_cmd(cmd))
    end
end

-- --- Autostart (once on Hyprland start) ---
hl.on("hyprland.start", function()
    hl.exec_cmd('pgrep -x quickshell >/dev/null || env ' .. env_prefix .. ' quickshell -p "' .. shell_path .. '"')
end)

-- --- Shell Keybinds ---
qsua_bind("SUPER + D",      ipc .. "palette toggle")
qsua_bind("SUPER + S",      ipc .. "sidebar toggle")
qsua_bind("SUPER + A",      ipc .. "wallpaper toggle")
qsua_bind("SUPER + V",      ipc .. "clipboard toggle")
qsua_bind("SUPER + C",      ipc .. "dashboard toggle")
qsua_bind("SUPER + Escape", ipc .. "power toggle")
qsua_bind("SUPER + L",      ipc .. "lock lock")
qsua_bind("SUPER + Tab",    ipc .. "workspaceoverview toggle")

-- --- Native OSD: Audio Output (PipeWire / WirePlumber, overdrive up to 150%) ---
qsua_bind("XF86AudioRaiseVolume", "wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+ && " .. ipc .. "osd showVolume", { repeating = true, locked = true })
qsua_bind("XF86AudioLowerVolume", "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- && " .. ipc .. "osd showVolume",        { repeating = true, locked = true })
qsua_bind("XF86AudioMute",        "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && " .. ipc .. "osd showVolume",       { locked = true })

-- --- Native OSD: Microphone Mute (XF86AudioMicMute + F20 fallback) ---
qsua_bind("XF86AudioMicMute",     "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && " .. ipc .. "osd showMic",        { locked = true })
qsua_bind("F20",                  "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && " .. ipc .. "osd showMic",        { locked = true })

-- --- Native OSD: Display Brightness (AMD / Intel / NVIDIA / ACPI via brightnessctl) ---
qsua_bind("XF86MonBrightnessUp",   "brightnessctl set 5%+ && " .. ipc .. "osd showBrightness", { repeating = true, locked = true })
qsua_bind("XF86MonBrightnessDown", "brightnessctl set 5%- && " .. ipc .. "osd showBrightness", { repeating = true, locked = true })

-- --- Native OSD: CapsLock & NumLock (release + short delay for kernel LED update) ---
qsua_bind("Caps_Lock", "sh -c 'sleep 0.06 && " .. ipc .. "osd showCapsLock'", { release = true, locked = true, non_consuming = true, ignore_mods = true })
qsua_bind("Num_Lock",  "sh -c 'sleep 0.06 && " .. ipc .. "osd showNumLock'",  { release = true, locked = true, non_consuming = true, ignore_mods = true })
EOF

    if command -v luac >/dev/null 2>&1; then
        if ! luac -p "$qsua_lua" >/dev/null 2>&1; then
            warn "Syntax check failed for generated $qsua_lua"
        fi
    fi

    # 2. Scan ~/.config/hypr/**/*.lua to comment conflicting exec_cmd lines with
    #    Lua '-- [disabled by QuickShellUA] ' (never '#'!) and place
    #    `pcall(require, "quickshellua") -- [QuickShellUA]` at the VERY END of hyprland.lua.
    python3 - "$hypr_dir" "$main_lua" "$qsua_lua" "$KEEP_EXISTING_SHELL" <<'PYEOF'
import os, re, shutil, subprocess, sys

hypr_dir = os.path.abspath(sys.argv[1])
main_lua = os.path.abspath(sys.argv[2])
qsua_lua = os.path.abspath(sys.argv[3])
keep_existing = sys.argv[4] == "1"
has_luac = shutil.which("luac") is not None

# Match single-line Lua command launches only (never block headers like hl.on(...) or end))
lua_exec_re = re.compile(
    r"^\s*(?:hl\.exec_cmd|exec_cmd|os\.execute)\s*\(.*(?:"
    r"\b(?:caelestia|waybar|ags|astal|hyprpanel|swaync|dunst|mako|eww|"
    r"hyprpaper|swww-daemon|ironbar|ashell|swaybar|yambar|fnott|noctalia|dms)\b"
    r"|\bqs\s+-c\s+\S+"
    r"|\bquickshell\s+-c\s+\S+"
    r"|\bquickshell\b.*shell\.qml"
    r").*\)\s*(?:--.*)?$",
    re.IGNORECASE,
)
require_qsua_re = re.compile(
    r"^\s*(?:pcall\s*\(\s*require\s*,\s*[\"']quickshellua[\"']\s*\)|require\s*\(?\s*[\"']quickshellua[\"']\s*\)?)\s*(?:--.*)?$"
)
require_line = 'pcall(require, "quickshellua") -- [QuickShellUA]\n'

def check_lua_syntax(path):
    if not has_luac:
        return True
    res = subprocess.run(["luac", "-p", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return res.returncode == 0

lua_files = []
for root_dir, _dirs, files in os.walk(hypr_dir):
    for name in sorted(files):
        if not name.endswith(".lua"):
            continue
        fp = os.path.abspath(os.path.join(root_dir, name))
        if fp == qsua_lua:
            continue
        lua_files.append(fp)

modified_files = []
commented_items = []
reverted_files = []

if not keep_existing:
    for p in lua_files:
        try:
            with open(p, "r", encoding="utf-8", errors="replace") as f:
                orig_lines = f.readlines()
        except OSError:
            continue

        new_lines = []
        changed = False
        file_commented = []
        for line in orig_lines:
            stripped = line.lstrip()
            if not stripped.startswith("--") and lua_exec_re.match(line):
                new_lines.append("-- [disabled by QuickShellUA] " + line)
                file_commented.append((p, line.strip()))
                changed = True
            else:
                new_lines.append(line)

        if changed:
            bak = p + ".quickshellua.bak"
            if not os.path.exists(bak):
                shutil.copy2(p, bak)
            with open(p, "w", encoding="utf-8") as f:
                f.writelines(new_lines)
            if not check_lua_syntax(p):
                shutil.copy2(bak, p)
                reverted_files.append(p)
            else:
                modified_files.append(p)
                commented_items.extend(file_commented)

# Ensure `pcall(require, "quickshellua") -- [QuickShellUA]` is at the VERY END of hyprland.lua
try:
    with open(main_lua, "r", encoding="utf-8", errors="replace") as f:
        main_lines = f.readlines()
except OSError:
    main_lines = []

cleaned = []
for line in main_lines:
    if require_qsua_re.match(line):
        continue
    cleaned.append(line)

while cleaned and cleaned[-1].strip() == "":
    cleaned.pop()

if cleaned and cleaned[-1].strip().startswith("-- QuickShellUA"):
    cleaned.pop()
    while cleaned and cleaned[-1].strip() == "":
        cleaned.pop()

if cleaned and not cleaned[-1].endswith("\n"):
    cleaned[-1] += "\n"

desired_tail = [
    "\n",
    "-- QuickShellUA (keep at the end so unbind/bind override defaults)\n",
    require_line,
]
final_lines = cleaned + desired_tail

if final_lines != main_lines:
    bak = main_lua + ".quickshellua.bak"
    if not os.path.exists(bak):
        shutil.copy2(main_lua, bak)
    with open(main_lua, "w", encoding="utf-8") as f:
        f.writelines(final_lines)
    if not check_lua_syntax(main_lua):
        shutil.copy2(bak, main_lua)
        reverted_files.append(main_lua)
    elif main_lua not in modified_files:
        modified_files.append(main_lua)

print("GENERATED:" + qsua_lua)
if modified_files:
    print("MODIFIED:" + "|".join(modified_files))
for fp, txt in commented_items:
    print("DISABLED:" + fp + "::" + txt)
for fp in reverted_files:
    print("REVERTED:" + fp)
PYEOF
}

configure_hyprland_autostart() {
    local hypr_dir="$XDG_CONFIG_CANON/hypr"
    local main_lua="$hypr_dir/hyprland.lua"
    local main_conf="$hypr_dir/hyprland.conf"
    local qsua_conf="$hypr_dir/quickshellua.conf"

    # Priority 1: Native Lua config (Hyprland 0.57+)
    if [ -f "$main_lua" ]; then
        configure_hyprland_lua
        return 0
    fi

    # Priority 2: Legacy hyprland.conf (Hyprland <= 0.56) — only if hyprland.lua is absent
    if [ ! -f "$main_conf" ]; then
        say "No $main_lua or $main_conf found; skipping Hyprland config setup."
        return 0
    fi

    # Literal '~' is intentional: written directly into Hyprland config (expanded by Hyprland).
    # shellcheck disable=SC2088
    local exec_path="~/.config/quickshell/shell.qml"
    local abs_exec_path="$TARGET/shell.qml"
    if [ "$TARGET" != "$XDG_CONFIG_CANON/quickshell" ]; then
        exec_path="$TARGET/shell.qml"
    fi

    local env_prefix=""
    env_prefix=$(build_quickshell_env_prefix)

    mkdir -p -- "$hypr_dir"

    # 1. Generate idempotent ~/.config/hypr/quickshellua.conf
    cat > "$qsua_conf" <<EOF
# ============================================================================
# QuickShellUA — Managed Hyprland Integration (autostart, keybinds, OSD)
# Generated by QuickShellUA install.sh. Safe to re-run; sourced at the very
# end of ~/.config/hypr/hyprland.conf so unbind + bind cleanly override
# Caelestia / CachyOS / Arch defaults.
# ============================================================================

\$qsua_ipc = quickshell ipc -p $exec_path call

# --- Autostart ---
exec-once = env $env_prefix quickshell -p $exec_path

# --- Shell Keybinds ---
unbind = SUPER, D
unbind = SUPER, S
unbind = SUPER, A
unbind = SUPER, V
unbind = SUPER, C
unbind = SUPER, ESCAPE
unbind = SUPER, L
unbind = SUPER, TAB

bind = SUPER, D,      exec, \$qsua_ipc palette toggle
bind = SUPER, S,      exec, \$qsua_ipc sidebar toggle
bind = SUPER, A,      exec, \$qsua_ipc wallpaper toggle
bind = SUPER, V,      exec, \$qsua_ipc clipboard toggle
bind = SUPER, C,      exec, \$qsua_ipc dashboard toggle
bind = SUPER, ESCAPE, exec, \$qsua_ipc power toggle
bind = SUPER, L,      exec, \$qsua_ipc lock lock
bind = SUPER, TAB,    exec, \$qsua_ipc workspaceoverview toggle

# --- Native OSD: Audio Output (PipeWire / WirePlumber, overdrive up to 150%) ---
unbind = , XF86AudioRaiseVolume
unbind = , XF86AudioLowerVolume
unbind = , XF86AudioMute

bindel = , XF86AudioRaiseVolume, exec, wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+ && \$qsua_ipc osd showVolume
bindel = , XF86AudioLowerVolume, exec, wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- && \$qsua_ipc osd showVolume
bindl  = , XF86AudioMute,        exec, wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && \$qsua_ipc osd showVolume

# --- Native OSD: Microphone Mute (XF86AudioMicMute + F20 fallback) ---
unbind = , XF86AudioMicMute
unbind = , F20

bindl  = , XF86AudioMicMute,     exec, wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && \$qsua_ipc osd showMic
bindl  = , F20,                  exec, wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && \$qsua_ipc osd showMic

# --- Native OSD: Display Brightness (AMD / Intel / NVIDIA / ACPI via brightnessctl) ---
unbind = , XF86MonBrightnessUp
unbind = , XF86MonBrightnessDown

bindel = , XF86MonBrightnessUp,   exec, brightnessctl set 5%+ && \$qsua_ipc osd showBrightness
bindel = , XF86MonBrightnessDown, exec, brightnessctl set 5%- && \$qsua_ipc osd showBrightness

# --- Native OSD: CapsLock & NumLock (short delay so kernel/Hyprland updates LED state) ---
unbind = , Caps_Lock
unbind = , Num_Lock

bindr  = , Caps_Lock, exec, sh -c 'sleep 0.06 && quickshell ipc -p "$abs_exec_path" call osd showCapsLock'
bindr  = , Num_Lock,  exec, sh -c 'sleep 0.06 && quickshell ipc -p "$abs_exec_path" call osd showNumLock'
EOF

    # 2. Scan ~/.config/hypr/**/*.conf to comment conflicting exec/exec-once lines
    #    (unless --keep-existing-shell) and ensure `source = ~/.config/hypr/quickshellua.conf`
    #    is placed at the VERY END of hyprland.conf.
    # Literal '~' is intentional for Hyprland source line.
    # shellcheck disable=SC2088
    local source_line="source = ~/.config/hypr/quickshellua.conf"
    if [ "$hypr_dir" != "$HOME/.config/hypr" ]; then
        source_line="source = $qsua_conf"
    fi

    python3 - "$hypr_dir" "$main_conf" "$qsua_conf" "$source_line" "$KEEP_EXISTING_SHELL" <<'PYEOF'
import os, re, shutil, sys

hypr_dir = os.path.abspath(sys.argv[1])
main_conf = os.path.abspath(sys.argv[2])
qsua_conf = os.path.abspath(sys.argv[3])
source_line = sys.argv[4]
keep_existing = sys.argv[5] == "1"

conflict_re = re.compile(
    r"^\s*exec(?:-once)?\s*=.*(?:"
    r"\b(?:caelestia|waybar|ags|astal|hyprpanel|swaync|dunst|mako|eww|"
    r"hyprpaper|swww-daemon|ironbar|ashell|swaybar|yambar|fnott|noctalia|dms)\b"
    r"|\bqs\s+-c\s+\S+"
    r"|\bquickshell\s+-c\s+\S+"
    r")",
    re.IGNORECASE,
)
source_qsua_re = re.compile(r"^\s*source\s*=\s*.*quickshellua\.conf\s*(?:#.*)?$", re.IGNORECASE)
legacy_qs_re = re.compile(r"^\s*exec(?:-once)?\s*=.*\bquickshell\b.*shell\.qml", re.IGNORECASE)

conf_files = []
for root_dir, _dirs, files in os.walk(hypr_dir):
    for name in sorted(files):
        if not name.endswith(".conf"):
            continue
        fp = os.path.abspath(os.path.join(root_dir, name))
        if fp == qsua_conf:
            continue
        conf_files.append(fp)

modified_files = []
commented_items = []

if not keep_existing:
    for p in conf_files:
        try:
            with open(p, "r", encoding="utf-8", errors="replace") as f:
                orig_lines = f.readlines()
        except OSError:
            continue

        new_lines = []
        changed = False
        for line in orig_lines:
            stripped = line.lstrip()
            if not stripped.startswith("#") and (conflict_re.match(line) or legacy_qs_re.match(line)):
                new_lines.append("# [disabled by QuickShellUA] " + line)
                commented_items.append((p, line.strip()))
                changed = True
            else:
                new_lines.append(line)

        if changed:
            bak = p + ".quickshellua.bak"
            if not os.path.exists(bak):
                shutil.copy2(p, bak)
            with open(p, "w", encoding="utf-8") as f:
                f.writelines(new_lines)
            modified_files.append(p)

# Ensure `source = ~/.config/hypr/quickshellua.conf` is at the VERY END of hyprland.conf
try:
    with open(main_conf, "r", encoding="utf-8", errors="replace") as f:
        main_lines = f.readlines()
except OSError:
    main_lines = []

cleaned = []
removed_any = False
for line in main_lines:
    if source_qsua_re.match(line):
        removed_any = True
        continue
    cleaned.append(line)

# Trim trailing blank lines cleanly before appending at the very end
while cleaned and cleaned[-1].strip() == "":
    cleaned.pop()

if cleaned and not cleaned[-1].endswith("\n"):
    cleaned[-1] += "\n"

desired_tail = ["\n", "# QuickShellUA (keep at the end so unbind/bind override defaults)\n", source_line + "\n"]
# Avoid duplicating our own comment header if already right above
if cleaned and cleaned[-1].strip().startswith("# QuickShellUA"):
    cleaned.pop()
    while cleaned and cleaned[-1].strip() == "":
        cleaned.pop()
    if cleaned and not cleaned[-1].endswith("\n"):
        cleaned[-1] += "\n"

final_lines = cleaned + desired_tail
if final_lines != main_lines:
    bak = main_conf + ".quickshellua.bak"
    if not os.path.exists(bak):
        shutil.copy2(main_conf, bak)
    with open(main_conf, "w", encoding="utf-8") as f:
        f.writelines(final_lines)
    if main_conf not in modified_files:
        modified_files.append(main_conf)

print("GENERATED:" + qsua_conf)
if modified_files:
    print("MODIFIED:" + "|".join(modified_files))
for fp, txt in commented_items:
    print("DISABLED:" + fp + "::" + txt)
PYEOF
}

launch_quickshell_now() {
    disable_conflicting_user_services
    stop_conflicting_processes 1
    sleep 0.4

    local env_prefix=""
    env_prefix=$(build_quickshell_env_prefix)

    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && command -v hyprctl >/dev/null 2>&1; then
        say "Reloading Hyprland configuration (hyprctl reload)..."
        hyprctl reload >/dev/null 2>&1 || warn "hyprctl reload returned non-zero (continuing)."
        sleep 0.3
        if hyprctl dispatch exec "env $env_prefix quickshell -p \"$TARGET/shell.qml\"" >/dev/null 2>&1; then
            say "QuickShellUA launched via Hyprland."
            return 0
        fi
    fi

    # shellcheck disable=SC2086
    nohup env $env_prefix quickshell -p "$TARGET/shell.qml" >/dev/null 2>&1 </dev/null &
    disown 2>/dev/null || true
    say "QuickShellUA launched in the background."
}

check_backlight_permissions

if [ "$NO_AUTOSTART" -eq 0 ]; then
    if [ -f "$XDG_CONFIG_CANON/hypr/hyprland.lua" ] || [ -f "$XDG_CONFIG_CANON/hypr/hyprland.conf" ]; then
        if ask_yes_no "Configure QuickShellUA in Hyprland (quickshellua.lua / legacy .conf: autostart, keybinds, OSD) and disable conflicting shells/daemons?"; then
            disable_conflicting_user_services
            disable_conflicting_xdg_autostart
            while IFS= read -r line; do
                case "$line" in
                    GENERATED:*)
                        say "Generated Hyprland config: ${line#GENERATED:}"
                        ;;
                    MODIFIED:*)
                        IFS='|' read -ra mfiles <<< "${line#MODIFIED:}"
                        say "Updated Hyprland config files (backups saved as *.quickshellua.bak):"
                        for mf in "${mfiles[@]}"; do printf '    - %s\n' "$mf"; done
                        ;;
                    DISABLED:*)
                        printf '    - commented out: %s\n' "${line#DISABLED:}"
                        ;;
                    REVERTED:*)
                        warn "Lua syntax check failed after patching; restored backup for: ${line#REVERTED:}"
                        ;;
                    *)
                        [ -z "$line" ] || printf '%s\n' "$line"
                        ;;
                esac
            done < <(configure_hyprland_autostart)
        fi
    fi
fi

if [ "$NO_LAUNCH" -eq 0 ]; then
    if ask_yes_no "Stop conflicting shells/daemons, reload Hyprland, and launch QuickShellUA now?"; then
        launch_quickshell_now
    fi
fi

say "Start: quickshell -p \"$TARGET/shell.qml\""
say "Hyprland module: ~/.config/hypr/quickshellua.lua (Super+D palette, Super+S sidebar, Super+A wallpaper, Super+V clipboard, Super+C dashboard, Super+Esc power, Super+L lock, Super+Tab overview + full Fn/CapsLock/NumLock OSD)"

if [ -x "$TARGET/bin/qsua" ]; then
    say "Running environment diagnostics (qsua doctor)..."
    "$TARGET/bin/qsua" doctor || true
fi
