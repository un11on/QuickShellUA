#!/usr/bin/env bash
# Wayland screen recorder helper for QuickShellUA (RadialPieMenu, IPC, Settings).
# Supports gpu-screen-recorder and wf-recorder with multi-monitor output
# detection, region capture (slurp), system audio / mic, fail-fast startup
# verification, and clean SIGINT MP4 container finalization.
set -u

STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}/qsua-record"
PID_FILE="$STATE_DIR/pid"
FILE_PATH_STORE="$STATE_DIR/file"
START_FILE="$STATE_DIR/started"
BACKEND_FILE="$STATE_DIR/backend"
ERR_LOG="/tmp/qsua-screen-record.err"
mkdir -p "$STATE_DIR"

json_escape() {
    local s="${1-}"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\r'/ }"
    s="${s//$'\n'/ }"
    s="${s//$'\t'/ }"
    printf '%s' "$s"
}

is_truthy() {
    local v="${1-}"
    case "${v,,}" in
        1|true|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

resolve_videos_dir() {
    if [ -n "${XDG_VIDEOS_DIR:-}" ]; then
        printf '%s\n' "$XDG_VIDEOS_DIR"
        return 0
    fi
    local user_dirs="${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs"
    if [ -r "$user_dirs" ]; then
        local line=""
        line=$(grep -E '^XDG_VIDEOS_DIR=' "$user_dirs" | tail -n1 || true)
        if [ -n "$line" ]; then
            line="${line#XDG_VIDEOS_DIR=}"
            line="${line%\"}"
            line="${line#\"}"
            line="${line//\$HOME/$HOME}"
            if [ -n "$line" ]; then
                printf '%s\n' "$line"
                return 0
            fi
        fi
    fi
    printf '%s/Videos\n' "$HOME"
}

resolve_save_dir() {
    local raw="${1:-${QSUA_REC_DIR:-}}"
    raw="${raw#"${raw%%[![:space:]]*}"}"
    raw="${raw%"${raw##*[![:space:]]}"}"
    if [ -z "$raw" ]; then
        printf '%s/Recordings\n' "$(resolve_videos_dir)"
        return 0
    fi
    if [ "$raw" = "~" ]; then
        printf '%s\n' "$HOME"
        return 0
    fi
    if [[ "$raw" == "~/"* ]]; then
        printf '%s/%s\n' "$HOME" "${raw#\~/}"
        return 0
    fi
    raw="${raw//\$HOME/$HOME}"
    printf '%s\n' "$raw"
}

detect_focused_output() {
    if [ -n "${QSUA_REC_OUTPUT:-}" ]; then
        printf '%s\n' "$QSUA_REC_OUTPUT"
        return 0
    fi
    # Primary: compositor-agnostic native `qsua comp focused-output` (Hyprland / Niri / Sway)
    local script_dir qsua_bin="" mon=""
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
    if [ -n "${QSUA_BIN:-}" ] && [ -x "${QSUA_BIN}" ]; then
        qsua_bin="$QSUA_BIN"
    elif [ -x "$script_dir/../bin/qsua" ]; then
        qsua_bin="$script_dir/../bin/qsua"
    elif command -v qsua >/dev/null 2>&1; then
        qsua_bin="$(command -v qsua)"
    fi
    if [ -n "$qsua_bin" ]; then
        mon="$("$qsua_bin" comp focused-output 2>/dev/null | head -n1 | tr -d '\r' || true)"
        if [ -n "$mon" ]; then
            printf '%s\n' "$mon"
            return 0
        fi
    fi
    # Fallback for environments where `qsua` is unavailable
    if command -v niri >/dev/null 2>&1 && [ -n "${NIRI_SOCKET:-}" ] && command -v python3 >/dev/null 2>&1; then
        mon="$(niri msg -j focused-output 2>/dev/null | python3 -c '
import sys, json
try:
    d = json.load(sys.stdin)
    if isinstance(d, dict) and d.get("name"):
        print(d["name"])
except Exception:
    pass
' 2>/dev/null || true)"
        if [ -n "$mon" ]; then
            printf '%s\n' "$mon"
            return 0
        fi
    fi
    if command -v swaymsg >/dev/null 2>&1 && [ -n "${SWAYSOCK:-}" ] && command -v python3 >/dev/null 2>&1; then
        mon="$(swaymsg -t get_outputs 2>/dev/null | python3 -c '
import sys, json
try:
    ms = json.load(sys.stdin)
    f = [m.get("name", "") for m in ms if m.get("focused") and m.get("name")]
    if f:
        print(f[0])
    elif ms and ms[0].get("name"):
        print(ms[0]["name"])
except Exception:
    pass
' 2>/dev/null || true)"
        if [ -n "$mon" ]; then
            printf '%s\n' "$mon"
            return 0
        fi
    fi
    if command -v hyprctl >/dev/null 2>&1; then
        if command -v python3 >/dev/null 2>&1; then
            mon="$(hyprctl -j monitors 2>/dev/null | python3 -c '
import sys, json
try:
    ms = json.load(sys.stdin)
    f = [m.get("name", "") for m in ms if m.get("focused") and m.get("name")]
    if f:
        print(f[0])
    elif ms and ms[0].get("name"):
        print(ms[0]["name"])
except Exception:
    pass
' 2>/dev/null || true)"
        else
            mon="$(hyprctl monitors 2>/dev/null | awk '
                /^Monitor / { cur=$2; if (first=="") first=$2 }
                /focused: yes/ { foc=cur }
                END { if (foc!="") print foc; else if (first!="") print first }
            ' || true)"
        fi
        if [ -n "$mon" ]; then
            printf '%s\n' "$mon"
            return 0
        fi
    fi
    return 0
}

detect_default_sink_monitor() {
    if command -v pactl >/dev/null 2>&1; then
        local sink=""
        sink="$(pactl get-default-sink 2>/dev/null | head -n1 | tr -d '\r' || true)"
        if [ -n "$sink" ]; then
            printf '%s.monitor\n' "$sink"
            return 0
        fi
    fi
    return 0
}

detect_default_mic() {
    if command -v pactl >/dev/null 2>&1; then
        local src=""
        src="$(pactl get-default-source 2>/dev/null | head -n1 | tr -d '\r' || true)"
        if [ -n "$src" ]; then
            printf '%s\n' "$src"
            return 0
        fi
    fi
    return 0
}

extract_err_summary() {
    if [ ! -s "$ERR_LOG" ]; then
        printf '%s' "Recorder exited immediately"
        return 0
    fi
    local msg=""
    msg="$(grep -viE '^(setting codec|using |framerate:|selected region|output #|stream #|side data|cpb properties|\[libx264|choosing sample|^\s*$)' "$ERR_LOG" | tail -n 2 | tr '\n' ' ' || true)"
    if [ -z "$msg" ]; then
        msg="$(tail -n 2 "$ERR_LOG" | tr '\n' ' ' || true)"
    fi
    msg="${msg#"${msg%%[![:space:]]*}"}"
    msg="${msg%"${msg##*[![:space:]]}"}"
    if [ -z "$msg" ]; then
        msg="Recorder exited immediately"
    fi
    printf '%s' "${msg:0:220}"
}

is_running() {
    if [ -r "$PID_FILE" ]; then
        local pid=""
        pid="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            return 0
        fi
        rm -f "$PID_FILE" "$START_FILE" "$BACKEND_FILE"
    fi
    return 1
}

notify_user() {
    local title="$1"
    local body="$2"
    local icon="${3:-media-record}"
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -a "QuickShellUA" -i "$icon" "$title" "$body" >/dev/null 2>&1 &
    fi
}

pick_backend() {
    local pref="${1:-${QSUA_REC_BACKEND:-auto}}"
    case "${pref,,}" in
        gpu-screen-recorder|gsr)
            if command -v gpu-screen-recorder >/dev/null 2>&1; then
                printf '%s\n' "gpu-screen-recorder"
                return 0
            fi
            ;;
        wf-recorder|wf)
            if command -v wf-recorder >/dev/null 2>&1; then
                printf '%s\n' "wf-recorder"
                return 0
            fi
            ;;
        *)
            if command -v gpu-screen-recorder >/dev/null 2>&1; then
                printf '%s\n' "gpu-screen-recorder"
                return 0
            elif command -v wf-recorder >/dev/null 2>&1; then
                printf '%s\n' "wf-recorder"
                return 0
            fi
            ;;
    esac
    return 1
}

cmd_detect() {
    local has_gsr="false" has_wf="false" has_slurp="false" active_auto="" def_dir="" mon=""
    command -v gpu-screen-recorder >/dev/null 2>&1 && has_gsr="true"
    command -v wf-recorder >/dev/null 2>&1 && has_wf="true"
    command -v slurp >/dev/null 2>&1 && has_slurp="true"
    active_auto="$(pick_backend auto || true)"
    def_dir="$(resolve_save_dir "")"
    mon="$(detect_focused_output)"
    printf '{"ok":true,"hasGsr":%s,"hasWf":%s,"hasSlurp":%s,"autoBackend":"%s","defaultDir":"%s","focusedOutput":"%s"}\n' \
        "$has_gsr" "$has_wf" "$has_slurp" \
        "$(json_escape "$active_auto")" \
        "$(json_escape "$def_dir")" \
        "$(json_escape "$mon")"
}

cmd_pick_dir() {
    local start_dir=""
    start_dir="$(resolve_save_dir "${QSUA_REC_DIR:-}")"
    [ -d "$start_dir" ] || start_dir="$HOME"

    local chosen=""
    if command -v zenity >/dev/null 2>&1; then
        if chosen="$(zenity --file-selection --directory --title="QuickShellUA — Recordings folder" --filename="${start_dir%/}/" 2>/dev/null)"; then
            chosen="${chosen%/}"
            if [ -n "$chosen" ]; then
                printf '{"ok":true,"dir":"%s"}\n' "$(json_escape "$chosen")"
                return 0
            fi
        fi
        printf '{"ok":false,"cancelled":true}\n'
        return 0
    elif command -v kdialog >/dev/null 2>&1; then
        if chosen="$(kdialog --getexistingdirectory "$start_dir" --title "QuickShellUA — Recordings folder" 2>/dev/null)"; then
            chosen="${chosen%/}"
            if [ -n "$chosen" ]; then
                printf '{"ok":true,"dir":"%s"}\n' "$(json_escape "$chosen")"
                return 0
            fi
        fi
        printf '{"ok":false,"cancelled":true}\n'
        return 0
    fi
    printf '{"ok":false,"error":"no_dialog","message":"Neither zenity nor kdialog is installed"}\n'
    return 1
}

cmd_status() {
    if is_running; then
        local started=0 now=0 elapsed=0 f="" b=""
        started="$(cat "$START_FILE" 2>/dev/null || echo 0)"
        now="$(date +%s)"
        if [ "$started" -gt 0 ] 2>/dev/null && [ "$now" -ge "$started" ]; then
            elapsed=$((now - started))
        fi
        f="$(cat "$FILE_PATH_STORE" 2>/dev/null || true)"
        b="$(cat "$BACKEND_FILE" 2>/dev/null || true)"
        printf '{"ok":true,"recording":true,"elapsedSec":%d,"file":"%s","dir":"%s","backend":"%s"}\n' \
            "$elapsed" "$(json_escape "$f")" "$(json_escape "$(dirname -- "$f")")" "$(json_escape "$b")"
    else
        printf '{"ok":true,"recording":false,"elapsedSec":0,"file":"","dir":"","backend":""}\n'
    fi
}

cmd_stop() {
    if ! is_running; then
        printf '{"ok":true,"recording":false,"elapsedSec":0,"file":"","dir":"","sizeBytes":0,"backend":""}\n'
        return 0
    fi
    local pid="" f="" b=""
    pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    f="$(cat "$FILE_PATH_STORE" 2>/dev/null || true)"
    b="$(cat "$BACKEND_FILE" 2>/dev/null || true)"

    # SIGINT allows gpu-screen-recorder / wf-recorder to finalize the MP4 container cleanly
    kill -INT "$pid" 2>/dev/null || true
    local i=0
    while [ "$i" -lt 50 ]; do
        if ! kill -0 "$pid" 2>/dev/null; then
            break
        fi
        sleep 0.1
        i=$((i + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill -TERM "$pid" 2>/dev/null || true
        sleep 0.2
    fi
    rm -f "$PID_FILE" "$START_FILE" "$BACKEND_FILE"

    local size_bytes=0 out_dir=""
    if [ -n "$f" ] && [ -f "$f" ]; then
        size_bytes="$(stat -c%s "$f" 2>/dev/null || echo 0)"
        out_dir="$(dirname -- "$f")"
    fi

    if [ "$size_bytes" -gt 0 ] 2>/dev/null; then
        printf '{"ok":true,"recording":false,"elapsedSec":0,"file":"%s","dir":"%s","sizeBytes":%d,"backend":"%s"}\n' \
            "$(json_escape "$f")" "$(json_escape "$out_dir")" "$size_bytes" "$(json_escape "$b")"
        return 0
    fi

    local err_msg=""
    err_msg="$(extract_err_summary)"
    [ -n "$f" ] && [ -f "$f" ] && [ "$size_bytes" -eq 0 ] 2>/dev/null && rm -f "$f"
    notify_user "Screen recording failed" "$err_msg" "dialog-error"
    printf '{"ok":false,"recording":false,"error":"empty_file","message":"%s","file":"%s","dir":"%s","sizeBytes":0,"backend":"%s"}\n' \
        "$(json_escape "$err_msg")" "$(json_escape "$f")" "$(json_escape "$out_dir")" "$(json_escape "$b")"
    return 1
}

cmd_start() {
    if is_running; then
        cmd_status
        return 0
    fi

    local backend_pref="${QSUA_REC_BACKEND:-auto}"
    local backend=""
    if ! backend="$(pick_backend "$backend_pref")"; then
        local hint="Install wf-recorder or gpu-screen-recorder (e.g. sudo pacman -S wf-recorder)"
        notify_user "Screen recorder not installed" "$hint" "dialog-information"
        printf '{"ok":false,"recording":false,"error":"no_recorder","message":"%s"}\n' "$(json_escape "$hint")"
        return 1
    fi

    local fps="${QSUA_REC_FPS:-60}"
    case "$fps" in
        30|60) ;;
        *) fps=60 ;;
    esac

    local rec_audio="1"
    if [ -n "${QSUA_REC_AUDIO:-}" ]; then
        is_truthy "$QSUA_REC_AUDIO" && rec_audio="1" || rec_audio="0"
    fi

    local rec_mic="0"
    if [ -n "${QSUA_REC_MIC:-}" ]; then
        is_truthy "$QSUA_REC_MIC" && rec_mic="1" || rec_mic="0"
    fi

    local mode="${QSUA_REC_MODE:-screen}"
    case "${mode,,}" in
        region) mode="region" ;;
        *) mode="screen" ;;
    esac

    local out_dir="" out_file=""
    out_dir="$(resolve_save_dir "${QSUA_REC_DIR:-}")"
    if ! mkdir -p "$out_dir" 2>/dev/null; then
        local dir_err="Cannot create directory: $out_dir"
        notify_user "Screen recording failed" "$dir_err" "dialog-error"
        printf '{"ok":false,"recording":false,"error":"dir_error","message":"%s"}\n' "$(json_escape "$dir_err")"
        return 1
    fi
    out_file="${out_dir%/}/recording-$(date +%Y-%m-%d_%H-%M-%S).mp4"

    local cmd=()
    if [ "$backend" = "gpu-screen-recorder" ]; then
        cmd=(gpu-screen-recorder)
        if [ "$mode" = "region" ]; then
            if ! command -v slurp >/dev/null 2>&1; then
                local slurp_err="Region mode requires slurp (sudo pacman -S slurp)"
                notify_user "Screen recording failed" "$slurp_err" "dialog-error"
                printf '{"ok":false,"recording":false,"error":"no_slurp","message":"%s","backend":"%s"}\n' \
                    "$(json_escape "$slurp_err")" "$backend"
                return 1
            fi
            local gsr_geom=""
            gsr_geom="$(slurp -f "%wx%h+%x+%y" 2>/dev/null || true)"
            if [ -z "$gsr_geom" ]; then
                printf '{"ok":false,"cancelled":true,"recording":false,"backend":"%s"}\n' "$backend"
                return 0
            fi
            cmd+=(-w region -region "$gsr_geom")
        else
            cmd+=(-w screen)
        fi
        cmd+=(-f "$fps")
        if [ "$rec_audio" = "1" ]; then
            cmd+=(-a default_output)
        fi
        if [ "$rec_mic" = "1" ]; then
            cmd+=(-a default_input)
        fi
        cmd+=(-o "$out_file")
    else
        cmd=(wf-recorder)
        if [ "$mode" = "region" ]; then
            if ! command -v slurp >/dev/null 2>&1; then
                local slurp_err="Region mode requires slurp (sudo pacman -S slurp)"
                notify_user "Screen recording failed" "$slurp_err" "dialog-error"
                printf '{"ok":false,"recording":false,"error":"no_slurp","message":"%s","backend":"%s"}\n' \
                    "$(json_escape "$slurp_err")" "$backend"
                return 1
            fi
            local wf_geom=""
            wf_geom="$(slurp 2>/dev/null || true)"
            if [ -z "$wf_geom" ]; then
                printf '{"ok":false,"cancelled":true,"recording":false,"backend":"%s"}\n' "$backend"
                return 0
            fi
            cmd+=(-g "$wf_geom")
        else
            local mon=""
            mon="$(detect_focused_output)"
            if [ -n "$mon" ]; then
                cmd+=(-o "$mon")
            fi
        fi
        cmd+=(-r "$fps")
        if [ "$rec_audio" = "1" ]; then
            local sink_mon=""
            sink_mon="$(detect_default_sink_monitor)"
            if [ -n "$sink_mon" ]; then
                cmd+=("--audio=${sink_mon}")
            fi
        elif [ "$rec_mic" = "1" ]; then
            local mic_src=""
            mic_src="$(detect_default_mic)"
            if [ -n "$mic_src" ]; then
                cmd+=("--audio=${mic_src}")
            fi
        fi
        cmd+=(-f "$out_file")
    fi

    : > "$ERR_LOG"
    nohup "${cmd[@]}" >"$ERR_LOG" 2>&1 </dev/null &
    local pid=$!

    # Fail-fast verification: ensure the recorder did not immediately crash
    sleep 0.4
    if ! kill -0 "$pid" 2>/dev/null; then
        rm -f "$PID_FILE" "$START_FILE" "$BACKEND_FILE"
        [ -f "$out_file" ] && [ ! -s "$out_file" ] && rm -f "$out_file"
        local err_msg=""
        err_msg="$(extract_err_summary)"
        notify_user "Screen recording failed" "$err_msg" "dialog-error"
        printf '{"ok":false,"recording":false,"error":"start_failed","message":"%s","backend":"%s"}\n' \
            "$(json_escape "$err_msg")" "$(json_escape "$backend")"
        return 1
    fi

    printf '%s\n' "$pid" > "$PID_FILE"
    printf '%s\n' "$out_file" > "$FILE_PATH_STORE"
    date +%s > "$START_FILE"
    printf '%s\n' "$backend" > "$BACKEND_FILE"

    printf '{"ok":true,"recording":true,"elapsedSec":0,"file":"%s","dir":"%s","backend":"%s"}\n' \
        "$(json_escape "$out_file")" "$(json_escape "$out_dir")" "$(json_escape "$backend")"
}

ACTION="toggle"
if [ "$#" -gt 0 ] && [[ "$1" != --* ]]; then
    ACTION="$1"
    shift
fi

while [ "$#" -gt 0 ]; do
    case "$1" in
        --dir)     QSUA_REC_DIR="${2-}"; shift 2 ;;
        --fps)     QSUA_REC_FPS="${2-}"; shift 2 ;;
        --audio)   QSUA_REC_AUDIO="${2-}"; shift 2 ;;
        --mic)     QSUA_REC_MIC="${2-}"; shift 2 ;;
        --mode)    QSUA_REC_MODE="${2-}"; shift 2 ;;
        --backend) QSUA_REC_BACKEND="${2-}"; shift 2 ;;
        --output)  QSUA_REC_OUTPUT="${2-}"; shift 2 ;;
        *) shift ;;
    esac
done

case "$ACTION" in
    start)    cmd_start ;;
    stop)     cmd_stop ;;
    status)   cmd_status ;;
    detect)   cmd_detect ;;
    pick-dir) cmd_pick_dir ;;
    toggle)
        if is_running; then
            cmd_stop
        else
            cmd_start
        fi
        ;;
    *)
        printf '{"ok":false,"recording":false,"error":"unknown_action"}\n'
        exit 1
        ;;
esac
