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
Usage: ./install.sh [--target DIR] [--dry-run] [--force] [--no-deps]
Installs QuickShellUA source files into ${config_display}/quickshell.
Supports Arch Linux and CachyOS. Automatically installs quickshell and missing
runtime dependencies (Qt6 modules, Hyprland tools, fonts) unless --no-deps is
passed. Runtime user data is never copied from the source tree and is
preserved when updating QuickShellUA.
EOF
}
while [ $# -gt 0 ]; do
    case "$1" in
        --target) [ $# -ge 2 ] || die "--target needs a directory"; TARGET="$2"; TARGET_SET=1; shift 2 ;;
        --target=*) TARGET="${1#*=}"; TARGET_SET=1; shift ;;
        --dry-run) DRY=1; shift ;;
        --force) FORCE=1; shift ;;
        --no-deps) NO_DEPS=1; shift ;;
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
        hyprpaper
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
            install.sh|uninstall.sh|.quickshellua-manifest|README.md|.gitignore|docs/*|assets/*|scripts/*) ;;
            settings.json|widgets.json|widgets.json.bak|palette.json|widget-notes-*.txt|widget-tasks-*.json|widget-cava-*.conf) ;;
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
                settings.json|widgets.json|widgets.json.bak|palette.json|widget-notes-*.txt|widget-tasks-*.json|widget-cava-*.conf) ;;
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
say "Start: quickshell -p \"$TARGET/shell.qml\""
say "Add to Hyprland: exec-once = quickshell -p \"$TARGET/shell.qml\""
say "Optional Hyprland OSD keybinds (volume, mic, brightness, CapsLock/NumLock): see docs/hyprland-osd-binds.conf"
