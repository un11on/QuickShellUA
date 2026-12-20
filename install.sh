#!/usr/bin/env bash
# QuickShellUA installer. User-level install; never installs packages.
set -euo pipefail
export LC_ALL=C

SRC_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
TARGET="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell"
STATE_BASE="${XDG_STATE_HOME:-$HOME/.local/state}/quickshellua/backups"
FORCE=0
DRY=0
STAGE=""
OLD=""
MOVED=0

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: ./install.sh [--target DIR] [--dry-run] [--force]
Installs QuickShellUA source files into ${XDG_CONFIG_HOME:-$HOME/.config}/quickshell.
Supports Arch Linux and CachyOS. Runtime user data is never copied from the
source tree and is preserved when updating QuickShellUA. Requires quickshell
and hyprctl; optional tools are reported but never installed automatically.
EOF
}
while [ $# -gt 0 ]; do
    case "$1" in
        --target) [ $# -ge 2 ] || die "--target needs a directory"; TARGET="$2"; shift 2 ;;
        --target=*) TARGET="${1#*=}"; shift ;;
        --dry-run) DRY=1; shift ;;
        --force) FORCE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done

[ "${EUID:-$(id -u)}" -ne 0 ] || die "Do not run as root. Run as your normal user."
[ -n "${HOME:-}" ] && [ -d "$HOME" ] || die "HOME is not set."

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
case " $OS_ID $OS_LIKE " in
    *" arch "*|*" cachyos "*)
        say "Distribution: ${OS_ID:-unknown} (Arch-compatible)" ;;
    *)
        warn "Unsupported distribution (${OS_ID:-unknown}). QuickShellUA targets Arch Linux and CachyOS; continuing anyway." ;;
esac
case "$TARGET" in "~") TARGET="$HOME" ;; "~/"*) TARGET="$HOME/${TARGET#\~/}" ;; esac
case "$TARGET" in /*) ;; *) die "Target must be an absolute path" ;; esac
while [ "$TARGET" != "/" ] && [ "${TARGET%/}" != "$TARGET" ]; do TARGET="${TARGET%/}"; done
case "$TARGET" in /|"$HOME"|"$HOME/.config"|"$HOME/.local"|"$HOME/.local/share"|"$HOME/.local/state") die "Unsafe target: $TARGET" ;; esac
[ "$TARGET" != "$SRC_DIR" ] || die "Refusing to install onto the source tree."
[ -f "$SRC_DIR/shell.qml" ] && [ -f "$SRC_DIR/components/Config.qml" ] || die "Run install.sh from a release tree."

command -v quickshell >/dev/null 2>&1 || die "quickshell is not installed (required)."
command -v hyprctl >/dev/null 2>&1 || die "hyprctl is not installed (Hyprland is required)."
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
check_optional wpctl "audio default-device switching fallback (PipeWire)"
check_optional pactl "per-stream audio routing"
check_optional pavucontrol "open system audio settings from the popup"
check_optional brightnessctl "display brightness control"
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
STAGE=$(mktemp -d "$(dirname -- "$TARGET")/.quickshellua-stage.XXXXXX")
cleanup() {
    [ -z "$STAGE" ] || [ ! -d "$STAGE" ] || rm -rf -- "$STAGE"
    if [ "$MOVED" -eq 1 ] && [ ! -e "$TARGET" ] && [ -n "$OLD" ] && [ -d "$OLD" ]; then mv -- "$OLD" "$TARGET" 2>/dev/null || true; fi
}
trap cleanup EXIT

# Preserve existing user data / unknown files only for an owned installation.
if [ "$OWN" -eq 1 ]; then cp -a -- "$TARGET/." "$STAGE/"; fi
for rel in "${FILES[@]}"; do
    dest="$STAGE/$rel"; mkdir -p -- "$(dirname -- "$dest")"; cp -p -- "$SRC_DIR/$rel" "$dest"; chmod 644 -- "$dest"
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
