#!/usr/bin/env bash
# ============================================================================
# obriy-launch.sh — Idempotent Wayland launcher for Obriy (Hyprland/Sway/Niri)
#
# Guarantees:
#   1. Single-flight startup via flock ($XDG_RUNTIME_DIR/obriy-launch.lock).
#   2. Waits up to 5s for WAYLAND_DISPLAY socket readiness + updates D-Bus env.
#   3. Stops competing Wayland shells, bars, notification daemons, wallpaper
#      daemons, legacy quickshellua.service, and stale quickshell instances
#      (unless --keep-other-shells / OBRIY_KEEP_OTHER_SHELLS=1 is set).
#   4. Writes bounded startup diagnostics to $XDG_STATE_HOME/obriy/launch.log.
# ============================================================================
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
SHELL_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd -P)

KEEP_OTHER_SHELLS="${OBRIY_KEEP_OTHER_SHELLS:-0}"
DRY_RUN=0
DETACH=0
WAIT_TIMEOUT_STEPS="${OBRIY_WAYLAND_WAIT_STEPS:-25}" # 25 * 0.2s = 5.0s
QUICKSHELL_BIN="${OBRIY_QUICKSHELL_BIN:-quickshell}"

usage() {
    cat <<'EOF'
Usage: obriy-launch.sh [OPTIONS]
  --shell-dir DIR       Path to Obriy install tree (default: parent of scripts/)
  --keep-other-shells   Do not stop competing Wayland shells/bars/daemons
  --detach              Launch quickshell detached in background and return
  --dry-run             Print planned actions without stopping processes or launching
  -h, --help            Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --shell-dir)
            [ "$#" -ge 2 ] || { printf 'ERROR: --shell-dir requires an argument\n' >&2; exit 2; }
            SHELL_DIR=$2
            shift 2
            ;;
        --keep-other-shells|--no-conflicts|--keep-existing-shell)
            KEEP_OTHER_SHELLS=1
            shift
            ;;
        --detach|--background)
            DETACH=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'ERROR: unknown option: %s\n' "$1" >&2
            exit 2
            ;;
    esac
done

SHELL_QML="${SHELL_DIR%/}/shell.qml"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/obriy"
LOG_FILE="${OBRIY_LOG_FILE:-$STATE_DIR/launch.log}"
LOCK_FILE="${OBRIY_LOCK_FILE:-$RUNTIME_DIR/obriy-launch.lock}"

COMPETING_SYSTEMD_UNITS=(
    waybar.service
    swaync.service
    mako.service
    dunst.service
    fnott.service
    ags.service
    eww.service
    hyprpanel.service
    ashell.service
    ironbar.service
    yambar.service
    hyprpaper.service
    swww.service
    swaybg.service
    wpaperd.service
    caelestia.service
    noctalia.service
    dms.service
    quickshellua.service
)

COMPETING_PROCS=(
    waybar
    swaync
    mako
    dunst
    fnott
    ags
    astal
    eww
    hyprpanel
    ashell
    ironbar
    yambar
    swaybar
    nwg-dock-hyprland
    hyprpaper
    swww-daemon
    awww-daemon
    swaybg
    wpaperd
    mpvpaper
    caelestia
    dms
    noctalia
    noctalia-shell
)

init_log() {
    mkdir -p -- "$(dirname -- "$LOG_FILE")"
    chmod 700 -- "$(dirname -- "$LOG_FILE")" 2>/dev/null || true
    if [ -f "$LOG_FILE" ]; then
        mv -f -- "$LOG_FILE" "${LOG_FILE}.prev" 2>/dev/null || true
    fi
    : > "$LOG_FILE"
}

log() {
    local ts=""
    ts=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf 'now')
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '[obriy-launch] %s\n' "$*"
    else
        printf '[%s] %s\n' "$ts" "$*" >> "$LOG_FILE" 2>/dev/null || true
    fi
}

acquire_lock() {
    if ! command -v flock >/dev/null 2>&1; then
        log "flock not found; continuing without lock ($LOCK_FILE)"
        return 0
    fi
    mkdir -p -- "$(dirname -- "$LOCK_FILE")" 2>/dev/null || true
    exec 9>"$LOCK_FILE"
    if ! flock -n 9; then
        log "Another obriy-launch.sh instance holds $LOCK_FILE; exiting cleanly."
        exit 0
    fi
    log "Acquired launch lock: $LOCK_FILE"
}

release_lock() {
    flock -u 9 2>/dev/null || true
    exec 9>&-
}

wait_for_wayland() {
    local step=0 sock=""
    if [ "$DRY_RUN" -eq 1 ]; then
        log "Dry-run: would wait up to ${WAIT_TIMEOUT_STEPS}x0.2s for WAYLAND_DISPLAY in $RUNTIME_DIR (current: ${WAYLAND_DISPLAY:-unset})"
        return 0
    fi

    while [ "$step" -lt "$WAIT_TIMEOUT_STEPS" ]; do
        if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -d "$RUNTIME_DIR" ]; then
            for sock in "$RUNTIME_DIR"/wayland-*; do
                if [ -S "$sock" ]; then
                    WAYLAND_DISPLAY=$(basename -- "$sock")
                    export WAYLAND_DISPLAY
                    log "Auto-detected WAYLAND_DISPLAY=$WAYLAND_DISPLAY"
                    break
                fi
            done
        fi

        if [ -n "${WAYLAND_DISPLAY:-}" ]; then
            if [ -S "$RUNTIME_DIR/$WAYLAND_DISPLAY" ] || [ -S "$WAYLAND_DISPLAY" ]; then
                log "Wayland socket ready: $WAYLAND_DISPLAY"
                break
            fi
        fi

        step=$((step + 1))
        sleep 0.2
    done

    if [ -z "${WAYLAND_DISPLAY:-}" ]; then
        log "WARNING: WAYLAND_DISPLAY is not set after waiting; attempting launch anyway."
    elif [ ! -S "$RUNTIME_DIR/$WAYLAND_DISPLAY" ] && [ ! -S "$WAYLAND_DISPLAY" ]; then
        log "WARNING: Wayland socket $RUNTIME_DIR/$WAYLAND_DISPLAY not found after wait."
    fi

    if command -v dbus-update-activation-environment >/dev/null 2>&1; then
        local -a dbus_vars=(WAYLAND_DISPLAY XDG_CURRENT_DESKTOP)
        [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && dbus_vars+=(HYPRLAND_INSTANCE_SIGNATURE)
        [ -n "${SWAYSOCK:-}" ] && dbus_vars+=(SWAYSOCK)
        [ -n "${NIRI_SOCKET:-}" ] && dbus_vars+=(NIRI_SOCKET)
        dbus-update-activation-environment --systemd "${dbus_vars[@]}" >/dev/null 2>&1 || true
        log "Updated D-Bus activation environment: ${dbus_vars[*]}"
    fi
}

stop_systemd_conflicts() {
    if [ "$KEEP_OTHER_SHELLS" = "1" ]; then
        log "Skipping competing systemd units (--keep-other-shells)."
        return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
        log "Dry-run: competing systemd user units: ${COMPETING_SYSTEMD_UNITS[*]}"
        return 0
    fi
    if ! command -v systemctl >/dev/null 2>&1; then
        return 0
    fi
    local unit="" stopped=()
    for unit in "${COMPETING_SYSTEMD_UNITS[@]}"; do
        if systemctl --user is-active --quiet "$unit" 2>/dev/null; then
            systemctl --user stop "$unit" >/dev/null 2>&1 || true
            stopped+=("$unit")
        fi
    done
    if [ "${#stopped[@]}" -gt 0 ]; then
        log "Stopped competing systemd user units: ${stopped[*]}"
    fi
}

terminate_pid_list() {
    local label=$1
    shift
    local -a pids=("$@")
    [ "${#pids[@]}" -gt 0 ] || return 0

    local pid="" alive=() step=0
    for pid in "${pids[@]}"; do
        [ -n "$pid" ] || continue
        [ "$pid" != "$$" ] && [ "$pid" != "$PPID" ] || continue
        kill -TERM "$pid" 2>/dev/null || true
    done

    for step in 1 2 3 4 5 6; do
        alive=()
        for pid in "${pids[@]}"; do
            [ -n "$pid" ] || continue
            [ "$pid" != "$$" ] && [ "$pid" != "$PPID" ] || continue
            if kill -0 "$pid" 2>/dev/null; then
                alive+=("$pid")
            fi
        done
        [ "${#alive[@]}" -gt 0 ] || break
        sleep 0.1
    done

    if [ "${#alive[@]}" -gt 0 ]; then
        for pid in "${alive[@]}"; do
            kill -KILL "$pid" 2>/dev/null || true
        done
        log "Force-killed unresponsive $label PIDs: ${alive[*]}"
    else
        log "Stopped $label cleanly (PIDs: ${pids[*]})"
    fi
}

stop_competing_processes() {
    if [ "$DRY_RUN" -eq 1 ]; then
        if [ "$KEEP_OTHER_SHELLS" = "1" ]; then
            log "Dry-run: keeping competing processes (--keep-other-shells); would still stop stale quickshell instances."
        else
            log "Dry-run: competing processes: ${COMPETING_PROCS[*]} gjs(ags/hyprpanel) + stale quickshell"
        fi
        return 0
    fi

    if [ "$KEEP_OTHER_SHELLS" != "1" ]; then
        local proc="" pids_raw=""
        local -a found_pids=()
        for proc in "${COMPETING_PROCS[@]}"; do
            pids_raw=$(pgrep -x "$proc" 2>/dev/null || true)
            if [ -n "$pids_raw" ]; then
                # shellcheck disable=SC2206
                found_pids=($pids_raw)
                terminate_pid_list "$proc" "${found_pids[@]}"
            fi
        done
        pids_raw=$(pgrep -f 'gjs.*(ags|hyprpanel)' 2>/dev/null || true)
        if [ -n "$pids_raw" ]; then
            # shellcheck disable=SC2206
            found_pids=($pids_raw)
            terminate_pid_list "gjs(ags/hyprpanel)" "${found_pids[@]}"
        fi
    fi

    # Always stop stale/duplicate quickshell instances so restarts never stack two shells.
    trap '' HUP
    local qs_raw=""
    local -a qs_pids=()
    qs_raw=$(pgrep -x quickshell 2>/dev/null || true)
    if [ -n "$qs_raw" ]; then
        # shellcheck disable=SC2206
        qs_pids=($qs_raw)
        terminate_pid_list "quickshell" "${qs_pids[@]}"
    fi
}

export QT_QPA_PLATFORM=wayland
export MALLOC_ARENA_MAX=2
export MALLOC_TRIM_THRESHOLD_=131072
if [ -d "${SHELL_DIR%/}/plugins" ]; then
    case ":${QML_IMPORT_PATH:-}:" in
        *":${SHELL_DIR%/}/plugins:"*) ;;
        *) export QML_IMPORT_PATH="${SHELL_DIR%/}/plugins${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}" ;;
    esac
fi

if [ "$DRY_RUN" -eq 0 ]; then
    init_log
fi

log "Starting Obriy launcher (shell_dir=$SHELL_DIR, shell_qml=$SHELL_QML, log=$LOG_FILE, lock=$LOCK_FILE, keep_other_shells=$KEEP_OTHER_SHELLS)"
acquire_lock

if [ ! -f "$SHELL_QML" ]; then
    log "ERROR: shell.qml not found at $SHELL_QML"
    printf 'ERROR: Obriy shell.qml not found at %s\n' "$SHELL_QML" >&2
    release_lock
    exit 1
fi

wait_for_wayland
stop_systemd_conflicts
stop_competing_processes

if [ "$DRY_RUN" -eq 1 ]; then
    log "Dry-run: would exec: $QUICKSHELL_BIN -p $SHELL_QML"
    release_lock
    exit 0
fi

if ! command -v "$QUICKSHELL_BIN" >/dev/null 2>&1; then
    log "ERROR: quickshell binary not found: $QUICKSHELL_BIN"
    printf 'ERROR: quickshell binary not found: %s\n' "$QUICKSHELL_BIN" >&2
    release_lock
    exit 1
fi

log "Launching: $QUICKSHELL_BIN -p $SHELL_QML (detach=$DETACH)"
release_lock

if [ "$DETACH" -eq 1 ]; then
    nohup "$QUICKSHELL_BIN" -p "$SHELL_QML" >>"$LOG_FILE" 2>&1 </dev/null &
    disown 2>/dev/null || true
    exit 0
fi

exec "$QUICKSHELL_BIN" -p "$SHELL_QML" >>"$LOG_FILE" 2>&1
