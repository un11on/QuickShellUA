#!/usr/bin/env bash
# QuickShellUA installer.
# Supports full automatic dependency setup on Arch Linux / CachyOS / EndeavourOS
# and structured cross-distro preflight guidance on Fedora / Debian / Ubuntu / openSUSE.
set -euo pipefail
export LC_ALL=C

# Support direct pipe execution (`curl -fsSL https://raw.githubusercontent.com/un11on/Obriy/main/install.sh | bash`)
# by downloading the latest `main` archive into a temp dir and running install.sh from it.
if [ -z "${BASH_SOURCE[0]:-}" ] || [ "${BASH_SOURCE[0]}" = "-" ] || [ ! -f "${BASH_SOURCE[0]}" ]; then
    _obriy_repo="${OBRIY_REPO:-un11on/Obriy}"
    _obriy_branch="${OBRIY_BRANCH:-main}"
    if [[ ! "$_obriy_branch" =~ ^[0-9A-Za-z._/-]+$ || "$_obriy_branch" == *".."* || "$_obriy_branch" == /* ]]; then
        printf 'ERROR: Invalid branch name: %s\n' "$_obriy_branch" >&2
        exit 1
    fi
    for _cmd in curl tar mktemp find; do
        command -v "$_cmd" >/dev/null 2>&1 || { printf 'ERROR: Required command not found: %s\n' "$_cmd" >&2; exit 1; }
    done
    _obriy_tmp=$(mktemp -d "${TMPDIR:-/tmp}/obriy-install.XXXXXX")
    _obriy_pipe_cleanup() {
        if [ -n "${_obriy_tmp:-}" ] && [ -d "$_obriy_tmp" ]; then
            rm -rf -- "$_obriy_tmp"
        fi
        _obriy_tmp=""
    }
    trap _obriy_pipe_cleanup EXIT INT TERM
    _obriy_url="https://github.com/${_obriy_repo}/archive/refs/heads/${_obriy_branch}.tar.gz"
    printf '==> Obriy direct bootstrap (branch: %s)\n' "$_obriy_branch"
    printf '==> Downloading %s...\n' "$_obriy_url"
    curl -fsSL --connect-timeout 10 --max-time 180 --retry 3 --speed-limit 1024 --speed-time 30 \
        -o "$_obriy_tmp/obriy.tar.gz" "$_obriy_url" \
        || { printf 'ERROR: Failed to download %s\n' "$_obriy_url" >&2; exit 1; }
    tar -xzf "$_obriy_tmp/obriy.tar.gz" -C "$_obriy_tmp" \
        || { printf 'ERROR: Failed to extract Obriy archive\n' >&2; exit 1; }
    _obriy_entry=$(find "$_obriy_tmp" -mindepth 2 -maxdepth 2 -name 'install.sh' -type f -print 2>/dev/null | head -n1 || true)
    [ -n "$_obriy_entry" ] || { printf 'ERROR: Downloaded archive does not contain install.sh\n' >&2; exit 1; }
    _obriy_noninteractive=0
    for _arg in "$@"; do
        case "$_arg" in
            -y|--yes|--dry-run) _obriy_noninteractive=1 ;;
        esac
    done
    _obriy_rc=0
    if [ "$_obriy_noninteractive" -eq 0 ] && [ ! -t 0 ] && [ -r /dev/tty ] && ( : </dev/tty ) 2>/dev/null; then
        bash "$_obriy_entry" "$@" </dev/tty || _obriy_rc=$?
    else
        bash "$_obriy_entry" "$@" || _obriy_rc=$?
    fi
    _obriy_pipe_cleanup
    exit "$_obriy_rc"
fi

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
SRC_DIR=$SCRIPT_DIR
TARGET=""
TARGET_SET=0
STATE_BASE=""
STATE_DIR=""
LOCK_FILE=""
LOCK_HELD=0
LOCK_WAIT_SECS="${QSUA_LOCK_WAIT_SECS:-30}"
APP_VERSION=""
FORCE=0
DRY=0
NO_DEPS=0
NO_NATIVE=0
BUILD_FROM_SOURCE=0
NO_AUTOSTART=0
NO_HYPR_BINDS=0
NO_LAUNCH=0
NO_CONFLICTS=0
AUTO_YES=0
ROLLBACK=0

STAGE=""
OLD=""
MOVED=0
IS_UPGRADE=0
SUDO_KEEPALIVE_PID=""
TEMP_DIRS=()

INIT_SYSTEM="generic"
PICTURES_DIR=""

FAILED_PKGS=()
INSTALLED_SUMMARY=()
SKIPPED_SUMMARY=()

QSUA_MODE="absent"
QSUA_SHA256=""

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

curl_fetch() {
    local max_time=$1 out=$2 url=$3
    shift 3
    curl -fsSL --connect-timeout 10 --max-time "$max_time" \
        --retry 3 --speed-limit 1024 --speed-time 30 \
        "$@" -o "$out" "$url"
}

detect_init_system() {
    if [ -d /run/systemd/system ] || command -v systemctl >/dev/null 2>&1; then
        printf 'systemd\n'
    elif command -v openrc-init >/dev/null 2>&1 || [ -d /run/openrc ]; then
        printf 'openrc\n'
    elif command -v dinit >/dev/null 2>&1 || [ -d /etc/dinit.d ]; then
        printf 'dinit\n'
    elif command -v runit >/dev/null 2>&1 || [ -d /run/runit ]; then
        printf 'runit\n'
    else
        printf 'generic\n'
    fi
}

detect_pictures_dir() {
    local pics=""
    if command -v xdg-user-dir >/dev/null 2>&1; then
        pics=$(xdg-user-dir PICTURES 2>/dev/null || true)
    fi
    if { [ -z "$pics" ] || [ "$pics" = "$HOME" ]; } && [ -r "${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs" ]; then
        pics=$(sed -n 's/^[[:space:]]*XDG_PICTURES_DIR="\(.*\)"/\1/p' \
            "${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs" 2>/dev/null | head -n1 || true)
        pics="${pics//\$HOME/$HOME}"
    fi
    if [ -z "$pics" ] || [ "$pics" = "$HOME" ]; then
        pics="$HOME/Pictures"
    fi
    printf '%s\n' "${pics%/}"
}

start_sudo_keepalive() {
    [ "$DRY" -eq 0 ] && [ "$NO_DEPS" -eq 0 ] || return 0
    [ -z "$SUDO_KEEPALIVE_PID" ] || return 0
    command -v sudo >/dev/null 2>&1 || return 0
    if sudo -v; then
        (
            exec 200>&-
            while true; do
                sleep 45
                sudo -n -v 2>/dev/null || exit 0
            done
        ) </dev/null >/dev/null 2>&1 &
        SUDO_KEEPALIVE_PID=$!
    fi
}

stop_sudo_keepalive() {
    if [ -n "$SUDO_KEEPALIVE_PID" ]; then
        kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
        SUDO_KEEPALIVE_PID=""
    fi
}

# shellcheck source=scripts/lib/target_safety.sh
[ -r "$SCRIPT_DIR/scripts/lib/target_safety.sh" ] || die "Missing scripts/lib/target_safety.sh next to install.sh."
. "$SCRIPT_DIR/scripts/lib/target_safety.sh"

# shellcheck source=scripts/lib/os_release.sh
[ -r "$SCRIPT_DIR/scripts/lib/os_release.sh" ] || die "Missing scripts/lib/os_release.sh next to install.sh."
. "$SCRIPT_DIR/scripts/lib/os_release.sh"

usage() {
    local home_display="${HOME:-<HOME>}"
    local config_display="${XDG_CONFIG_HOME:-$home_display/.config}"
    cat <<EOF
Usage: ./install.sh [OPTIONS]
Installs QuickShellUA into ${config_display}/quickshell.

Options:
  --target DIR           Custom installation target directory
  --dry-run              Run full preflight and print complete plan; write nothing to disk
  --force                Back up and replace a non-QuickShellUA target directory
  --no-deps              Skip automatic package installation
  --no-native            Skip installing/downloading/building the native Rust binary (bin/qsua)
  --build-from-source    Compile bin/qsua locally via cargo instead of downloading release
  --no-autostart         Skip Hyprland config setup (quickshellua.lua / obriy-binds.conf)
  --skip-hypr-binds      Skip automatic Super+1..9/0 workspace keybind setup
  --no-launch            Do not launch QuickShellUA at the end of installation
  --no-conflicts         Do not stop or disable conflicting shells, services, or autostart entries
  --keep-other-shells    Alias for --no-conflicts (do not disable other shells/bars/daemons)
  --keep-existing-shell  Alias for preserving existing shell services and autostart entries
  -y, --yes              Accept interactive prompts automatically
  --rollback             Restore previous QuickShellUA code/binaries from .previous snapshot
  --uninstall            Forward remaining arguments to uninstall.sh
  -h, --help             Show this help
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
        --skip-hypr-binds) NO_HYPR_BINDS=1; shift ;;
        --no-launch) NO_LAUNCH=1; shift ;;
        --no-conflicts) NO_CONFLICTS=1; shift ;;
        --keep-other-shells) NO_CONFLICTS=1; shift ;;
        --keep-existing-shell) NO_CONFLICTS=1; shift ;;
        --rollback) ROLLBACK=1; shift ;;
        -y|--yes) AUTO_YES=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done

[ "${EUID:-$(id -u)}" -ne 0 ] || die "Do not run as root. Run as your normal user."
if [ ! -f "$SRC_DIR/shell.qml" ] || [ ! -f "$SRC_DIR/components/Config.qml" ]; then
    die "Run install.sh from a QuickShellUA release tree."
fi
[ -r "$SRC_DIR/VERSION" ] || die "Missing VERSION file in $SRC_DIR."
APP_VERSION=$(tr -d '[:space:]' < "$SRC_DIR/VERSION")
[ -n "$APP_VERSION" ] || die "VERSION file is empty."

qsua_validate_home
qsua_init_xdg
STATE_BASE=$(qsua_resolve_state_base)
STATE_DIR=$(realpath -m -- "$XDG_STATE_CANON/quickshellua") || die "Could not resolve state directory."
LOCK_FILE="$STATE_DIR/install.lock"
if [ "$TARGET_SET" -eq 1 ]; then
    TARGET=$(qsua_canonicalize_path "$TARGET" "Target")
else
    TARGET=$(qsua_canonicalize_path "$XDG_CONFIG_CANON/quickshell" "Target")
fi
qsua_validate_target_safety "$TARGET" "$SRC_DIR" "$STATE_BASE"

cleanup() {
    stop_sudo_keepalive
    local d=""
    for d in "${TEMP_DIRS[@]}"; do
        [ -z "$d" ] || [ ! -d "$d" ] || rm -rf -- "$d"
    done
    [ -z "$STAGE" ] || [ ! -d "$STAGE" ] || rm -rf -- "$STAGE"
    if [ "$MOVED" -eq 1 ] && [ ! -e "$TARGET" ] && [ -n "$OLD" ] && [ -d "$OLD" ]; then
        mv -- "$OLD" "$TARGET" 2>/dev/null || true
    fi
    release_lock
}
trap cleanup EXIT

save_previous_snapshot() {
    local src_prev=$1 dest_prev=$2
    [ -d "$src_prev" ] || return 0
    rm -rf -- "$dest_prev"
    mkdir -p -- "$dest_prev"
    local item=""
    for item in shell.qml VERSION .quickshellua-manifest components scripts shaders docs assets; do
        if [ -e "$src_prev/$item" ] && [ ! -L "$src_prev/$item" ]; then
            cp -a -- "$src_prev/$item" "$dest_prev/$item" 2>/dev/null || true
        fi
    done
    if [ -f "$src_prev/bin/qsua" ] && [ ! -L "$src_prev/bin/qsua" ]; then
        mkdir -p -- "$dest_prev/bin"
        cp -a -- "$src_prev/bin/qsua" "$dest_prev/bin/qsua" 2>/dev/null || true
    fi
    if [ -d "$src_prev/plugins/QsuaFast" ] && [ ! -L "$src_prev/plugins/QsuaFast" ]; then
        mkdir -p -- "$dest_prev/plugins"
        cp -a -- "$src_prev/plugins/QsuaFast" "$dest_prev/plugins/QsuaFast" 2>/dev/null || true
    fi
    say "Saved rollback snapshot of previous code/binaries to: $dest_prev"
}

restore_previous_snapshot() {
    local snap_dir=$1 target_dir=$2
    [ -d "$snap_dir" ] && [ -f "$snap_dir/shell.qml" ] || return 1
    local item=""
    for item in shell.qml VERSION .quickshellua-manifest; do
        if [ -f "$snap_dir/$item" ]; then
            cp -a -- "$snap_dir/$item" "$target_dir/$item"
        fi
    done
    for item in components scripts shaders docs assets; do
        if [ -d "$snap_dir/$item" ]; then
            rm -rf -- "${target_dir:?}/$item"
            cp -a -- "$snap_dir/$item" "$target_dir/$item"
        fi
    done
    if [ -f "$snap_dir/bin/qsua" ]; then
        mkdir -p -- "$target_dir/bin"
        install -m 755 -- "$snap_dir/bin/qsua" "$target_dir/bin/qsua.new"
        mv -f -- "$target_dir/bin/qsua.new" "$target_dir/bin/qsua"
    fi
    if [ -d "$snap_dir/plugins/QsuaFast" ]; then
        mkdir -p -- "$target_dir/plugins"
        rm -rf -- "$target_dir/plugins/QsuaFast"
        cp -a -- "$snap_dir/plugins/QsuaFast" "$target_dir/plugins/QsuaFast"
    fi
    say "Restored QuickShellUA code and binaries from rollback snapshot: $snap_dir (user settings preserved)."
    return 0
}

release_lock() {
    if [ "$LOCK_HELD" -eq 1 ]; then
        flock -u 200 2>/dev/null || true
        exec 200>&-
        LOCK_HELD=0
    fi
}

acquire_lock() {
    if [ "$DRY" -eq 1 ]; then
        return 0
    fi
    mkdir -p -- "$STATE_DIR"
    chmod 700 -- "$STATE_DIR" 2>/dev/null || true
    if command -v flock >/dev/null 2>&1; then
        exec 200>"$LOCK_FILE"
        if ! flock -w "$LOCK_WAIT_SECS" 200; then
            exec 200>&-
            local holder=""
            if command -v fuser >/dev/null 2>&1; then
                holder=$(fuser "$LOCK_FILE" 2>/dev/null | tr '\n' ' ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' || true)
            fi
            if [ -n "$holder" ]; then
                die "Could not acquire lock $LOCK_FILE after ${LOCK_WAIT_SECS}s (held by PID(s): $holder; inspect with: fuser -v \"$LOCK_FILE\")."
            else
                die "Could not acquire lock $LOCK_FILE after ${LOCK_WAIT_SECS}s (another install/uninstall is running; inspect with: fuser -v \"$LOCK_FILE\")."
            fi
        fi
        LOCK_HELD=1
    else
        warn "flock not found; proceeding without concurrency lock."
    fi
}

ask_yes_no() {
    local prompt=$1
    if [ "$AUTO_YES" -eq 1 ]; then
        return 0
    fi
    local has_tty=0
    if [ -t 0 ]; then
        has_tty=1
    elif ( : </dev/tty ) 2>/dev/null && ( : >/dev/tty ) 2>/dev/null; then
        has_tty=2
    fi
    if [ "$has_tty" -eq 0 ]; then
        warn "Non-interactive session without TTY (and --yes not passed): skipping '$prompt'. Pass --yes (-y) for automatic setup."
        return 1
    fi
    local reply=""
    if [ "$has_tty" -eq 1 ]; then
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

# Handle manual --rollback before any preflight/network work
if [ "$ROLLBACK" -eq 1 ]; then
    [ "$DRY" -eq 0 ] || {
        say "Dry run: would restore $TARGET from $TARGET/.previous (preserving user settings)."
        exit 0
    }
    if [ ! -d "$TARGET/.previous" ] || [ ! -f "$TARGET/.previous/shell.qml" ]; then
        die "No rollback snapshot found at $TARGET/.previous."
    fi
    acquire_lock
    restore_previous_snapshot "$TARGET/.previous" "$TARGET" \
        || die "Rollback from $TARGET/.previous failed."
    release_lock
    say "Rollback complete. Restart QuickShellUA: quickshell -p \"$TARGET/shell.qml\""
    exit 0
fi

# ---------------------------------------------------------------------------
# Phase 1: Unified Preflight (read-only; zero writes to disk)
# ---------------------------------------------------------------------------
QUICKSHELL_MIN_VER="0.3.2"
GLIBC_VER=""
QS_VER=""
FREE_KB=0
REQUIRED_KB=102400
[ "$BUILD_FROM_SOURCE" -eq 1 ] && REQUIRED_KB=524288

PREFLIGHT_MISSING=()
CONFLICT_UNITS=()
CONFLICT_AUTOSTART=()
CONFLICT_PROCS_FOUND=()
FOREIGN_QS_FOUND=()

qsua_load_os_release || warn "Could not read /etc/os-release or /usr/lib/os-release."
PKG_MANAGER=$(detect_pkg_manager)
INIT_SYSTEM=$(detect_init_system)
PICTURES_DIR=$(detect_pictures_dir)

PM_ID=""
PM_AUTO_INSTALL=0
PM_NOTES=()
REPO_MISSING=()
AUR_MISSING=()
ARCH_SKIPPED=0

PM_MODULE="$SCRIPT_DIR/scripts/lib/pm/${PKG_MANAGER}.sh"
if [ -r "$PM_MODULE" ]; then
    # shellcheck source=/dev/null
    . "$PM_MODULE"
fi

has_supported_compositor() {
    command -v hyprctl >/dev/null 2>&1 \
        || command -v swaymsg >/dev/null 2>&1 \
        || command -v sway >/dev/null 2>&1 \
        || command -v niri >/dev/null 2>&1
}

detect_active_compositor_label() {
    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        printf 'Hyprland\n'
    elif [ -n "${SWAYSOCK:-}" ]; then
        printf 'Sway\n'
    elif [ -n "${NIRI_SOCKET:-}" ]; then
        printf 'Niri\n'
    else
        case "${XDG_CURRENT_DESKTOP:-}" in
            *[Hh]yprland*) printf 'Hyprland\n' ;;
            *[Ss]way*) printf 'Sway\n' ;;
            *[Nn]iri*) printf 'Niri\n' ;;
            *)
                if command -v hyprctl >/dev/null 2>&1; then printf 'Hyprland\n'
                elif command -v swaymsg >/dev/null 2>&1 || command -v sway >/dev/null 2>&1; then printf 'Sway\n'
                elif command -v niri >/dev/null 2>&1; then printf 'Niri\n'
                else printf 'compositor\n'
                fi
                ;;
        esac
    fi
}

say "Obriy v${APP_VERSION} installer"
say "Distribution: ${OS_PRETTY_NAME:-${OS_ID:-unknown}} (pkg manager: $PKG_MANAGER, arch-family: $IS_ARCH_FAMILY)"
say "Init system: $INIT_SYSTEM"

# 1. Check glibc version
GLIBC_VER=$(qsua_detect_glibc_version)
if [ -n "$GLIBC_VER" ]; then
    say "Preflight: glibc $GLIBC_VER"
else
    warn "Preflight: could not determine glibc version."
fi

# 2. Check free disk space on the nearest existing ancestor of $TARGET
disk_probe="$TARGET"
while [ ! -d "$disk_probe" ] && [ "$disk_probe" != "/" ]; do
    disk_probe=$(dirname -- "$disk_probe")
done
FREE_KB=$(df -Pk -- "$disk_probe" 2>/dev/null | awk 'NR==2 {print $4}' || printf '0')
if [ "${FREE_KB:-0}" -lt "$REQUIRED_KB" ]; then
    warn "Preflight: low free disk space on $disk_probe ($((FREE_KB / 1024)) MB free, recommended >= $((REQUIRED_KB / 1024)) MB)."
else
    say "Preflight: disk space OK ($((FREE_KB / 1024)) MB free on $disk_probe)."
fi

# 3. Check quickshell version (>= 0.3.2)
if command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1; then
    QS_VER=$(qsua_detect_quickshell_version || true)
    if [ -n "$QS_VER" ]; then
        if qsua_version_ge "$QS_VER" "$QUICKSHELL_MIN_VER"; then
            say "Preflight: quickshell $QS_VER (>= $QUICKSHELL_MIN_VER OK)"
        else
            warn "Preflight: quickshell $QS_VER is older than minimum required $QUICKSHELL_MIN_VER."
            PREFLIGHT_MISSING+=("quickshell >= $QUICKSHELL_MIN_VER (found $QS_VER)")
        fi
    else
        warn "Preflight: quickshell found, but could not parse version from --version."
    fi
else
    PREFLIGHT_MISSING+=("quickshell >= $QUICKSHELL_MIN_VER")
fi

# 4. Check supported Wayland compositor (Hyprland, Sway, or Niri)
if ! has_supported_compositor; then
    PREFLIGHT_MISSING+=("wayland compositor (hyprctl, swaymsg, or niri)")
fi
if [ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || [ -n "${SWAYSOCK:-}" ] || [ -n "${NIRI_SOCKET:-}" ]; then
    say "Preflight: Wayland compositor session detected."
else
    warn "Preflight: no active Wayland session detected in this shell; installation can continue."
fi

# 5. Check required utilities BEFORE any writes
if [ "$NO_NATIVE" -eq 0 ] && [ "$BUILD_FROM_SOURCE" -eq 0 ] && { [ "${QSUA_IGNORE_BUNDLED_BIN:-0}" = "1" ] || [ ! -x "$SRC_DIR/bin/qsua" ]; }; then
    command -v curl >/dev/null 2>&1 || PREFLIGHT_MISSING+=("curl (needed to download prebuilt qsua)")
fi
command -v sha256sum >/dev/null 2>&1 || PREFLIGHT_MISSING+=("sha256sum (coreutils)")

HYPR_DIR="$XDG_CONFIG_CANON/hypr"
HYPR_MAIN_LUA="$HYPR_DIR/hyprland.lua"
HYPR_MAIN_CONF="$HYPR_DIR/hyprland.conf"
HYPR_MODE="none"
if [ -f "$HYPR_MAIN_LUA" ]; then
    HYPR_MODE="lua"
elif [ -f "$HYPR_MAIN_CONF" ]; then
    HYPR_MODE="conf"
fi

SWAY_DIR="$XDG_CONFIG_CANON/sway"
SWAY_MAIN_CONF="$SWAY_DIR/config"
HAS_SWAY_TARGET=0
if [ -f "$SWAY_MAIN_CONF" ] || [ -n "${SWAYSOCK:-}" ] || [[ "${XDG_CURRENT_DESKTOP:-}" == *[Ss]way* ]]; then
    HAS_SWAY_TARGET=1
fi

NIRI_DIR="$XDG_CONFIG_CANON/niri"
NIRI_MAIN_CONF="$NIRI_DIR/config.kdl"
HAS_NIRI_TARGET=0
if [ -f "$NIRI_MAIN_CONF" ] || [ -n "${NIRI_SOCKET:-}" ] || [[ "${XDG_CURRENT_DESKTOP:-}" == *[Nn]iri* ]]; then
    HAS_NIRI_TARGET=1
fi

if [ "$NO_AUTOSTART" -eq 0 ] && { [ "$HYPR_MODE" != "none" ] || [ "$HAS_SWAY_TARGET" -eq 1 ] || [ "$HAS_NIRI_TARGET" -eq 1 ]; }; then
    if ! command -v python3 >/dev/null 2>&1; then
        PREFLIGHT_MISSING+=("python3 (needed to safely patch compositor config; or pass --no-autostart)")
    fi
    if [ "$HYPR_MODE" = "lua" ] && ! command -v luac >/dev/null 2>&1; then
        warn "Preflight: luac not found; syntax verification of patched hyprland.lua will be skipped."
    fi
fi

# 6. Collect project file list
list_files() {
    ( cd "$SRC_DIR" && find . \( -path './.git' -o -path './.git/*' \) -prune -o -type f -print | sed 's|^\./||' | sort | while IFS= read -r f; do
        case "$f" in
            scripts/self_update.sh|scripts/profile_io.py|scripts/build_qsuafast.sh|scripts/palette_power.py|scripts/check_sys_updates.sh|scripts/install_whisper.sh|scripts/screen_record.sh|scripts/parse_keybinds.py|scripts/obriy-launch.sh) printf '%s\n' "$f" ;;
            docs/quickshellua.lua|docs/niri.kdl|docs/sway.conf) printf '%s\n' "$f" ;;
            assets/obriy-wallpaper.jpg) printf '%s\n' "$f" ;;
            install.sh|uninstall.sh|.quickshellua-manifest|.previous|.previous/*|README.md|CHANGELOG.md|.gitignore|.gitattributes|.github/*|docs/*|assets/*|scripts/*|native/*|bin/*|plugins/*|install/*|packaging/*|site/*|FUTURE/*|.p0-baseline/*|qithub-realese/*) ;;
            settings.json|widgets.json|widgets.json.bak|palette.json|desktop-icons.json|desktop-icons.json.*|ai_secrets.json|ai_secrets.json.tmp|widget-notes-*.txt|widget-tasks-*.json|widget-cava-*.conf) ;;
            *.bak*|*.orig|*.rej|*~|*.pyc|*.pyo|__pycache__/*|*/__pycache__/*) ;;
            *) printf '%s\n' "$f" ;;
        esac
    done )
}
mapfile -t FILES < <(list_files)
[ "${#FILES[@]}" -gt 0 ] || die "No project files found."

# 7. Inspect target directory (runtime-only whitelist allows bin/ containing only bin/qsua)
is_runtime_only_bin() {
    local bin_dir=$1 item="" base=""
    [ -d "$bin_dir" ] && [ ! -L "$bin_dir" ] || return 1
    while IFS= read -r -d '' item; do
        base=$(basename -- "$item")
        case "$base" in
            qsua) [ -f "$item" ] && [ ! -L "$item" ] || return 1 ;;
            *) return 1 ;;
        esac
    done < <(find "$bin_dir" -mindepth 1 -maxdepth 1 -print0)
    return 0
}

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
        OWN=1
        warn "Existing QuickShellUA installation has no manifest; updating and preserving runtime data."
    elif [ -n "$(find "$TARGET" -mindepth 1 -maxdepth 1 -print -quit)" ]; then
        # Reinstall after uninstall: only known QuickShellUA runtime files (and optional bin/qsua) remain.
        RUNTIME_ONLY=1
        while IFS= read -r -d '' p; do
            b=$(basename -- "$p")
            case "$b" in
                .previous|settings.json|widgets.json|widgets.json.bak|palette.json|desktop-icons.json|desktop-icons.json.*|ai_secrets.json|ai_secrets.json.tmp|widget-notes-*.txt|widget-tasks-*.json|widget-cava-*.conf) ;;
                bin)
                    if ! is_runtime_only_bin "$p"; then
                        RUNTIME_ONLY=0
                        break
                    fi
                    ;;
                *) RUNTIME_ONLY=0; break ;;
            esac
        done < <(find "$TARGET" -mindepth 1 -maxdepth 1 -print0)
        if [ "$RUNTIME_ONLY" -eq 1 ]; then
            OWN=1
            warn "Existing QuickShellUA runtime data without application files; installing and preserving user data."
        fi
    fi
fi

# 8. Scan conflicts (read-only during preflight)
scan_conflicts() {
    CONFLICT_UNITS=()
    CONFLICT_AUTOSTART=()
    CONFLICT_PROCS_FOUND=()
    FOREIGN_QS_FOUND=()

    if [ "$INIT_SYSTEM" = "systemd" ] && command -v systemctl >/dev/null 2>&1; then
        local pattern='(caelestia|noctalia|dms|waybar|ags|eww|hyprpanel|ashell|ironbar|yambar|swaync|dunst|mako|fnott|hyprpaper|swaybg|wpaperd|awww-daemon|hypridle|hyprsunset|hyprpolkitagent|polkit-kde-agent-1|polkit-gnome-authentication-agent-1|swayosd-server|quickshellua)'
        local unit=""
        while IFS= read -r unit; do
            [ -n "$unit" ] || continue
            case "$unit" in *@.service) continue ;; esac
            if systemctl --user is-active --quiet "$unit" 2>/dev/null \
                    || systemctl --user is-enabled --quiet "$unit" 2>/dev/null; then
                CONFLICT_UNITS+=("$unit")
            fi
        done < <(
            {
                systemctl --user list-unit-files --no-legend --no-pager --type=service 2>/dev/null | awk '{print $1}'
                systemctl --user list-units --state=running,activating --no-legend --no-pager --type=service 2>/dev/null | awk '{print $1}'
            } | grep -iE "$pattern" | sort -u
        )
    fi

    local autostart_dir="$XDG_CONFIG_CANON/autostart"
    if [ -d "$autostart_dir" ]; then
        local ap='(caelestia|noctalia|dms|quickshell|qs[[:space:]]+-c|waybar|ags|astal|hyprpanel|swaync|dunst|mako|eww|hyprpaper|swww-daemon)'
        local f="" bn="" exec_line=""
        for f in "$autostart_dir"/*.desktop; do
            [ -f "$f" ] || continue
            bn=$(basename -- "$f")
            exec_line=$(grep -i '^Exec=' "$f" 2>/dev/null || true)
            case "$exec_line" in *"$TARGET/shell.qml"*) continue ;; esac
            if printf '%s\n%s\n' "$bn" "$exec_line" | grep -iqE "$ap"; then
                CONFLICT_AUTOSTART+=("$bn")
            fi
        done
    fi

    local -a bar_procs=(
        caelestia dms noctalia-shell noctalia waybar ags astal hyprpanel
        swaync dunst mako eww hyprpaper swaybg wpaperd mpvpaper
        swww-daemon ironbar ashell swaybar yambar fnott nwg-dock-hyprland
    )
    local proc=""
    for proc in "${bar_procs[@]}"; do
        if pgrep -x "$proc" >/dev/null 2>&1; then
            CONFLICT_PROCS_FOUND+=("$proc")
        fi
    done
    if pgrep -f 'gjs.*(ags|hyprpanel)' >/dev/null 2>&1; then
        CONFLICT_PROCS_FOUND+=("gjs(ags/hyprpanel)")
    fi

    local pdir="" pid="" comm="" cmd=""
    for pdir in /proc/[0-9]*; do
        pid="${pdir#/proc/}"
        [ "$pid" != "$$" ] || continue
        if [ ! -r "$pdir/comm" ] || [ ! -r "$pdir/cmdline" ]; then
            continue
        fi
        IFS= read -r comm < "$pdir/comm" 2>/dev/null || continue
        case "$comm" in
            quickshell|qs|quickshell-*) ;;
            *) continue ;;
        esac
        cmd=$(tr '\0' ' ' < "$pdir/cmdline" 2>/dev/null || true)
        case "$cmd" in
            *"$TARGET/shell.qml"*) ;;
            *) FOREIGN_QS_FOUND+=("${comm}(pid=${pid})") ;;
        esac
    done
}

scan_conflicts

# 9. Package manager dependency check (via scripts/lib/pm/<pm>.sh)
if [ "$NO_DEPS" -eq 0 ] && declare -F pm_check_plan >/dev/null 2>&1; then
    if [ "$IS_ARCH_FAMILY" -eq 1 ] && command -v pacman >/dev/null 2>&1; then
        pm_check_plan
    elif [ "$PKG_MANAGER" != "pacman" ]; then
        pm_check_plan
    fi
fi

# 10. Optional tools report
OPTIONAL_MISSING=()
check_optional() {
    command -v "$1" >/dev/null 2>&1 || OPTIONAL_MISSING+=("$1 — $2")
}
check_optional nmcli "Wi-Fi menu fallback (NetworkManager)"
check_optional wpctl "PipeWire volume/microphone keybinds and audio device switching (wireplumber)"
check_optional pactl "per-stream audio routing fallback"
check_optional pavucontrol "open system audio settings from the popup"
check_optional brightnessctl "display brightness control fallback"
check_optional powerprofilesctl "power profile OSD fallback (power-profiles-daemon)"
check_optional ffprobe "embedded lyrics tags in local audio files"
check_optional checkupdates "faster package update check (falls back to pacman -Qu)"
check_optional paru "AUR packages in System Monitor → Packages"
check_optional yay "AUR packages in System Monitor → Packages"
check_optional flatpak "Flatpak packages in System Monitor → Packages"
check_optional pkexec "graphical Polkit elevation for package actions"
check_optional smartctl "SMART disk health in System Monitor"

# Check target safety before dry-run exit or mutations
say "Source: $SRC_DIR"
say "Target: $TARGET ($STATE; QuickShellUA=$OWN)"
if [ "$STATE" = "occupied" ] && [ "$OWN" -eq 0 ] && [ "$FORCE" -eq 0 ]; then
    die "Target contains a non-QuickShellUA configuration. Re-run with --force to back it up and replace it."
fi

# ---------------------------------------------------------------------------
# Complete --dry-run planning output (exits here with ZERO disk mutations)
# ---------------------------------------------------------------------------
if [ "$DRY" -eq 1 ]; then
    printf '\n'
    say "=== Dry-Run Installation Plan (no changes will be written to disk) ==="
    printf '  Version       : %s\n' "$APP_VERSION"
    printf '  Init system   : %s\n' "$INIT_SYSTEM"
    printf '  Pictures dir  : %s\n' "$PICTURES_DIR"
    printf '  Source        : %s\n' "$SRC_DIR"
    printf '  Target        : %s (%s; QuickShellUA=%s)\n' "$TARGET" "$STATE" "$OWN"
    printf '  Project files : %d files + %s/.quickshellua-manifest\n' "${#FILES[@]}" "$TARGET"
    printf '  State file    : %s/state\n' "$STATE_DIR"
    if [ "$NO_NATIVE" -eq 1 ]; then
        printf '  Native bin    : skipped (--no-native -> qsua_mode=absent)\n'
    elif [ "$BUILD_FROM_SOURCE" -eq 1 ]; then
        printf '  Native bin    : cargo build --release --locked (cache: %s/quickshellua/build) -> %s/bin/qsua\n' "$XDG_CACHE_CANON" "$TARGET"
    elif [ "${QSUA_IGNORE_BUNDLED_BIN:-0}" != "1" ] && [ -x "$SRC_DIR/bin/qsua" ]; then
        printf '  Native bin    : bundled %s/bin/qsua (SHA-256 + smoke test) -> %s/bin/qsua\n' "$SRC_DIR" "$TARGET"
        printf '  Wave symlink  : %s/.local/bin/wave -> %s/bin/qsua\n' "$HOME_CANON" "$TARGET"
    else
        printf '  Native bin    : fail-closed download via manifest.json (fallback: cargo build --release --locked) -> %s/bin/qsua\n' "$TARGET"
        printf '  Wave symlink  : %s/.local/bin/wave -> %s/bin/qsua\n' "$HOME_CANON" "$TARGET"
    fi

    if [ "$NO_DEPS" -eq 1 ]; then
        printf '  Dependencies  : skipped (--no-deps)\n'
    elif [ "$IS_ARCH_FAMILY" -eq 1 ] && command -v pacman >/dev/null 2>&1; then
        printf '  Dependencies  : Arch/pacman (%d installed, %d repo missing, %d AUR missing)\n' \
            "$ARCH_SKIPPED" "${#REPO_MISSING[@]}" "${#AUR_MISSING[@]}"
        [ "${#REPO_MISSING[@]}" -eq 0 ] || printf '    pacman      : %s\n' "${REPO_MISSING[*]}"
        [ "${#AUR_MISSING[@]}" -eq 0 ] || printf '    AUR         : %s\n' "${AUR_MISSING[*]}"
    else
        qsua_print_cross_distro_guide "$PKG_MANAGER" "${PREFLIGHT_MISSING[@]}"
        if [ "${#PM_NOTES[@]}" -gt 0 ]; then
            pnote=""
            for pnote in "${PM_NOTES[@]}"; do
                printf '    note        : %s\n' "$pnote"
            done
        fi
    fi

    if [ "$NO_CONFLICTS" -eq 1 ]; then
        printf '  Conflicts     : untouched (--no-conflicts / --keep-existing-shell)\n'
    else
        printf '  Conflicts     :\n'
        printf '    systemd units    : %s\n' "${CONFLICT_UNITS[*]:-none}"
        printf '    XDG autostart    : %s\n' "${CONFLICT_AUTOSTART[*]:-none}"
        printf '    bar/daemon procs : %s\n' "${CONFLICT_PROCS_FOUND[*]:-none}"
        printf '    foreign qs procs : %s\n' "${FOREIGN_QS_FOUND[*]:-none}"
    fi

    if [ "$NO_AUTOSTART" -eq 1 ]; then
        printf '  Hyprland      : skipped (--no-autostart)\n'
    else
        case "$HYPR_MODE" in
            lua)
                printf '  Hyprland      : generate %s/quickshellua.lua and append pcall(require, "quickshellua") to %s\n' "$HYPR_DIR" "$HYPR_MAIN_LUA"
                ;;
            conf)
                printf '  Hyprland      : generate %s/obriy-binds.conf (shell: %s/shell.qml) and append source to %s\n' "$HYPR_DIR" "$TARGET" "$HYPR_MAIN_CONF"
                ;;
            none)
                printf '  Hyprland      : no hyprland.lua or hyprland.conf found in %s (skipped)\n' "$HYPR_DIR"
                ;;
        esac
        if [ "$NO_HYPR_BINDS" -eq 1 ]; then
            printf '  Workspace binds: skipped (--skip-hypr-binds)\n'
        elif [ "$HYPR_MODE" = "lua" ]; then
            printf '  Workspace binds: append Super+1..9/0 and Super+Shift+1..9/0 to %s if no user workspace binds exist\n' "$HYPR_MAIN_LUA"
        elif [ "$HYPR_MODE" = "conf" ]; then
            printf '  Workspace binds: append Super+1..9/0 and Super+Shift+1..9/0 to %s if no user workspace binds exist\n' "$HYPR_MAIN_CONF"
        else
            printf '  Workspace binds: no Hyprland config found (would print setup hint)\n'
        fi
    fi
    if [ "${#PREFLIGHT_MISSING[@]}" -gt 0 ]; then
        printf '  Preflight gaps:\n'
        for item in "${PREFLIGHT_MISSING[@]}"; do
            printf '    - %s\n' "$item"
        done
    fi
    say "Dry run complete. No files or directories were created or modified."
    exit 0
fi

# ---------------------------------------------------------------------------
# Phase 2: Acquire concurrency lock & enforce preflight / dependencies
# ---------------------------------------------------------------------------
acquire_lock

if [ "$NO_DEPS" -eq 1 ]; then
    say "Skipping automatic dependency installation (--no-deps)."
    SKIPPED_SUMMARY+=("System dependencies (--no-deps)")
    if [ "${#PREFLIGHT_MISSING[@]}" -gt 0 ]; then
        qsua_print_cross_distro_guide "$PKG_MANAGER" "${PREFLIGHT_MISSING[@]}"
        die "Preflight failed: install the missing prerequisites above and re-run."
    fi
elif [ "$PM_AUTO_INSTALL" -eq 1 ] && [ -n "$PM_ID" ] && command -v "$PM_ID" >/dev/null 2>&1; then
    start_sudo_keepalive
    pm_install_quickshell || true
    pm_install_deps
    INSTALLED_SUMMARY+=("System dependencies via $PM_ID")
    # Re-check core requirements after auto-install
    has_supported_compositor || die "No supported Wayland compositor is installed (install Hyprland, Sway, or Niri)."
    command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required."
    if [ "$NO_AUTOSTART" -eq 0 ] && { [ "$HYPR_MODE" != "none" ] || [ "$HAS_SWAY_TARGET" -eq 1 ] || [ "$HAS_NIRI_TARGET" -eq 1 ]; } && ! command -v python3 >/dev/null 2>&1; then
        die "python3 is required to patch compositor config (install python or pass --no-autostart)."
    fi
else
    # Cross-distro availability check & structured preflight (apt / zypper / unknown)
    if declare -F pm_install_deps >/dev/null 2>&1; then
        if ! pm_install_deps; then
            die "Missing prerequisites on ${OS_PRETTY_NAME:-${OS_ID:-this distribution}}. Follow the instructions above and re-run with --no-deps."
        fi
    elif [ "${#PREFLIGHT_MISSING[@]}" -gt 0 ]; then
        qsua_print_cross_distro_guide "$PKG_MANAGER" "${PREFLIGHT_MISSING[@]}"
        die "Missing prerequisites on ${OS_PRETTY_NAME:-${OS_ID:-this distribution}}. Follow the instructions above and re-run with --no-deps."
    fi
    say "Cross-distro preflight passed on ${OS_PRETTY_NAME:-${OS_ID:-unknown}} (all required tools found)."
    INSTALLED_SUMMARY+=("Cross-distro preflight verified ($PKG_MANAGER)")
fi

# Re-verify quickshell minimum version post-dependency install
QS_VER=$(qsua_detect_quickshell_version || true)
if [ -n "$QS_VER" ] && ! qsua_version_ge "$QS_VER" "$QUICKSHELL_MIN_VER"; then
    die "quickshell $QS_VER is older than minimum required $QUICKSHELL_MIN_VER. Please upgrade quickshell."
fi

if [ "${#OPTIONAL_MISSING[@]}" -gt 0 ]; then
    say "Optional dependencies not found (features degrade gracefully; nothing is installed automatically):"
    for item in "${OPTIONAL_MISSING[@]}"; do printf '    - %s\n' "$item"; done
else
    say "All optional tools checked by the installer are available."
fi

if pgrep -x swayosd-server >/dev/null 2>&1 || pgrep -x wob >/dev/null 2>&1; then
    warn "An external OSD daemon (swayosd-server or wob) is currently running."
    warn "If you bind QuickShellUA native OSD keys, disable swayosd-server/wob in hyprland config to avoid duplicate OSD popups."
elif command -v swayosd-server >/dev/null 2>&1 || command -v wob >/dev/null 2>&1; then
    say "Note: swayosd/wob detected on the system. Disable its autostart/binds in hyprland config if using QuickShellUA native OSD."
fi

# ---------------------------------------------------------------------------
# Phase 3: Atomic staging & installation of QML/project files
# ---------------------------------------------------------------------------
mkdir -p -- "$(dirname -- "$TARGET")"
qsua_recheck_target "$TARGET"
STAGE=$(mktemp -d "$(dirname -- "$TARGET")/.quickshellua-stage.XXXXXX")

# Preserve existing user data / unknown files only for an owned installation.
if [ "$OWN" -eq 1 ]; then
    [ -f "$TARGET/shell.qml" ] && IS_UPGRADE=1
    cp -a -- "$TARGET/." "$STAGE/"
    rm -rf -- "$STAGE/.previous"
    # When --no-native is explicitly requested, do not carry an old bin/qsua into stage
    if [ "$NO_NATIVE" -eq 1 ]; then
        rm -f -- "$STAGE/bin/qsua"
    fi
fi
for rel in "${FILES[@]}"; do
    qsua_validate_rel_path "$rel" "Project file"
    if bad=$(qsua_first_symlink_parent "$STAGE" "$rel"); then
        die "Refusing to write through symlinked directory inside target: $bad"
    fi
    dest="$STAGE/$rel"; mkdir -p -- "$(dirname -- "$dest")"
    [ ! -L "$dest" ] || rm -f -- "$dest"
    cp -p -- "$SRC_DIR/$rel" "$dest"
    case "$rel" in
        scripts/*.sh|scripts/*.py) chmod 755 -- "$dest" ;;
        *) chmod 644 -- "$dest" ;;
    esac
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
elif [ "$STATE" = "empty" ]; then
    rmdir -- "$TARGET"
fi

if ! mv -- "$STAGE" "$TARGET"; then die "Could not activate staged installation"; fi
STAGE=""; MOVED=0
if [ "$IS_UPGRADE" -eq 1 ] && [ -n "$OLD" ] && [ -d "$OLD" ]; then
    save_previous_snapshot "$OLD" "$TARGET/.previous"
fi
INSTALLED_SUMMARY+=("QuickShellUA v${APP_VERSION} QML shell (${#FILES[@]} files -> $TARGET)")
say "Installed ${#FILES[@]} project files."

# ---------------------------------------------------------------------------
# Phase 4: Native binary (bin/qsua) — fail-closed manifest.json or cargo build
# ---------------------------------------------------------------------------
cleanup_legacy_native_bins() {
    rm -f -- \
        "$TARGET/bin/wall-ctl" \
        "$TARGET/bin/sysmon-d" \
        "$TARGET/bin/search-ctl" \
        "$TARGET/bin/ctrl-d" \
        "$TARGET/bin/media-d" \
        "$TARGET/bin/hypr-d"
}

install_wave_symlink() {
    local local_bin="$HOME_CANON/.local/bin"
    mkdir -p -- "$local_bin"
    ln -sf -- "$TARGET/bin/qsua" "$local_bin/wave"
    say "Installed terminal visualizer command: $local_bin/wave"
    case ":${PATH:-}:" in
        *":$local_bin:"*) ;;
        *) say "Tip: add ~/.local/bin to PATH (e.g. export PATH=\"\$HOME/.local/bin:\$PATH\") to run 'wave' anywhere." ;;
    esac
}

record_binary_in_manifest() {
    local sha=$1
    local manifest="$TARGET/.quickshellua-manifest"
    [ -f "$manifest" ] || return 0
    local tmp_m=""
    tmp_m=$(mktemp "$TARGET/.quickshellua-manifest.XXXXXX")
    grep -v '^# binary  ' "$manifest" > "$tmp_m" || true
    printf '# binary  %s  bin/qsua\n' "$sha" >> "$tmp_m"
    chmod 644 "$tmp_m"
    mv -- "$tmp_m" "$manifest"
}

write_install_state() {
    mkdir -p -- "$STATE_DIR"
    chmod 700 -- "$STATE_DIR" 2>/dev/null || true
    local tmp_state=""
    tmp_state=$(mktemp "$STATE_DIR/.state.XXXXXX")
    {
        printf 'version=%s\n' "$APP_VERSION"
        printf 'qsua_sha256=%s\n' "$QSUA_SHA256"
        printf 'qsua_mode=%s\n' "$QSUA_MODE"
        printf 'target=%s\n' "$TARGET"
        printf 'installed_at=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } > "$tmp_state"
    chmod 600 "$tmp_state"
    mv -- "$tmp_state" "$STATE_DIR/state"
}

parse_manifest_asset() {
    local manifest_file=$1
    local target_key=${2:-x86_64-linux-gnu}
    local default_file=${3:-qsua-linux-x86_64}
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$manifest_file" "$target_key" "$default_file" <<'PYEOF'
import json, re, sys
try:
    manifest_path, target_key, default_file = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(manifest_path, "r", encoding="utf-8") as f:
        data = json.load(f)
    asset = (data.get("assets") or {}).get(target_key) or {}
    file_name = str(asset.get("file") or default_file).strip()
    if not re.match(r"^[A-Za-z0-9._-]+$", file_name) or file_name in (".", ".."):
        sys.exit(1)
    sha256 = str(asset.get("sha256") or "").lower().strip()
    glibc_min = str(asset.get("glibc_min") or "").strip()
    print(f"{file_name}|{sha256}|{glibc_min}")
except Exception:
    sys.exit(1)
PYEOF
    elif command -v jq >/dev/null 2>&1; then
        jq -r --arg tk "$target_key" --arg df "$default_file" \
            '(.assets[$tk] // {}) | "\(.file // $df)|\(.sha256 // "" | ascii_downcase)|\(.glibc_min // "")"' \
            "$manifest_file" 2>/dev/null
    else
        return 1
    fi
}

download_prebuilt_qsua() {
    local arch target_key default_asset
    arch=$(uname -m 2>/dev/null || printf 'unknown')
    case "$arch" in
        x86_64)
            target_key="x86_64-linux-gnu"
            default_asset="qsua-linux-x86_64"
            ;;
        aarch64|arm64)
            target_key="aarch64-linux-gnu"
            default_asset="qsua-linux-aarch64"
            ;;
        *)
            say "Architecture is $arch (no prebuilt qsua release asset for $arch yet); falling back to local cargo build."
            return 1
            ;;
    esac
    if ! command -v curl >/dev/null 2>&1 || ! command -v sha256sum >/dev/null 2>&1; then
        warn "curl or sha256sum not found; refusing unverified download and falling back to local build."
        return 1
    fi

    local repo_slug="${OBRIY_REPO:-un11on/Obriy}"
    local base_url="https://github.com/${repo_slug}/releases/download/v${APP_VERSION}"
    local latest_url="https://github.com/${repo_slug}/releases/latest/download"
    local dl_dir=""
    dl_dir=$(mktemp -d "${TMPDIR:-/tmp}/quickshellua-dl.XXXXXX")
    TEMP_DIRS+=("$dl_dir")

    local asset_file="$default_asset"
    local expected_sha=""
    local manifest_glibc_min=""

    say "Fetching release manifest for v${APP_VERSION} ($target_key)..."
    if curl_fetch 30 "$dl_dir/manifest.json" "$base_url/manifest.json" 2>/dev/null; then
        local parsed=""
        if parsed=$(parse_manifest_asset "$dl_dir/manifest.json" "$target_key" "$default_asset"); then
            IFS='|' read -r asset_file expected_sha manifest_glibc_min <<< "$parsed"
        fi
    elif curl_fetch 30 "$dl_dir/SHA256SUMS.txt" "$base_url/SHA256SUMS.txt" 2>/dev/null; then
        expected_sha=$(awk -v f="$default_asset" '$2 == f || $2 == ("*" f) {print tolower($1); exit}' "$dl_dir/SHA256SUMS.txt")
    else
        say "Release v${APP_VERSION} assets not found; trying latest published GitHub release..."
        if curl_fetch 30 "$dl_dir/manifest.json" "$latest_url/manifest.json" 2>/dev/null; then
            base_url="$latest_url"
            local parsed_latest=""
            if parsed_latest=$(parse_manifest_asset "$dl_dir/manifest.json" "$target_key" "$default_asset"); then
                IFS='|' read -r asset_file expected_sha manifest_glibc_min <<< "$parsed_latest"
            fi
        elif curl_fetch 30 "$dl_dir/SHA256SUMS.txt" "$latest_url/SHA256SUMS.txt" 2>/dev/null; then
            base_url="$latest_url"
            expected_sha=$(awk -v f="$default_asset" '$2 == f || $2 == ("*" f) {print tolower($1); exit}' "$dl_dir/SHA256SUMS.txt")
        else
            warn "Could not download manifest.json or SHA256SUMS.txt for v${APP_VERSION} or latest release (fail-closed); falling back to local cargo build."
            return 1
        fi
    fi

    if [[ ! "$asset_file" =~ ^[A-Za-z0-9._-]+$ ]] || [ "$asset_file" = "." ] || [ "$asset_file" = ".." ]; then
        warn "Release manifest returned an unsafe asset filename (fail-closed); falling back to local cargo build."
        return 1
    fi

    # Fail-closed: require a valid 64-hex SHA256
    if [[ ! "$expected_sha" =~ ^[0-9a-f]{64}$ ]]; then
        warn "Release manifest/checksum file did not provide a valid SHA256 for $asset_file (fail-closed); falling back to local cargo build."
        return 1
    fi

    # Fail-closed: check glibc_min compatibility before downloading binary
    if [ -n "$manifest_glibc_min" ] && [ -n "$GLIBC_VER" ]; then
        if ! qsua_version_ge "$GLIBC_VER" "$manifest_glibc_min"; then
            warn "System glibc ($GLIBC_VER) is older than prebuilt binary requirement ($manifest_glibc_min); falling back to local cargo build."
            return 1
        fi
    fi

    say "Downloading prebuilt native binary ($asset_file) from GitHub Releases..."
    if ! curl_fetch 90 "$dl_dir/$asset_file" "$base_url/$asset_file"; then
        warn "Could not download prebuilt $asset_file; falling back to local cargo build."
        return 1
    fi

    local actual_sha=""
    actual_sha=$(sha256sum -- "$dl_dir/$asset_file" | awk '{print $1}')
    if [ "$actual_sha" != "$expected_sha" ]; then
        warn "SHA256 mismatch for $asset_file (expected $expected_sha, got $actual_sha) — fail-closed; falling back to local cargo build."
        return 1
    fi
    say "SHA256 checksum verified ($actual_sha)."

    chmod 755 -- "$dl_dir/$asset_file"
    local smoke_out=""
    if ! smoke_out=$("$dl_dir/$asset_file" --version 2>&1); then
        warn "Downloaded qsua binary failed smoke test (--version); preserving any existing binary and falling back to local cargo build."
        return 1
    fi
    say "Smoke test passed: $smoke_out"

    mkdir -p -- "$TARGET/bin"
    install -m 755 -- "$dl_dir/$asset_file" "$TARGET/bin/qsua.new"
    mv -f -- "$TARGET/bin/qsua.new" "$TARGET/bin/qsua"
    cleanup_legacy_native_bins
    install_wave_symlink
    QSUA_MODE="release"
    QSUA_SHA256="$actual_sha"
    record_binary_in_manifest "$QSUA_SHA256"
    INSTALLED_SUMMARY+=("Native backend bin/qsua ($smoke_out, prebuilt release)")
    say "Installed prebuilt unified native backend: $TARGET/bin/qsua (no Rust toolchain required)"
    return 0
}

warn_absent_native_backend() {
    QSUA_MODE="absent"
    QSUA_SHA256=""
    warn "==========================================================================="
    warn "Native backend (bin/qsua) was NOT installed (qsua_mode=absent)."
    warn "The following QuickShellUA features will be UNAVAILABLE or degraded:"
    warn "  - Unified multiplexed daemon (qsua daemon: hypr/ctrl/media/sysmon/clip)"
    warn "  - Native Wayland clipboard manager (clip-d) and history thumbnails"
    warn "  - PipeWire FFI audio visualizer & 'wave' terminal visualizer"
    warn "  - Native /proc, NVML & DRM system monitor (sysmon-d)"
    warn "  - Raycast calculator, unit/currency converter & app frecency (search-ctl)"
    warn "  - OKLCH wallpaper palette extraction & system theme sync (qsua wall/theme)"
    warn "  - Environment diagnostics (qsua doctor) & PAM lock screen auth (qsua auth)"
    warn "To enable all features, re-run with --build-from-source (requires cargo)"
    warn "or ensure network access to GitHub Releases for v${APP_VERSION}."
    warn "==========================================================================="
}

install_bundled_qsua() {
    [ "${QSUA_IGNORE_BUNDLED_BIN:-0}" != "1" ] || return 1
    local bundled="$SRC_DIR/bin/qsua"
    [ -f "$bundled" ] && [ -x "$bundled" ] || return 1
    local smoke_out=""
    if ! smoke_out=$("$bundled" --version 2>&1); then
        warn "Bundled qsua binary at $bundled failed smoke test (--version); ignoring it."
        return 1
    fi
    local sha=""
    sha=$(sha256sum -- "$bundled" | awk '{print $1}')
    if [[ ! "$sha" =~ ^[0-9a-f]{64}$ ]]; then
        warn "Could not compute SHA256 for bundled qsua binary at $bundled; ignoring it."
        return 1
    fi
    mkdir -p -- "$TARGET/bin"
    install -m 755 -- "$bundled" "$TARGET/bin/qsua.new"
    mv -f -- "$TARGET/bin/qsua.new" "$TARGET/bin/qsua"
    cleanup_legacy_native_bins
    install_wave_symlink
    QSUA_MODE="bundled"
    QSUA_SHA256="$sha"
    record_binary_in_manifest "$QSUA_SHA256"
    INSTALLED_SUMMARY+=("Native backend bin/qsua ($smoke_out, bundled)")
    say "Installed bundled native backend: $TARGET/bin/qsua ($smoke_out)"
    return 0
}

build_native_backends() {
    local ws_manifest="$SRC_DIR/native/Cargo.toml"
    if [ "$NO_NATIVE" -eq 1 ]; then
        SKIPPED_SUMMARY+=("Native backend bin/qsua (--no-native)")
        warn_absent_native_backend
        return 0
    fi

    if [ "$BUILD_FROM_SOURCE" -eq 0 ]; then
        if install_bundled_qsua; then
            return 0
        fi
        if download_prebuilt_qsua; then
            return 0
        fi
    else
        say "Building qsua from source (--build-from-source)."
    fi

    local arch=""
    arch=$(uname -m 2>/dev/null || printf 'unknown')

    if [ ! -f "$ws_manifest" ]; then
        FAILED_PKGS+=("bin/qsua (native sources absent; arch=$arch)")
        warn_absent_native_backend
        return 0
    fi

    if ! command -v cargo >/dev/null 2>&1; then
        if [ "$NO_DEPS" -eq 1 ] || [ "$PM_AUTO_INSTALL" -eq 0 ] || ! declare -F pm_install_rust >/dev/null 2>&1; then
            warn "cargo not found; cannot build bin/qsua from source on $arch."
            FAILED_PKGS+=("bin/qsua (install rust/cargo and re-run with --build-from-source; arch=$arch)")
            warn_absent_native_backend
            return 0
        fi
        if ask_yes_no "cargo is not installed. Install Rust via $PM_ID and build bin/qsua from source?"; then
            start_sudo_keepalive
            if ! pm_install_rust; then
                warn "Failed to install rust via $PM_ID."
                FAILED_PKGS+=("rust/cargo (needed to build bin/qsua from source)")
                warn_absent_native_backend
                return 0
            fi
        else
            SKIPPED_SUMMARY+=("bin/qsua source build (Rust installation declined)")
            warn_absent_native_backend
            return 0
        fi
    fi

    if ! command -v cargo >/dev/null 2>&1; then
        warn "cargo still not in PATH."
        FAILED_PKGS+=("bin/qsua (cargo not in PATH; arch=$arch)")
        warn_absent_native_backend
        return 0
    fi

    local build_dir="$XDG_CACHE_CANON/quickshellua/build"
    mkdir -p -- "$build_dir" "$TARGET/bin"

    say "Building unified native Rust binary (qsua) in $build_dir..."
    if CARGO_TARGET_DIR="$build_dir" cargo build --release --locked --manifest-path "$ws_manifest" -p qsua; then
        if [ -f "$build_dir/release/qsua" ]; then
            local smoke_out=""
            if ! smoke_out=$("$build_dir/release/qsua" --version 2>&1); then
                warn "Built qsua binary failed smoke test (--version); preserving any existing binary."
                FAILED_PKGS+=("bin/qsua (built binary failed --version smoke test)")
                warn_absent_native_backend
                return 0
            fi
            install -m 755 -- "$build_dir/release/qsua" "$TARGET/bin/qsua.new"
            mv -f -- "$TARGET/bin/qsua.new" "$TARGET/bin/qsua"
            cleanup_legacy_native_bins
            install_wave_symlink
            QSUA_MODE="source"
            QSUA_SHA256=$(sha256sum -- "$TARGET/bin/qsua" | awk '{print $1}')
            record_binary_in_manifest "$QSUA_SHA256"
            INSTALLED_SUMMARY+=("Native backend bin/qsua ($smoke_out, built from source)")
            say "Installed locally built native backend: $TARGET/bin/qsua ($smoke_out)"
            return 0
        fi
    fi

    warn "cargo build --release --locked failed (offline, missing lockfile deps, or toolchain issue)."
    FAILED_PKGS+=("bin/qsua (cargo build failed; re-run with --build-from-source once toolchain/deps are ready)")
    warn_absent_native_backend
}

build_qsuafast_plugin() {
    if [ "$NO_NATIVE" -eq 1 ]; then
        SKIPPED_SUMMARY+=("QsuaFast C++ plugin (--no-native)")
        return 0
    fi
    local bundled_fast="$SRC_DIR/plugins/QsuaFast"
    if [ "${QSUA_IGNORE_BUNDLED_BIN:-0}" != "1" ] && [ -f "$bundled_fast/qmldir" ] && [ ! -d "$SRC_DIR/native/qsua-fast" ]; then
        mkdir -p -- "$TARGET/plugins"
        rm -rf -- "$TARGET/plugins/QsuaFast"
        cp -a -- "$bundled_fast" "$TARGET/plugins/QsuaFast"
        INSTALLED_SUMMARY+=("QsuaFast C++ Scene Graph plugin ($TARGET/plugins/QsuaFast, bundled)")
        say "[OK] Installed bundled QsuaFast C++ plugin ($TARGET/plugins/QsuaFast)"
        return 0
    fi
    local script="$SRC_DIR/scripts/build_qsuafast.sh"
    [ -f "$script" ] || return 0
    if bash "$script" "$TARGET/plugins/QsuaFast" >/dev/null 2>&1; then
        INSTALLED_SUMMARY+=("QsuaFast C++ Scene Graph plugin ($TARGET/plugins/QsuaFast)")
        say "[OK] QsuaFast C++ plugin built ($TARGET/plugins/QsuaFast)"
    else
        SKIPPED_SUMMARY+=("QsuaFast C++ plugin (fallback to QML ShaderEffect; install cmake + g++ + Qt6Quick dev to build)")
        say "[INFO] Skipping QsuaFast (fallback to QML ShaderEffect)"
    fi
    return 0
}

build_native_backends
build_qsuafast_plugin
write_install_state

# ---------------------------------------------------------------------------
# Phase 5: Pre-Hyprland diagnostics gate (qsua doctor --json)
# ---------------------------------------------------------------------------
check_doctor_qt_abi() {
    [ -x "$TARGET/bin/qsua" ] || return 0
    local doc_json=""
    doc_json=$("$TARGET/bin/qsua" doctor --json 2>/dev/null || true)
    [ -n "$doc_json" ] || return 0

    local abi_fail=""
    if command -v python3 >/dev/null 2>&1; then
        abi_fail=$(python3 - "$doc_json" <<'PYEOF'
import json, sys
try:
    rep = json.loads(sys.argv[1])
    for c in rep.get("checks") or []:
        if c.get("id") in ("quickshell.qt6_abi", "quickshell.ldd") and c.get("status") == "FAIL":
            print(f"{c.get('id')}|{c.get('detail','')}|{c.get('fix','')}")
            break
except Exception:
    pass
PYEOF
        )
    elif command -v jq >/dev/null 2>&1; then
        abi_fail=$(printf '%s' "$doc_json" | jq -r '.checks[]? | select((.id == "quickshell.qt6_abi" or .id == "quickshell.ldd") and .status == "FAIL") | "\(.id)|\(.detail // "")|\(.fix // "")"' 2>/dev/null | head -n1 || true)
    fi

    if [ -n "$abi_fail" ]; then
        local cid="" cdetail="" cfix=""
        IFS='|' read -r cid cdetail cfix <<< "$abi_fail"
        printf '\n' >&2
        warn "Critical QuickShell / Qt6 ABI mismatch detected ($cid):"
        warn "  Detail: $cdetail"
        if [ -n "$cfix" ]; then
            warn "  Fix   : $cfix"
        else
            warn "  Fix   : Rebuild or update your quickshell package against the installed Qt 6 version."
        fi
        die "Stopping BEFORE modifying Hyprland config so your current session stays intact. Fix Qt6/quickshell and re-run ./install.sh."
    fi
}

check_doctor_qt_abi

# ---------------------------------------------------------------------------
# Phase 6: Environment, conflicts, compositor integration & launch
# ---------------------------------------------------------------------------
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
    [ "$can_write" -eq 0 ] || return 0
    if command -v brightnessctl >/dev/null 2>&1 && brightnessctl -q set +0% >/dev/null 2>&1; then
        return 0
    fi
    local cur_user="${USER:-$(id -un)}"
    if id -nG "$cur_user" 2>/dev/null | grep -qw video; then
        warn "Backlight device exists, but brightness write test failed. Log out and back in if you were just added to the 'video' group."
        return 0
    fi
    warn "Current user ($cur_user) cannot adjust display brightness directly and is not in the 'video' group."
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
    if [ "$NO_CONFLICTS" -eq 1 ]; then
        say "Keeping existing user services (--no-conflicts)."
        return 0
    fi
    if [ "$INIT_SYSTEM" != "systemd" ]; then
        say "Init system is '$INIT_SYSTEM' (non-systemd): skipping systemctl --user service checks; using Hyprland autostart."
        return 0
    fi
    scan_conflicts
    [ "${#CONFLICT_UNITS[@]}" -gt 0 ] || return 0

    say "Detected conflicting systemd user units: ${CONFLICT_UNITS[*]}"
    if ! ask_yes_no "Disable and stop these systemd user units (${CONFLICT_UNITS[*]})?"; then
        say "Leaving systemd user units untouched."
        return 0
    fi

    local unit="" disabled=()
    for unit in "${CONFLICT_UNITS[@]}"; do
        systemctl --user disable --now "$unit" >/dev/null 2>&1 || true
        systemctl --user stop "$unit" >/dev/null 2>&1 || true
        disabled+=("$unit")
    done
    say "Disabled & stopped systemd user units: ${disabled[*]}"
}

disable_conflicting_xdg_autostart() {
    if [ "$NO_CONFLICTS" -eq 1 ]; then
        return 0
    fi
    local autostart_dir="$XDG_CONFIG_CANON/autostart"
    [ -d "$autostart_dir" ] || return 0
    local backup_dir="$STATE_BASE/autostart-disabled"
    local moved=() bn=""
    for bn in "${CONFLICT_AUTOSTART[@]}"; do
        [ -f "$autostart_dir/$bn" ] || continue
        mkdir -p -- "$backup_dir"
        chmod 700 -- "$STATE_BASE" 2>/dev/null || true
        mv -- "$autostart_dir/$bn" "$backup_dir/$bn"
        moved+=("$bn")
    done
    if [ "${#moved[@]}" -gt 0 ]; then
        say "Disabled conflicting XDG autostart entries (backed up in $backup_dir): ${moved[*]}"
    fi
}

# Create user-level D-Bus activation overrides ($XDG_DATA_HOME/dbus-1/services/)
# for competing notification daemons (dunst, mako, swaync, fnott, xfce4-notifyd)
# so dbus-daemon cannot respawn them during the ~0.3s startup window before
# Obriy claims org.freedesktop.Notifications. Reversed cleanly by uninstall.sh.
disable_conflicting_dbus_services() {
    if [ "$NO_CONFLICTS" -eq 1 ]; then
        return 0
    fi
    local sys_dbus_dir="${OBRIY_SYSTEM_DBUS_SERVICES_DIR:-/usr/share/dbus-1/services}"
    [ -d "$sys_dbus_dir" ] || return 0

    local user_dbus_dir="$XDG_DATA_CANON/dbus-1/services"
    local svc="" bn="" svc_name="" exec_line=""
    local -a masked=()

    for svc in "$sys_dbus_dir"/*.service; do
        [ -f "$svc" ] || continue
        bn=$(basename -- "$svc")
        svc_name=$(sed -n 's/^[[:space:]]*Name[[:space:]]*=[[:space:]]*//p' "$svc" 2>/dev/null | head -n1 | tr -d '\r' || true)
        exec_line=$(sed -n 's/^[[:space:]]*Exec[[:space:]]*=[[:space:]]*//p' "$svc" 2>/dev/null | head -n1 | tr -d '\r' || true)

        if ! printf '%s\n%s\n' "$bn" "$exec_line" | grep -iqE '(dunst|mako|swaync|fnott|xfce4-notifyd)'; then
            if [ "$svc_name" != "org.freedesktop.Notifications" ]; then
                continue
            fi
            if printf '%s\n%s\n' "$bn" "$exec_line" | grep -iqE '(quickshell|obriy)'; then
                continue
            fi
        fi

        [ -n "$svc_name" ] || svc_name="org.freedesktop.Notifications"
        local user_svc="$user_dbus_dir/$bn"
        if [ -e "$user_svc" ] && ! grep -q '^# \[obriy-disabled\]' "$user_svc" 2>/dev/null; then
            continue
        fi

        mkdir -p -- "$user_dbus_dir"
        cat > "$user_svc" <<EOF
# [obriy-disabled] Masks system D-Bus notification daemon activation ($svc) while Obriy is installed
[D-BUS Service]
Name=$svc_name
Exec=/bin/true
EOF
        masked+=("$bn")
    done

    if [ "${#masked[@]}" -gt 0 ]; then
        say "Masked D-Bus notification daemon activation in $user_dbus_dir: ${masked[*]}"
    fi
}

stop_conflicting_processes() {
    local include_own_qs="${1:-0}"
    local stopped=()
    local proc=""

    # Always stop previous instance of OUR OWN target shell.qml when launching
    if [ "$include_own_qs" -eq 1 ]; then
        if pgrep -f "$TARGET/shell.qml" >/dev/null 2>&1; then
            pkill -f "$TARGET/shell.qml" 2>/dev/null || true
            stopped+=("quickshell(previous)")
        fi
    fi

    if [ "$NO_CONFLICTS" -eq 1 ]; then
        if [ "${#stopped[@]}" -gt 0 ]; then
            say "Stopped previous QuickShellUA instance: ${stopped[*]}"
        fi
        return 0
    fi

    scan_conflicts
    if [ "${#CONFLICT_PROCS_FOUND[@]}" -gt 0 ]; then
        say "Detected running conflicting processes: ${CONFLICT_PROCS_FOUND[*]}"
        if ask_yes_no "Stop these running conflicting processes now?"; then
            for proc in "${CONFLICT_PROCS_FOUND[@]}"; do
                if [ "$proc" = "gjs(ags/hyprpanel)" ]; then
                    pkill -f 'gjs.*(ags|hyprpanel)' 2>/dev/null || true
                else
                    pkill -x "$proc" 2>/dev/null || true
                fi
                stopped+=("$proc")
            done
        else
            say "Leaving conflicting processes running."
        fi
    fi
    if [ "${#FOREIGN_QS_FOUND[@]}" -gt 0 ]; then
        warn "Other quickshell instances detected (${FOREIGN_QS_FOUND[*]}). QuickShellUA will not kill foreign quickshell processes automatically."
    fi

    if [ "${#stopped[@]}" -gt 0 ]; then
        say "Stopped processes: ${stopped[*]}"
    fi
}

ensure_hypr_workspace_binds() {
    local hypr_dir="$HYPR_DIR"
    local main_lua="$HYPR_MAIN_LUA"
    local main_conf="$HYPR_MAIN_CONF"
    local target="" kind=""

    if [ "$NO_HYPR_BINDS" -eq 1 ]; then
        say "Skipping Hyprland workspace keybinds (--skip-hypr-binds)."
        return 0
    fi

    if [ -n "${XDG_CURRENT_DESKTOP:-}" ]; then
        case "${XDG_CURRENT_DESKTOP,,}" in
            *hyprland*) ;;
            *)
                say "Skipping Hyprland workspace keybinds (current desktop: $XDG_CURRENT_DESKTOP)."
                return 0
                ;;
        esac
    fi

    if [ -f "$main_lua" ]; then
        target="$main_lua"
        kind="lua"
    elif [ -f "$main_conf" ]; then
        target="$main_conf"
        kind="conf"
    else
        say "No hyprland.lua or hyprland.conf found in $hypr_dir — skipping workspace keybinds."
        say "Create one of those files and re-run install.sh to add Super+1..9/0 workspace binds."
        return 0
    fi

    if ! command -v python3 >/dev/null 2>&1; then
        warn "python3 not found; skipping automatic Hyprland workspace keybinds."
        say "Add Super+1..9/0 workspace binds manually (see docs/quickshellua.lua)."
        return 0
    fi

    local result=""
    if ! result=$(python3 - "$hypr_dir" "$target" "$kind" "$XDG_CONFIG_CANON" "$HOME_CANON" <<'PYEOF'
import glob
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile

hypr_dir = os.path.abspath(sys.argv[1])
target = os.path.abspath(sys.argv[2])
kind = sys.argv[3]
config_home = os.path.abspath(sys.argv[4])
home_dir = os.path.abspath(sys.argv[5])

MARKER = "QuickShellUA workspace binds"

LUA_BLOCK = """-- >>> QuickShellUA workspace binds >>>
for i = 1, 9 do
    hl.bind("SUPER + " .. i, hl.dsp.focus({ workspace = i }))
    hl.bind("SUPER + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end
hl.bind("SUPER + 0", hl.dsp.focus({ workspace = 10 }))
hl.bind("SUPER + SHIFT + 0", hl.dsp.window.move({ workspace = 10 }))
-- <<< QuickShellUA workspace binds <<<
"""

CONF_BLOCK = """# >>> QuickShellUA workspace binds >>>
""" + "".join(
    "unbind = SUPER, %s\nunbind = SUPER, code:%s\nbind = SUPER, code:%s, workspace, %s\n" % (k, c, c, w)
    for k, c, w in [(str(i), str(9 + i), str(i)) for i in range(1, 10)] + [("0", "19", "10")]
) + "".join(
    "unbind = SUPER SHIFT, %s\nunbind = SUPER SHIFT, code:%s\nbind = SUPER SHIFT, code:%s, movetoworkspace, %s\n" % (k, c, c, w)
    for k, c, w in [(str(i), str(9 + i), str(i)) for i in range(1, 10)] + [("0", "19", "10")]
) + "# <<< QuickShellUA workspace binds <<<\n"


def strip_lua_comments(text):
    out = []
    i = 0
    n = len(text)
    while i < n:
        if text.startswith("--", i):
            j = text.find("\n", i)
            if j == -1:
                break
            i = j
            continue
        if text.startswith("[[", i):
            j = text.find("]]", i + 2)
            if j == -1:
                out.append(text[i:])
                break
            out.append(text[i:j + 2])
            i = j + 2
            continue
        ch = text[i]
        if ch in ("\"", "'"):
            quote = ch
            out.append(ch)
            i += 1
            while i < n:
                cur = text[i]
                out.append(cur)
                i += 1
                if cur == "\\" and i < n:
                    out.append(text[i])
                    i += 1
                elif cur == quote:
                    break
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def resolve_candidates(ref, base_file):
    value = ref.strip()
    if not value:
        return []
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ("\"", "'"):
        value = value[1:-1]
    value = value.replace("${HOME}", home_dir).replace("$HOME", home_dir)
    value = value.replace("${XDG_CONFIG_HOME}", config_home).replace("$XDG_CONFIG_HOME", config_home)
    if value == "~":
        value = home_dir
    elif value.startswith("~/"):
        value = os.path.join(home_dir, value[2:])

    base_dir = os.path.dirname(base_file)
    candidates = []
    if os.path.isabs(value):
        candidates.append(value)
        # Handle concatenation suffixes such as cfg .. "/hypr/file.lua".
        stripped = value.lstrip("/")
        candidates.append(os.path.join(config_home, stripped))
        candidates.append(os.path.join(home_dir, stripped))
        candidates.append(os.path.join(home_dir, ".config", stripped))
    else:
        candidates.append(os.path.join(base_dir, value))
        candidates.append(os.path.join(hypr_dir, value))

    resolved = []
    for candidate in candidates:
        candidate = os.path.expanduser(candidate)
        matches = glob.glob(candidate) if any(ch in candidate for ch in "*?[") else [candidate]
        for match in matches:
            if os.path.isfile(match) and os.access(match, os.R_OK):
                real = os.path.realpath(match)
                if real not in resolved:
                    resolved.append(real)
    return resolved


def included_files(path, text, is_lua):
    refs = []
    if is_lua:
        code = strip_lua_comments(text)
        for match in re.finditer(r"(?:pcall\s*\(\s*)?dofile\s*(?:\(\s*|,\s*)([^\n;]+)", code):
            expr = match.group(1)
            for literal in re.finditer(r'"((?:\\.|[^"\\])*)"|\'((?:\\.|[^\'\\])*)\'|\[\[([^\]]*)\]\]', expr):
                refs.extend(g for g in literal.groups() if g is not None)
    else:
        for line in text.splitlines():
            code = line.split("#", 1)[0]
            match = re.match(r"^\s*source\s*=\s*(.+?)\s*$", code, re.IGNORECASE)
            if match:
                refs.append(match.group(1))

    found = []
    for ref in refs:
        for item in resolve_candidates(ref, path):
            if item not in found:
                found.append(item)
    return found


def has_lua_workspace_bind(text):
    code = strip_lua_comments(text)
    if re.search(r"\bworkspace\s*=\s*([\"']1[\"']|1\b)", code):
        return True
    if re.search(r"[\"']workspace[\"'][^\n]*[\"']1[\"']", code):
        return True
    for loop in re.finditer(r"\bfor\s+\w+\s*=\s*1\s*,\s*(?:9|10)\b", code):
        body = code[loop.start():loop.start() + 800]
        if re.search(r"workspace|hl\.dsp\.(?:focus|window\.move)|hl\.bind", body):
            return True
    return False


def has_conf_workspace_bind(text):
    for line in text.splitlines():
        code = line.split("#", 1)[0]
        if not re.match(r"^\s*bind[a-z]*\s*=", code, re.IGNORECASE):
            continue
        if re.search(r"\b(?:workspace|movetoworkspace)\b[^\n]*\b1\b", code, re.IGNORECASE):
            return True
    return False


queue = [(target, kind == "lua")]
visited = set()
found_user_file = None
found_marker_file = None

while queue and found_user_file is None and found_marker_file is None:
    path, is_lua = queue.pop(0)
    real = os.path.realpath(path)
    if real in visited:
        continue
    visited.add(real)
    if len(visited) > 128:
        break
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError:
        continue

    if MARKER in text:
        found_marker_file = path
        break
    if (has_lua_workspace_bind(text) if is_lua else has_conf_workspace_bind(text)):
        found_user_file = path
        break
    for item in included_files(path, text, is_lua):
        queue.append((item, is_lua))

if found_marker_file:
    print("ALREADY\t%s" % found_marker_file)
    sys.exit(0)
if found_user_file:
    print("USER\t%s" % found_user_file)
    sys.exit(0)
if os.path.islink(target):
    print("SYMLINK\t%s" % target)
    sys.exit(0)
if not os.access(target, os.W_OK):
    print("READONLY\t%s" % target)
    sys.exit(0)

try:
    with open(target, "r", encoding="utf-8", errors="replace") as handle:
        original = handle.read()
except OSError as exc:
    sys.stderr.write("Could not read %s: %s\n" % (target, exc))
    sys.exit(1)

block = LUA_BLOCK if kind == "lua" else CONF_BLOCK
updated = original
if updated and not updated.endswith("\n"):
    updated += "\n"
updated += block

tmp_path = None
try:
    fd, tmp_path = tempfile.mkstemp(prefix=".qsua-ws-", dir=os.path.dirname(target))
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        handle.write(updated)
    os.chmod(tmp_path, stat.S_IMODE(os.stat(target).st_mode))
    if kind == "lua":
        luac = shutil.which("luac")
        if luac:
            check = subprocess.run([luac, "-p", tmp_path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if check.returncode != 0:
                sys.stderr.write("Lua syntax check failed for updated %s\n" % target)
                sys.exit(1)
    backup = target + ".qsua-ws.bak"
    if not os.path.exists(backup):
        shutil.copy2(target, backup)
    os.replace(tmp_path, target)
    tmp_path = None
finally:
    if tmp_path and os.path.exists(tmp_path):
        os.unlink(tmp_path)

print("ADDED\t%s\t%s" % (target, backup))
PYEOF
    ); then
        warn "Failed to configure Hyprland workspace keybinds in $target."
        return 0
    fi

    local status="" file="" backup=""
    IFS=$'\t' read -r status file backup <<< "$result"
    case "$status" in
        ADDED)
            say "Added Super+1..9/0 workspace binds to $file (backup: $backup)"
            ;;
        ALREADY)
            say "QuickShellUA workspace binds already present in $file — skipping"
            ;;
        USER)
            say "Workspace keybinds already configured — skipping ($file)"
            ;;
        READONLY)
            warn "$file is not writable; skipping workspace keybinds."
            say "Add Super+1..9/0 workspace binds manually (see docs/quickshellua.lua)."
            ;;
        SYMLINK)
            warn "$file is a symlink; skipping workspace keybinds."
            say "Add Super+1..9/0 workspace binds manually (see docs/quickshellua.lua)."
            ;;
        *)
            warn "Unexpected workspace keybind setup result for $target: $result"
            ;;
    esac
}

configure_hyprland_lua() {
    local hypr_dir="$HYPR_DIR"
    local main_lua="$HYPR_MAIN_LUA"
    local qsua_lua="$hypr_dir/quickshellua.lua"

    mkdir -p -- "$hypr_dir"

    # Copy reference Hyprland 0.57.2+ Lua module. Keep dynamic xdg_config paths
    # untouched on default ~/.config/quickshell; for custom --target, substitute
    # via awk ENVIRON so spaces, '|', '&', '\', and quotes can never break sed.
    if [ -r "$SRC_DIR/docs/quickshellua.lua" ]; then
        cp -p -- "$SRC_DIR/docs/quickshellua.lua" "$qsua_lua"
        if [ "$TARGET" != "$XDG_CONFIG_CANON/quickshell" ]; then
            local escaped_target="" tmp_lua=""
            escaped_target=$(printf '%s' "$TARGET" | sed 's/\\/\\\\/g; s/"/\\"/g')
            tmp_lua=$(mktemp "$hypr_dir/.quickshellua.lua.XXXXXX")
            OBRIY_ESC_TARGET="$escaped_target" awk '
                /^local shell_path = /    { print "local shell_path = \"" ENVIRON["OBRIY_ESC_TARGET"] "/shell.qml\""; next }
                /^local launcher_path = / { print "local launcher_path = \"" ENVIRON["OBRIY_ESC_TARGET"] "/scripts/obriy-launch.sh\""; next }
                /^local plugins_path = /  { print "local plugins_path = \"" ENVIRON["OBRIY_ESC_TARGET"] "/plugins\""; next }
                { print }
            ' "$qsua_lua" > "$tmp_lua"
            chmod 644 "$tmp_lua"
            mv -f -- "$tmp_lua" "$qsua_lua"
        fi
    fi

    if command -v luac >/dev/null 2>&1; then
        if ! luac -p "$qsua_lua" >/dev/null 2>&1; then
            warn "Syntax check failed for generated $qsua_lua"
        fi
    fi

    # Read-only / NixOS Home Manager guard: never fail on /nix/store symlinks
    if [ -L "$main_lua" ] && [[ "$(readlink -f -- "$main_lua" 2>/dev/null || true)" == /nix/store/* ]]; then
        warn "$main_lua is a read-only NixOS/Home Manager symlink."
        say "Add this line to your Hyprland Lua config: pcall(require, \"quickshellua\") -- [QuickShellUA]"
        printf 'GENERATED:%s\n' "$qsua_lua"
        return 0
    fi
    if [ -e "$main_lua" ] && [ ! -w "$main_lua" ]; then
        warn "$main_lua is not writable; skipping automatic include."
        say "Add manually to $main_lua: pcall(require, \"quickshellua\") -- [QuickShellUA]"
        printf 'GENERATED:%s\n' "$qsua_lua"
        return 0
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        warn "python3 not found; skipping automatic Hyprland include."
        say "Add manually to $main_lua: pcall(require, \"quickshellua\") -- [QuickShellUA]"
        printf 'GENERATED:%s\n' "$qsua_lua"
        return 0
    fi

    if ! python3 - "$main_lua" "$qsua_lua" "$NO_CONFLICTS" <<'PYEOF'
import os, re, shutil, subprocess, sys

main_lua = os.path.abspath(sys.argv[1])
qsua_lua = os.path.abspath(sys.argv[2])
keep_existing = sys.argv[3] == "1"
has_luac = shutil.which("luac") is not None

lua_exec_re = re.compile(
    r"^\s*(?:hl\.exec_cmd|exec_cmd|os\.execute)\s*\(.*(?:"
    r"\b(?:caelestia|waybar|ags|astal|hyprpanel|swaync|dunst|mako|eww|"
    r"hyprpaper|swww-daemon|awww-daemon|ironbar|ashell|swaybar|yambar|fnott|noctalia|dms)\b"
    r"|\bqs\s+-c\s+\S+"
    r"|\bquickshell\s+-c\s+\S+"
    r"|\bquickshell\b.*shell\.qml"
    r").*\)\s*(?:--.*)?$",
    re.IGNORECASE,
)
require_qsua_re = re.compile(
    r"^\s*(?:pcall\s*\(\s*require\s*,\s*[\"']quickshellua[\"']\s*\)|require\s*\(?\s*[\"']quickshellua[\"']\s*\)?)\s*(?:--.*)?$"
)
broken_hl_config_re = re.compile(
    r"^\s*(?:pcall\s*\(\s*hl\.config\s*,\s*|hl\.config\s*\(\s*)[\"'][^\"']+[\"']"
)
require_line = 'pcall(require, "quickshellua") -- [QuickShellUA]\n'

def check_lua_syntax(path):
    if not has_luac:
        return True
    res = subprocess.run(["luac", "-p", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return res.returncode == 0

try:
    with open(main_lua, "r", encoding="utf-8", errors="replace") as f:
        main_lines = f.readlines()
except OSError:
    main_lines = []

cleaned = []
commented_items = []
for line in main_lines:
    if require_qsua_re.match(line):
        continue
    if broken_hl_config_re.match(line):
        continue
    if not keep_existing and not line.lstrip().startswith("--") and lua_exec_re.match(line):
        cleaned.append("-- [disabled by QuickShellUA] " + line)
        commented_items.append((main_lua, line.strip()))
    else:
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

modified_files = []
if final_lines != main_lines:
    bak = main_lua + ".quickshellua.bak"
    if os.path.exists(main_lua) and not os.path.exists(bak):
        shutil.copy2(main_lua, bak)
    with open(main_lua, "w", encoding="utf-8") as f:
        f.writelines(final_lines)
    if os.path.exists(bak) and not check_lua_syntax(main_lua):
        shutil.copy2(bak, main_lua)
        print("REVERTED:" + main_lua)
    else:
        modified_files.append(main_lua)

print("GENERATED:" + qsua_lua)
for mf in modified_files:
    print("MODIFIED:" + mf)
for fp, txt in commented_items:
    print("DISABLED:" + fp + "::" + txt)
PYEOF
    then
        warn "Failed to update $main_lua automatically."
    fi
}

configure_hyprland_autostart() {
    local hypr_dir="$HYPR_DIR"
    local main_lua="$HYPR_MAIN_LUA"
    local main_conf="$HYPR_MAIN_CONF"
    local obriy_conf="$hypr_dir/obriy-binds.conf"
    local legacy_qsua_conf="$hypr_dir/quickshellua.conf"

    if [ -f "$main_lua" ]; then
        configure_hyprland_lua
        return 0
    fi

    if [ ! -f "$main_conf" ]; then
        say "No $main_lua or $main_conf found; skipping Hyprland config setup."
        return 0
    fi

    if [ -e "$main_conf" ] && [ ! -w "$main_conf" ]; then
        warn "$main_conf is not writable; skipping automatic include."
        say "Add this line manually at the end of $main_conf: source = $obriy_conf"
        return 0
    fi

    local abs_exec_path="$TARGET/shell.qml"
    local launcher_path="$TARGET/scripts/obriy-launch.sh"
    local launcher_cmd="\"$launcher_path\""
    if [ "$NO_CONFLICTS" -eq 1 ]; then
        launcher_cmd="\"$launcher_path\" --keep-other-shells"
    fi

    mkdir -p -- "$hypr_dir"

    # Build universal drop-in config using explicit modifiers only (no $mainMod/$mod).
    cat > "$obriy_conf" <<EOF
# ============================================================================
# Obriy — Universal Hyprland Drop-In (autostart, keybinds, workspaces, OSD)
# Generated by Obriy install.sh. Safe to re-run; sourced strictly at the very
# end of hyprland.conf so explicit unbind + bind cleanly override defaults.
# ============================================================================

\$obriy_ipc = quickshell ipc -p "$abs_exec_path" call

# --- Hyprland Wallpaper Hygiene (hide built-in blue Hyprland logo/wallpaper) ---
misc {
    disable_hyprland_logo = true
    force_default_wallpaper = 0
}

# --- Autostart (single compositor-driven launch via flock-guarded obriy-launch.sh) ---
exec-once = $launcher_cmd

# --- Obriy Core Keybinds (explicit modifiers, no user variable dependency) ---
unbind = SUPER, C
unbind = SUPER, V
unbind = SUPER, D
unbind = SUPER, A
unbind = SUPER, S
unbind = SUPER, Z
unbind = SUPER, X
unbind = SUPER, L
unbind = SUPER, Escape
unbind = SUPER, F1

bind = SUPER, C,      exec, \$obriy_ipc clipboard toggle
bind = SUPER, D,      exec, \$obriy_ipc palette toggle
bind = SUPER, A,      exec, \$obriy_ipc wallpaper toggle
bind = SUPER, S,      exec, \$obriy_ipc sidebar toggle
bind = SUPER, Z,      exec, \$obriy_ipc dashboard toggle
bind = SUPER, X,      exec, \$obriy_ipc desktopicons toggle
bind = SUPER, L,      exec, \$obriy_ipc lock lock
bind = SUPER, Escape, exec, \$obriy_ipc power toggle
bind = SUPER, F1,     exec, \$obriy_ipc cheatsheet toggle

# --- Native Screenshot Studio & Screen Recording ---
unbind = , Print
unbind = SHIFT, Print
unbind = SUPER SHIFT, S
unbind = SUPER SHIFT, C
unbind = SUPER SHIFT, Q
unbind = SUPER SHIFT, R

bind = , Print,        exec, \$obriy_ipc shot open region
bind = SHIFT, Print,   exec, \$obriy_ipc shot open screen
bind = SUPER SHIFT, S, exec, \$obriy_ipc shot open region
bind = SUPER SHIFT, C, exec, \$obriy_ipc shot open picker
bind = SUPER SHIFT, Q, exec, \$obriy_ipc shot open qr
bind = SUPER SHIFT, R, exec, \$obriy_ipc record toggle
EOF

    if [ "$NO_HYPR_BINDS" -eq 0 ]; then
        cat >> "$obriy_conf" <<'EOF'

# --- Workspaces (physical keycodes code:10..19 work identically on EN/UA/RU layouts) ---
unbind = SUPER, 1
unbind = SUPER, 2
unbind = SUPER, 3
unbind = SUPER, 4
unbind = SUPER, 5
unbind = SUPER, 6
unbind = SUPER, 7
unbind = SUPER, 8
unbind = SUPER, 9
unbind = SUPER, 0
unbind = SUPER, code:10
unbind = SUPER, code:11
unbind = SUPER, code:12
unbind = SUPER, code:13
unbind = SUPER, code:14
unbind = SUPER, code:15
unbind = SUPER, code:16
unbind = SUPER, code:17
unbind = SUPER, code:18
unbind = SUPER, code:19

bind = SUPER, code:10, workspace, 1
bind = SUPER, code:11, workspace, 2
bind = SUPER, code:12, workspace, 3
bind = SUPER, code:13, workspace, 4
bind = SUPER, code:14, workspace, 5
bind = SUPER, code:15, workspace, 6
bind = SUPER, code:16, workspace, 7
bind = SUPER, code:17, workspace, 8
bind = SUPER, code:18, workspace, 9
bind = SUPER, code:19, workspace, 10

unbind = SUPER SHIFT, 1
unbind = SUPER SHIFT, 2
unbind = SUPER SHIFT, 3
unbind = SUPER SHIFT, 4
unbind = SUPER SHIFT, 5
unbind = SUPER SHIFT, 6
unbind = SUPER SHIFT, 7
unbind = SUPER SHIFT, 8
unbind = SUPER SHIFT, 9
unbind = SUPER SHIFT, 0
unbind = SUPER SHIFT, code:10
unbind = SUPER SHIFT, code:11
unbind = SUPER SHIFT, code:12
unbind = SUPER SHIFT, code:13
unbind = SUPER SHIFT, code:14
unbind = SUPER SHIFT, code:15
unbind = SUPER SHIFT, code:16
unbind = SUPER SHIFT, code:17
unbind = SUPER SHIFT, code:18
unbind = SUPER SHIFT, code:19

bind = SUPER SHIFT, code:10, movetoworkspace, 1
bind = SUPER SHIFT, code:11, movetoworkspace, 2
bind = SUPER SHIFT, code:12, movetoworkspace, 3
bind = SUPER SHIFT, code:13, movetoworkspace, 4
bind = SUPER SHIFT, code:14, movetoworkspace, 5
bind = SUPER SHIFT, code:15, movetoworkspace, 6
bind = SUPER SHIFT, code:16, movetoworkspace, 7
bind = SUPER SHIFT, code:17, movetoworkspace, 8
bind = SUPER SHIFT, code:18, movetoworkspace, 9
bind = SUPER SHIFT, code:19, movetoworkspace, 10

unbind = SUPER, Tab
unbind = SUPER SHIFT, Tab
unbind = ALT, Tab
unbind = ALT SHIFT, Tab

bind = SUPER, Tab,       workspace, e+1
bind = SUPER SHIFT, Tab, workspace, e-1
bind = ALT, Tab,         workspace, e+1
bind = ALT SHIFT, Tab,   workspace, e-1
EOF
    fi

    cat >> "$obriy_conf" <<EOF

# --- Native OSD: Audio Output (PipeWire / WirePlumber, overdrive up to 150%) ---
unbind = , XF86AudioRaiseVolume
unbind = , XF86AudioLowerVolume
unbind = , XF86AudioMute

bindel = , XF86AudioRaiseVolume, exec, wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+ && \$obriy_ipc osd showVolume
bindel = , XF86AudioLowerVolume, exec, wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- && \$obriy_ipc osd showVolume
bindl  = , XF86AudioMute,        exec, wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && \$obriy_ipc osd showVolume

# --- Native OSD: Microphone Mute (XF86AudioMicMute + F20 fallback) ---
unbind = , XF86AudioMicMute
unbind = , F20

bindl  = , XF86AudioMicMute,     exec, wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && \$obriy_ipc osd showMic
bindl  = , F20,                  exec, wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && \$obriy_ipc osd showMic

# --- Native OSD: Display Brightness (AMD / Intel / NVIDIA / ACPI via brightnessctl) ---
unbind = , XF86MonBrightnessUp
unbind = , XF86MonBrightnessDown

bindel = , XF86MonBrightnessUp,   exec, brightnessctl set 5%+ && \$obriy_ipc osd showBrightness
bindel = , XF86MonBrightnessDown, exec, brightnessctl set 5%- && \$obriy_ipc osd showBrightness

# --- Native OSD: CapsLock & NumLock (short delay so kernel/Hyprland updates LED state) ---
unbind = , Caps_Lock
unbind = , Num_Lock

bindr  = , Caps_Lock, exec, sh -c 'sleep 0.06 && quickshell ipc -p "$abs_exec_path" call osd showCapsLock'
bindr  = , Num_Lock,  exec, sh -c 'sleep 0.06 && quickshell ipc -p "$abs_exec_path" call osd showNumLock'
EOF

    # Remove obsolete legacy quickshellua.conf replaced by obriy-binds.conf
    if [ -f "$legacy_qsua_conf" ]; then
        rm -f -- "$legacy_qsua_conf"
    fi

    local source_line="source = $obriy_conf"
    if [ "$hypr_dir" = "$HOME_CANON/.config/hypr" ]; then
        source_line="source = ~/.config/hypr/obriy-binds.conf"
    fi

    python3 - "$hypr_dir" "$main_conf" "$obriy_conf" "$source_line" "$NO_CONFLICTS" <<'PYEOF'
import os, re, shutil, sys

hypr_dir = os.path.abspath(sys.argv[1])
main_conf = os.path.abspath(sys.argv[2])
obriy_conf = os.path.abspath(sys.argv[3])
source_line = sys.argv[4]
keep_existing = sys.argv[5] == "1"

conflict_re = re.compile(
    r"^\s*exec(?:-once)?\s*=.*(?:"
    r"\b(?:caelestia|waybar|ags|astal|hyprpanel|swaync|dunst|mako|eww|"
    r"hyprpaper|swaybg|wpaperd|mpvpaper|swww-daemon|awww-daemon|nwg-dock-hyprland|"
    r"ironbar|ashell|swaybar|yambar|fnott|noctalia|dms)\b"
    r"|\bqs\s+-c\s+\S+"
    r"|\bquickshell\s+-c\s+\S+"
    r")",
    re.IGNORECASE,
)
legacy_qsua_exec_re = re.compile(
    r"^\s*exec(?:-once)?\s*=.*(?:\bqsua\b|\bobriy-launch\.sh\b|\bquickshell\b.*shell\.qml)",
    re.IGNORECASE,
)
source_obriy_re = re.compile(
    r"^\s*source\s*=\s*.*(?:quickshellua(?:-[a-z0-9_-]+)?|obriy(?:-binds)?)\.conf\s*(?:#.*)?$",
    re.IGNORECASE,
)
tail_header_re = re.compile(
    r"^\s*#\s*(?:QuickShellUA|Obriy)\s*\(keep at the end\b.*$",
    re.IGNORECASE,
)
ws_block_start_re = re.compile(
    r"^\s*#\s*>>>\s*(?:QuickShellUA|Obriy)\s+workspace\s+binds\s*>>>\s*$",
    re.IGNORECASE,
)
ws_block_end_re = re.compile(
    r"^\s*#\s*<<<\s*(?:QuickShellUA|Obriy)\s+workspace\s+binds\s*<<<\s*$",
    re.IGNORECASE,
)
legacy_qsua_bind_re = re.compile(
    r"^\s*(?:bind[a-z]*|unbind)\s*=.*(?:"
    r"\$qsua_ipc|\bqsua\s+ipc\b|quickshellua\.conf"
    r"|\bquickshell\s+ipc\b.*\bcall\s+(?:clipboard|dashboard|palette|wallpaper|sidebar|desktopicons|power|lock|cheatsheet|shot|record|osd)\b"
    r")",
    re.IGNORECASE,
)
legacy_qsua_var_re = re.compile(
    r"^\s*\$qsua_ipc\s*=",
    re.IGNORECASE,
)
obsolete_dropin_names = {
    "quickshellua.conf",
    "quickshellua-binds.conf",
    "quickshellua-osd.conf",
    "obriy.conf",
}

conf_files = []
for root_dir, _dirs, files in os.walk(hypr_dir):
    for name in sorted(files):
        if not name.endswith(".conf"):
            continue
        fp = os.path.abspath(os.path.join(root_dir, name))
        if fp == obriy_conf:
            continue
        low_name = name.lower()
        if low_name in obsolete_dropin_names or low_name == "obriy-binds.conf":
            try:
                os.unlink(fp)
            except OSError:
                pass
            continue
        conf_files.append(fp)

modified_files = []
commented_items = []

for p in conf_files:
    is_main = (p == main_conf)
    try:
        with open(p, "r", encoding="utf-8", errors="replace") as f:
            orig_lines = f.readlines()
    except OSError:
        continue

    new_lines = []
    changed = False
    in_ws_block = False
    for line in orig_lines:
        stripped = line.lstrip()
        if not is_main:
            if ws_block_start_re.match(line):
                in_ws_block = True
                changed = True
                continue
            if in_ws_block:
                changed = True
                if ws_block_end_re.match(line):
                    in_ws_block = False
                continue
            if (source_obriy_re.match(line)
                    or tail_header_re.match(line)
                    or legacy_qsua_bind_re.match(line)
                    or legacy_qsua_var_re.match(line)
                    or (not stripped.startswith("#") and legacy_qsua_exec_re.match(line))):
                changed = True
                continue
        if not keep_existing and not stripped.startswith("#") and conflict_re.match(line):
            new_lines.append("# [obriy-disabled] " + line)
            commented_items.append((p, line.strip()))
            changed = True
        else:
            new_lines.append(line)

    if changed:
        bak = p + ".obriy.bak"
        if not os.path.exists(bak):
            shutil.copy2(p, bak)
        with open(p, "w", encoding="utf-8") as f:
            f.writelines(new_lines)
        modified_files.append(p)

try:
    with open(main_conf, "r", encoding="utf-8", errors="replace") as f:
        main_lines = f.readlines()
except OSError:
    main_lines = []

cleaned = []
in_legacy_ws_block = False
for line in main_lines:
    if ws_block_start_re.match(line):
        in_legacy_ws_block = True
        continue
    if in_legacy_ws_block:
        if ws_block_end_re.match(line):
            in_legacy_ws_block = False
        continue
    if (source_obriy_re.match(line)
            or tail_header_re.match(line)
            or legacy_qsua_bind_re.match(line)
            or legacy_qsua_var_re.match(line)):
        continue
    if not line.lstrip().startswith("#") and legacy_qsua_exec_re.match(line):
        continue
    cleaned.append(line)

while cleaned and cleaned[-1].strip() == "":
    cleaned.pop()

if cleaned and not cleaned[-1].endswith("\n"):
    cleaned[-1] += "\n"

desired_tail = [
    "\n",
    "# Obriy (keep at the end so unbind/bind override defaults)\n",
    source_line + "\n",
]

final_lines = cleaned + desired_tail
if final_lines != main_lines:
    bak = main_conf + ".obriy.bak"
    if not os.path.exists(bak):
        shutil.copy2(main_conf, bak)
    with open(main_conf, "w", encoding="utf-8") as f:
        f.writelines(final_lines)
    if main_conf not in modified_files:
        modified_files.append(main_conf)

print("GENERATED:" + obriy_conf)
for mf in modified_files:
    print("MODIFIED:" + mf)
for fp, txt in commented_items:
    print("DISABLED:" + fp + "::" + txt)
PYEOF
}

reload_hyprland_if_running() {
    if [ "$DRY" -eq 0 ] && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && command -v hyprctl >/dev/null 2>&1; then
        if hyprctl reload >/dev/null 2>&1 200>&-; then
            say "Reloaded live Hyprland configuration (hyprctl reload)."
        fi
    fi
}

configure_sway_autostart_and_binds() {
    local sway_dir="$SWAY_DIR"
    local sway_conf="$SWAY_MAIN_CONF"
    local sway_dropin="$sway_dir/config.d/90-obriy.conf"
    local legacy_dropin="$sway_dir/config.d/90-obriy-autostart.conf"
    local launcher_path="$TARGET/scripts/obriy-launch.sh"
    local shell_qml="$TARGET/shell.qml"
    local launcher_cmd="\"$launcher_path\""
    [ "$NO_CONFLICTS" -eq 1 ] && launcher_cmd="\"$launcher_path\" --keep-other-shells"

    mkdir -p -- "$sway_dir/config.d"
    if [ ! -f "$sway_conf" ]; then
        if [ -r /etc/sway/config ]; then
            cp -- /etc/sway/config "$sway_conf"
        else
            printf '# Sway configuration\n' > "$sway_conf"
        fi
    fi

    if [ ! -w "$sway_conf" ]; then
        warn "$sway_conf is not writable; skipping Sway configuration."
        return 0
    fi

    rm -f -- "$legacy_dropin"

    cat > "$sway_dropin" <<EOF
# ============================================================================
# Obriy — Sway Drop-In (autostart, keybinds, workspaces, OSD)
# Generated by Obriy install.sh. Included at the very end of ~/.config/sway/config.
# ============================================================================

set \$obriy_ipc quickshell ipc -p "$shell_qml" call

# --- Autostart (single compositor-driven launch via flock-guarded obriy-launch.sh) ---
exec $launcher_cmd

# --- Obriy Shell Overlays (explicit Mod4 + --to-code for EN/UA/RU layout parity) ---
bindsym --to-code Mod4+c exec \$obriy_ipc clipboard toggle
bindsym --to-code Mod4+d exec \$obriy_ipc palette toggle
bindsym --to-code Mod4+a exec \$obriy_ipc wallpaper toggle
bindsym --to-code Mod4+s exec \$obriy_ipc sidebar toggle
bindsym --to-code Mod4+z exec \$obriy_ipc dashboard toggle
bindsym --to-code Mod4+x exec \$obriy_ipc desktopicons toggle
bindsym --to-code Mod4+l exec \$obriy_ipc lock lock
bindsym Mod4+Escape exec \$obriy_ipc power toggle
bindsym Mod4+F1 exec \$obriy_ipc cheatsheet toggle

# --- Native Screenshot Studio & Screen Recording ---
bindsym Print exec \$obriy_ipc shot open region
bindsym Shift+Print exec \$obriy_ipc shot open screen
bindsym --to-code Mod4+Shift+s exec \$obriy_ipc shot open region
bindsym --to-code Mod4+Shift+c exec \$obriy_ipc shot open picker
bindsym --to-code Mod4+Shift+q exec \$obriy_ipc shot open qr
bindsym --to-code Mod4+Shift+r exec \$obriy_ipc record toggle
EOF

    if [ "$NO_HYPR_BINDS" -eq 0 ]; then
        cat >> "$sway_dropin" <<'EOF'

# --- Workspaces (Super + 1..9/0, Super + Shift + 1..9/0, Super+Tab, Alt+Tab) ---
bindsym --to-code Mod4+1 workspace number 1
bindsym --to-code Mod4+2 workspace number 2
bindsym --to-code Mod4+3 workspace number 3
bindsym --to-code Mod4+4 workspace number 4
bindsym --to-code Mod4+5 workspace number 5
bindsym --to-code Mod4+6 workspace number 6
bindsym --to-code Mod4+7 workspace number 7
bindsym --to-code Mod4+8 workspace number 8
bindsym --to-code Mod4+9 workspace number 9
bindsym --to-code Mod4+0 workspace number 10

bindsym --to-code Mod4+Shift+1 move container to workspace number 1
bindsym --to-code Mod4+Shift+2 move container to workspace number 2
bindsym --to-code Mod4+Shift+3 move container to workspace number 3
bindsym --to-code Mod4+Shift+4 move container to workspace number 4
bindsym --to-code Mod4+Shift+5 move container to workspace number 5
bindsym --to-code Mod4+Shift+6 move container to workspace number 6
bindsym --to-code Mod4+Shift+7 move container to workspace number 7
bindsym --to-code Mod4+Shift+8 move container to workspace number 8
bindsym --to-code Mod4+Shift+9 move container to workspace number 9
bindsym --to-code Mod4+Shift+0 move container to workspace number 10

bindsym Mod4+Tab workspace next
bindsym Mod4+Shift+Tab workspace prev
bindsym Mod1+Tab workspace next
bindsym Mod1+Shift+Tab workspace prev
EOF
    fi

    cat >> "$sway_dropin" <<EOF

# --- Media & Brightness with Native OSD ---
bindsym --locked XF86AudioRaiseVolume exec sh -c 'wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+ && quickshell ipc -p "\$1" call osd showVolume' sh "$shell_qml"
bindsym --locked XF86AudioLowerVolume exec sh -c 'wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- && quickshell ipc -p "\$1" call osd showVolume' sh "$shell_qml"
bindsym --locked XF86AudioMute exec sh -c 'wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && quickshell ipc -p "\$1" call osd showVolume' sh "$shell_qml"
bindsym --locked XF86AudioMicMute exec sh -c 'wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && quickshell ipc -p "\$1" call osd showMic' sh "$shell_qml"
bindsym --locked XF86MonBrightnessUp exec sh -c 'brightnessctl set 5%+ && quickshell ipc -p "\$1" call osd showBrightness' sh "$shell_qml"
bindsym --locked XF86MonBrightnessDown exec sh -c 'brightnessctl set 5%- && quickshell ipc -p "\$1" call osd showBrightness' sh "$shell_qml"
EOF

    local include_line="include \"$sway_dropin\""
    if [ "$sway_dir" = "$HOME_CANON/.config/sway" ]; then
        include_line="include ~/.config/sway/config.d/90-obriy.conf"
    fi

    if command -v python3 >/dev/null 2>&1; then
        python3 - "$sway_conf" "$include_line" "$NO_CONFLICTS" <<'PYEOF'
import os, re, shutil, sys

conf_path, include_line, keep_other = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
with open(conf_path, "r", encoding="utf-8", errors="replace") as f:
    orig_lines = f.readlines()

include_re = re.compile(r"^\s*include\s+.*90-obriy(?:-autostart)?\.conf[\"']?\s*(?:#.*)?$", re.IGNORECASE)
header_re = re.compile(r"^\s*#\s*Obriy\s*\(keep at the end\b.*$", re.IGNORECASE)
conflict_exec_re = re.compile(
    r"^\s*exec(?:_always)?\s+.*(?:\b(?:waybar|swaync|dunst|mako|fnott|swaybg|swww-daemon|awww-daemon|hyprpaper|eww|ags|ironbar|yambar)\b)",
    re.IGNORECASE,
)
bar_start_re = re.compile(r"^\s*bar\s*\{\s*(?:#.*)?$")

cleaned = []
in_bar_depth = 0
for line in orig_lines:
    stripped = line.lstrip()
    if include_re.match(line) or header_re.match(line):
        continue
    if not keep_other:
        if in_bar_depth > 0:
            code_part = line.split("#", 1)[0]
            in_bar_depth += code_part.count("{") - code_part.count("}")
            if in_bar_depth < 0:
                in_bar_depth = 0
            cleaned.append("# [obriy-disabled] " + line)
            continue
        if not stripped.startswith("#") and bar_start_re.match(line):
            code_part = line.split("#", 1)[0]
            in_bar_depth = max(1, code_part.count("{") - code_part.count("}"))
            cleaned.append("# [obriy-disabled] " + line)
            continue
        if not stripped.startswith("#") and conflict_exec_re.match(line):
            cleaned.append("# [obriy-disabled] " + line)
            continue
    cleaned.append(line)

while cleaned and cleaned[-1].strip() == "":
    cleaned.pop()
if cleaned and not cleaned[-1].endswith("\n"):
    cleaned[-1] += "\n"

final_lines = cleaned + [
    "\n",
    "# Obriy (keep at the end so keybinds override defaults)\n",
    include_line + "\n",
]

if final_lines != orig_lines:
    bak = conf_path + ".obriy.bak"
    if not os.path.exists(bak):
        shutil.copy2(conf_path, bak)
    with open(conf_path, "w", encoding="utf-8") as f:
        f.writelines(final_lines)
PYEOF
    fi

    say "Configured Sway drop-in: $sway_dropin (included at end of $sway_conf)"
    if [ "$DRY" -eq 0 ] && [ -n "${SWAYSOCK:-}" ] && command -v swaymsg >/dev/null 2>&1; then
        swaymsg reload >/dev/null 2>&1 200>&- || true
    fi
}

configure_niri_autostart_and_binds() {
    local niri_dir="$NIRI_DIR"
    local niri_conf="$NIRI_MAIN_CONF"
    local launcher_path="$TARGET/scripts/obriy-launch.sh"
    local shell_qml="$TARGET/shell.qml"

    mkdir -p -- "$niri_dir"
    if [ ! -f "$niri_conf" ]; then
        printf '// Niri configuration\n' > "$niri_conf"
    fi
    if [ ! -w "$niri_conf" ]; then
        warn "$niri_conf is not writable; skipping Niri configuration."
        return 0
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        warn "python3 not found; skipping Niri configuration in $niri_conf."
        return 0
    fi

    python3 - "$niri_conf" "$launcher_path" "$shell_qml" "$NO_CONFLICTS" "$NO_HYPR_BINDS" <<'PYEOF'
import os, re, shutil, sys

conf_path, launcher, shell_qml, keep_other, skip_ws = (
    sys.argv[1],
    sys.argv[2],
    sys.argv[3],
    sys.argv[4] == "1",
    sys.argv[5] == "1",
)

def kdl_str(val):
    return '"' + val.replace("\\", "\\\\").replace('"', '\\"') + '"'

with open(conf_path, "r", encoding="utf-8", errors="replace") as f:
    orig_lines = f.readlines()

block_start_re = re.compile(r"^\s*//\s*>>>\s*Obriy\s*>>>\s*$")
block_end_re = re.compile(r"^\s*//\s*<<<\s*Obriy\s*<<<\s*$")
legacy_line_re = re.compile(r"obriy-launch\.sh|\[obriy-autostart\]", re.IGNORECASE)
conflict_spawn_re = re.compile(
    r"^\s*spawn-at-startup\s+.*(?:\b(?:waybar|swaync|dunst|mako|fnott|swaybg|swww-daemon|awww-daemon|hyprpaper|eww|ags|ironbar|yambar)\b)",
    re.IGNORECASE,
)

cleaned = []
in_block = False
for line in orig_lines:
    if block_start_re.match(line):
        in_block = True
        continue
    if in_block:
        if block_end_re.match(line):
            in_block = False
        continue
    if legacy_line_re.search(line):
        continue
    if not keep_other and not line.lstrip().startswith("//") and conflict_spawn_re.match(line):
        cleaned.append("// [obriy-disabled] " + line)
        continue
    cleaned.append(line)

while cleaned and cleaned[-1].strip() == "":
    cleaned.pop()
if cleaned and not cleaned[-1].endswith("\n"):
    cleaned[-1] += "\n"

q_launcher = kdl_str(launcher)
q_shell = kdl_str(shell_qml)
spawn_line = (
    f"spawn-at-startup {q_launcher} \"--keep-other-shells\"\n"
    if keep_other
    else f"spawn-at-startup {q_launcher}\n"
)

def ipc_bind(combo, title, *args):
    arg_tokens = " ".join(kdl_str(a) for a in args)
    return f'    {combo} hotkey-overlay-title={kdl_str(title)} {{ spawn "quickshell" "ipc" "-p" {q_shell} "call" {arg_tokens}; }}\n'

block = [
    "\n",
    "// >>> Obriy >>>\n",
    spawn_line,
    "binds {\n",
    ipc_bind("Mod+C", "Clipboard Manager", "clipboard", "toggle"),
    ipc_bind("Mod+D", "App Launcher", "palette", "toggle"),
    ipc_bind("Mod+A", "Wallpaper Studio", "wallpaper", "toggle"),
    ipc_bind("Mod+S", "Side Panel", "sidebar", "toggle"),
    ipc_bind("Mod+Z", "Control Center", "dashboard", "toggle"),
    ipc_bind("Mod+X", "Toggle Desktop Icons", "desktopicons", "toggle"),
    ipc_bind("Mod+L", "Lock Screen", "lock", "lock"),
    ipc_bind("Mod+Escape", "Power Overlay", "power", "toggle"),
    ipc_bind("Mod+F1", "Hotkey Cheatsheet", "cheatsheet", "toggle"),
    ipc_bind("Print", "Screenshot Region", "shot", "open", "region"),
    ipc_bind("Shift+Print", "Screenshot Full Screen", "shot", "open", "screen"),
    ipc_bind("Mod+Shift+S", "Screenshot Region", "shot", "open", "region"),
    ipc_bind("Mod+Shift+C", "Color Picker", "shot", "open", "picker"),
    ipc_bind("Mod+Shift+Q", "QR Code Scanner", "shot", "open", "qr"),
    ipc_bind("Mod+Shift+R", "Toggle Screen Recording", "record", "toggle"),
]

if not skip_ws:
    for i in range(1, 10):
        block.append(f"    Mod+{i} {{ focus-workspace {i}; }}\n")
    block.append("    Mod+0 { focus-workspace 10; }\n")
    for i in range(1, 10):
        block.append(f"    Mod+Shift+{i} {{ move-column-to-workspace {i}; }}\n")
    block.append("    Mod+Shift+0 { move-column-to-workspace 10; }\n")
    block.extend([
        "    Mod+Tab { focus-workspace-down; }\n",
        "    Mod+Shift+Tab { focus-workspace-up; }\n",
        "    Alt+Tab { focus-workspace-down; }\n",
        "    Alt+Shift+Tab { focus-workspace-up; }\n",
    ])

osd_pairs = [
    ("XF86AudioRaiseVolume", "wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+", "showVolume"),
    ("XF86AudioLowerVolume", "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-", "showVolume"),
    ("XF86AudioMute", "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle", "showVolume"),
    ("XF86AudioMicMute", "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle", "showMic"),
    ("XF86MonBrightnessUp", "brightnessctl set 5%+", "showBrightness"),
    ("XF86MonBrightnessDown", "brightnessctl set 5%-", "showBrightness"),
]
for key, hw_cmd, osd_fn in osd_pairs:
    sh_expr = kdl_str(f'{hw_cmd} && quickshell ipc -p "$1" call osd {osd_fn}')
    block.append(f'    {key} allow-when-locked=true {{ spawn "sh" "-c" {sh_expr} "sh" {q_shell}; }}\n')

block.append("}\n")
block.append("// <<< Obriy <<<\n")

final_lines = cleaned + block
if final_lines != orig_lines:
    bak = conf_path + ".obriy.bak"
    if not os.path.exists(bak):
        shutil.copy2(conf_path, bak)
    with open(conf_path, "w", encoding="utf-8") as f:
        f.writelines(final_lines)
PYEOF
    say "Configured Niri autostart and keybinds in: $niri_conf"
}

_start_quickshell_process() {
    local launcher="$TARGET/scripts/obriy-launch.sh"
    if [ -x "$launcher" ]; then
        if [ "$NO_CONFLICTS" -eq 1 ]; then
            "$launcher" --detach --keep-other-shells >/dev/null 2>&1 200>&- || true
        else
            "$launcher" --detach >/dev/null 2>&1 200>&- || true
        fi
    else
        local -a env_args=(
            "QT_QPA_PLATFORM=wayland"
            "MALLOC_ARENA_MAX=2"
            "MALLOC_TRIM_THRESHOLD_=131072"
            "QML_IMPORT_PATH=$TARGET/plugins"
        )
        nohup env "${env_args[@]}" quickshell -p "$TARGET/shell.qml" >/dev/null 2>&1 </dev/null 200>&- &
        disown 2>/dev/null || true
    fi
}

launch_quickshell_now() {
    # Release install.lock strictly before spawning any background shell/daemon
    # so long-lived child processes can never inherit the flock FD.
    release_lock

    if [ -z "${WAYLAND_DISPLAY:-}" ] || [ -z "${XDG_RUNTIME_DIR:-}" ]; then
        warn "WAYLAND_DISPLAY or XDG_RUNTIME_DIR is not set; skipping live launch."
        say "Start manually inside your Wayland session: quickshell -p \"$TARGET/shell.qml\""
        SKIPPED_SUMMARY+=("Live launch (no active Wayland session)")
        return 0
    fi

    disable_conflicting_user_services
    stop_conflicting_processes 1
    sleep 0.4

    _start_quickshell_process

    # Interactive upgrade crash-guard: verify quickshell stays alive for 5s;
    # if it crashes during those 5s in a live Wayland session, roll back to .previous.
    local interactive_upgrade=0
    if [ "$IS_UPGRADE" -eq 1 ] && [ "$DRY" -eq 0 ] && [ "$AUTO_YES" -eq 0 ] \
            && [ -d "$TARGET/.previous" ] && { [ -t 0 ] || ( : </dev/tty ) 2>/dev/null; }; then
        interactive_upgrade=1
    fi

    local alive=1
    if [ "$interactive_upgrade" -eq 1 ]; then
        local sec=0
        for sec in 1 2 3 4 5; do
            sleep 1
            if ! pgrep -f "$TARGET/shell.qml" >/dev/null 2>&1; then
                alive=0
                warn "QuickShellUA exited unexpectedly within ${sec}s after upgrade."
                break
            fi
        done
    else
        sleep 1.8
        pgrep -f "$TARGET/shell.qml" >/dev/null 2>&1 || alive=0
    fi

    local default_wall="$TARGET/assets/obriy-wallpaper.jpg"
    if [ ! -f "$TARGET/settings.json" ] && [ -f "$default_wall" ]; then
        # Native WallpaperLayer renders assets/obriy-wallpaper.jpg automatically;
        # if the user already has swww-daemon running in this Wayland session, sync it too.
        if command -v swww >/dev/null 2>&1 && pgrep -x swww-daemon >/dev/null 2>&1; then
            swww img "$default_wall" >/dev/null 2>&1 200>&- || true
        fi
    fi

    local sock="${XDG_RUNTIME_DIR}/qsua/daemon.sock"
    if [ "$alive" -eq 1 ]; then
        if [ -S "$sock" ]; then
            say "QuickShellUA is running and daemon socket is healthy ($sock)."
        else
            say "QuickShellUA is running (daemon socket initializing)."
        fi
        if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && command -v hyprctl >/dev/null 2>&1; then
            hyprctl reload >/dev/null 2>&1 200>&- || warn "hyprctl reload returned non-zero (continuing)."
        fi
        return 0
    fi

    if [ "$interactive_upgrade" -eq 1 ]; then
        warn "Attempting automatic rollback to previous working snapshot ($TARGET/.previous)..."
        if restore_previous_snapshot "$TARGET/.previous" "$TARGET"; then
            _start_quickshell_process
            sleep 1.5
            if pgrep -f "$TARGET/shell.qml" >/dev/null 2>&1; then
                warn "Rollback succeeded: previous QuickShellUA version is running again."
            else
                warn "Previous version restored, but did not stay running automatically."
            fi
            FAILED_PKGS+=("Upgrade v${APP_VERSION} crashed on startup and was automatically rolled back (run 'qsua doctor' to inspect)")
            return 1
        fi
    fi

    warn "QuickShellUA did not stay running after launch."
    if [ -x "$TARGET/bin/qsua" ]; then
        "$TARGET/bin/qsua" doctor || true
    fi
    return 1
}

check_backlight_permissions

CONFLICTS_HANDLED=0
ensure_conflicts_disabled_once() {
    if [ "$CONFLICTS_HANDLED" -eq 0 ]; then
        CONFLICTS_HANDLED=1
        disable_conflicting_user_services
        disable_conflicting_xdg_autostart
        disable_conflicting_dbus_services
    fi
}

if [ "$NO_AUTOSTART" -eq 0 ]; then
    if [ "$HYPR_MODE" != "none" ]; then
        if ask_yes_no "Configure Obriy in Hyprland ($HYPR_DIR: autostart, keybinds, OSD)?"; then
            ensure_conflicts_disabled_once
            if [ "$NO_HYPR_BINDS" -eq 1 ]; then
                say "Skipping Hyprland workspace keybinds (--skip-hypr-binds)."
            elif [ "$HYPR_MODE" = "lua" ]; then
                ensure_hypr_workspace_binds
            fi
            HYPR_MODIFIED_HEADER=0
            while IFS= read -r line; do
                case "$line" in
                    GENERATED:*)
                        say "Generated Hyprland config: ${line#GENERATED:}"
                        ;;
                    MODIFIED:*)
                        if [ "$HYPR_MODIFIED_HEADER" -eq 0 ]; then
                            HYPR_MODIFIED_HEADER=1
                            say "Updated Hyprland config files (backups saved as *.obriy.bak / *.quickshellua.bak):"
                        fi
                        printf '    - %s\n' "${line#MODIFIED:}"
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
            reload_hyprland_if_running
        fi
    fi

    if [ "$HAS_SWAY_TARGET" -eq 1 ]; then
        if ask_yes_no "Configure Obriy in Sway ($SWAY_DIR: autostart, keybinds, OSD)?"; then
            ensure_conflicts_disabled_once
            configure_sway_autostart_and_binds
        fi
    fi

    if [ "$HAS_NIRI_TARGET" -eq 1 ]; then
        if ask_yes_no "Configure Obriy in Niri ($NIRI_DIR: autostart, keybinds, OSD)?"; then
            ensure_conflicts_disabled_once
            configure_niri_autostart_and_binds
        fi
    fi

    if [ "$HYPR_MODE" = "none" ] && [ "$HAS_SWAY_TARGET" -eq 0 ] && [ "$HAS_NIRI_TARGET" -eq 0 ]; then
        ensure_conflicts_disabled_once
        ensure_hypr_workspace_binds
    fi
fi

# All installation and compositor file writes are complete; release install.lock
# strictly before launching background shell/daemon processes.
release_lock

if [ "$NO_LAUNCH" -eq 0 ]; then
    ACTIVE_COMP_LABEL=$(detect_active_compositor_label)
    if ask_yes_no "Reload ${ACTIVE_COMP_LABEL} and launch Obriy now?"; then
        launch_quickshell_now
    fi
fi

print_install_summary() {
    printf '\n'
    say "=== Obriy Installation Summary ==="
    printf '  Version       : %s (init: %s, pm: %s)\n' "$APP_VERSION" "$INIT_SYSTEM" "$PKG_MANAGER"
    printf '  Target        : %s\n' "$TARGET"
    if [ ! -f "$TARGET/settings.json" ] && [ -f "$TARGET/assets/obriy-wallpaper.jpg" ]; then
        printf '  Defaults      : Desert Gold + %s/assets/obriy-wallpaper.jpg\n' "$TARGET"
    fi
    printf '  Pictures dir  : %s\n' "$PICTURES_DIR"
    if [ -d "$TARGET/.previous" ]; then
        printf '  Rollback      : ./install.sh --rollback (snapshot: %s/.previous)\n' "$TARGET"
    fi
    if [ "${#INSTALLED_SUMMARY[@]}" -gt 0 ]; then
        printf '  Installed     :\n'
        local item=""
        for item in "${INSTALLED_SUMMARY[@]}"; do
            printf '    + %s\n' "$item"
        done
    fi
    if [ "${#SKIPPED_SUMMARY[@]}" -gt 0 ]; then
        printf '  Skipped       :\n'
        local item=""
        for item in "${SKIPPED_SUMMARY[@]}"; do
            printf '    - %s\n' "$item"
        done
    fi
    if [ "${#FAILED_PKGS[@]}" -gt 0 ]; then
        printf '  Needs attention / manual install:\n'
        local item=""
        for item in "${FAILED_PKGS[@]}"; do
            printf '    ! %s\n' "$item"
        done
    fi
}

print_install_summary
say "Start: quickshell -p \"$TARGET/shell.qml\""
say "State saved: $STATE_DIR/state (version=$APP_VERSION, qsua_mode=$QSUA_MODE)"

if [ -x "$TARGET/bin/qsua" ]; then
    say "Running environment diagnostics (qsua doctor)..."
    "$TARGET/bin/qsua" doctor || true
fi
