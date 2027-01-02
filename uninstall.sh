#!/usr/bin/env bash
# QuickShellUA uninstaller. Removes files listed in the installation manifest.
set -euo pipefail
export LC_ALL=C

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
TARGET=""
TARGET_SET=0
STATE_BASE=""
STATE_DIR=""
LOCK_FILE=""
LOCK_HELD=0
LOCK_WAIT_SECS="${QSUA_LOCK_WAIT_SECS:-30}"
DRY=0; PURGE=0; PURGE_SECRETS=0; YES=0; RESTORE=""
say(){ printf '==> %s\n' "$*"; }
warn(){ printf 'WARNING: %s\n' "$*" >&2; }
die(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# shellcheck source=scripts/lib/target_safety.sh
[ -r "$SCRIPT_DIR/scripts/lib/target_safety.sh" ] || die "Missing scripts/lib/target_safety.sh next to uninstall.sh."
. "$SCRIPT_DIR/scripts/lib/target_safety.sh"

usage(){
    local home_display="${HOME:-<HOME>}"
    local config_display="${XDG_CONFIG_HOME:-$home_display/.config}"
    cat <<EOF
Usage: ./uninstall.sh [OPTIONS]
  --target DIR       Target directory (default: ${config_display}/quickshell)
  --dry-run          Show what would be removed/restored; change nothing
  --purge            Also delete settings.json, widgets.json, palette.json, notes/tasks,
                     generated cava configs, and clip-d runtime socket
                     (requires typing PURGE unless --yes is given; preserves ai_secrets.json
                     unless --purge-secrets is also passed)
  --purge-secrets    With --purge, also delete ai_secrets.json (AI API keys)
  --yes              Skip --purge confirmation (use only in trusted automation)
  --restore BACKUP   Restore a directory from an install/uninstall backup.
                     Use "latest" for the newest install-* backup.
  -h, --help         Show this help
EOF
}
while [ $# -gt 0 ]; do
    case "$1" in
        --target) [ $# -ge 2 ] || die "--target needs a directory"; TARGET="$2"; TARGET_SET=1; shift 2 ;;
        --target=*) TARGET="${1#*=}"; TARGET_SET=1; shift ;;
        --dry-run) DRY=1; shift ;;
        --purge) PURGE=1; shift ;;
        --purge-secrets) PURGE_SECRETS=1; shift ;;
        -y|--yes) YES=1; shift ;;
        --restore) [ $# -ge 2 ] || die "--restore needs a backup directory (or 'latest')"; RESTORE="$2"; shift 2 ;;
        --restore=*) RESTORE="${1#*=}"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done
[ "${EUID:-$(id -u)}" -ne 0 ] || die "Do not run as root."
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
qsua_validate_target_safety "$TARGET" "$SCRIPT_DIR" "$STATE_BASE"
if [ -e "$TARGET" ] && [ ! -d "$TARGET" ]; then die "Target exists and is not a directory: $TARGET"; fi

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

acquire_lock

# ----- Restore from backup -----
if [ -n "$RESTORE" ]; then
    if [ "$RESTORE" = "latest" ]; then
        [ -d "$STATE_BASE" ] || die "Backup directory not found: $STATE_BASE"
        RESTORE=$(find "$STATE_BASE" -mindepth 1 -maxdepth 1 -type d -name 'install-*' -printf '%T@ %p\n' 2>/dev/null | sort -nr | sed -n '1s/^[^ ]* //p')
        [ -n "$RESTORE" ] || die "No install-* backups found in $STATE_BASE"
    fi
    BACKUP_SOURCE=$(qsua_canonicalize_path "$RESTORE" "Backup source")
    [ -d "$BACKUP_SOURCE" ] || die "Backup directory does not exist: $BACKUP_SOURCE"
    if [ "$BACKUP_SOURCE" = "$STATE_BASE" ] || ! qsua_path_within "$BACKUP_SOURCE" "$STATE_BASE"; then
        die "Refusing to restore from outside the backup directory ($STATE_BASE): $BACKUP_SOURCE"
    fi
    SRC="$BACKUP_SOURCE/quickshell"
    if [ -e "$SRC" ] || [ -L "$SRC" ]; then
        [ ! -L "$SRC" ] || die "Backup source must not be a symlink: $SRC"
        [ -d "$SRC" ] || die "Backup source is not a directory: $SRC"
        SRC=$(realpath -e -- "$SRC") || die "Could not resolve backup source: $SRC"
        qsua_path_within "$SRC" "$BACKUP_SOURCE" || die "Backup source escapes backup directory: $SRC"
    else
        SRC=$BACKUP_SOURCE
    fi
    [ -n "$(find "$SRC" -mindepth 1 -maxdepth 1 -print -quit)" ] || die "Backup has no files to restore: $BACKUP_SOURCE"
    say "Restore source: $SRC"
    say "Restore target: $TARGET"
    if [ "$DRY" -eq 1 ]; then say "Dry run: target would be restored from $SRC"; exit 0; fi
    mkdir -p -- "$(dirname -- "$TARGET")"
    qsua_recheck_target "$TARGET"
    R_STAGE=""
    R_SAFETY=""
    R_MOVED=0
    # shellcheck disable=SC2317 # invoked via trap restore_cleanup EXIT
    restore_cleanup() {
        [ -z "$R_STAGE" ] || [ ! -d "$R_STAGE" ] || rm -rf -- "$R_STAGE"
        if [ "$R_MOVED" -eq 1 ] && [ ! -e "$TARGET" ] && [ -n "$R_SAFETY" ] && [ -d "$R_SAFETY" ]; then
            mv -- "$R_SAFETY" "$TARGET" 2>/dev/null || true
        fi
        release_lock
    }
    trap restore_cleanup EXIT
    R_STAGE=$(mktemp -d "$(dirname -- "$TARGET")/.quickshellua-restore.XXXXXX")
    cp -a -- "$SRC/." "$R_STAGE/" || die "Could not stage restore backup"
    if [ -e "$TARGET" ]; then
        mkdir -p -- "$STATE_BASE"; chmod 700 -- "$STATE_BASE" 2>/dev/null || true
        R_SAFETY_DIR=$(mktemp -d "$STATE_BASE/before-restore-$(date +%Y%m%d-%H%M%S).XXXXXX")
        if ! mv -- "$TARGET" "$R_SAFETY_DIR/quickshell"; then
            rmdir -- "$R_SAFETY_DIR" 2>/dev/null || true
            die "Could not move current target aside"
        fi
        R_SAFETY="$R_SAFETY_DIR/quickshell"; R_MOVED=1
        say "Current target saved at: $R_SAFETY"
    fi
    if ! mv -- "$R_STAGE" "$TARGET"; then die "Restore failed; previous target was put back when possible"; fi
    R_STAGE=""; R_MOVED=0
    say "Restored QuickShellUA data into $TARGET"
    exit 0
fi

[ -d "$TARGET" ] || { say "Nothing to uninstall: $TARGET"; exit 0; }
MANIFEST="$TARGET/.quickshellua-manifest"
if [ ! -f "$MANIFEST" ] || ! head -n1 "$MANIFEST" | grep -q '^# QuickShellUA manifest'; then
    die "No QuickShellUA manifest in $TARGET; refusing to guess."
fi

# Read recorded qsua_sha256 from state file as fallback if absent from manifest
STATE_FILE="$STATE_DIR/state"
STATE_QSUA_SHA=""
if [ -r "$STATE_FILE" ]; then
    while IFS='=' read -r k v; do
        if [ "$k" = "qsua_sha256" ]; then
            STATE_QSUA_SHA="$v"
            break
        fi
    done < "$STATE_FILE"
fi

RUNTIME_RE='^(settings\.json|widgets\.json|widgets\.json\.bak|palette\.json|ai_secrets\.json|ai_secrets\.json\.tmp|widget-notes-.*\.txt|widget-tasks-.*\.json|widget-cava-.*\.conf)$'
REMOVE=()
MANIFEST_QSUA_SHA=""
while IFS= read -r line; do
    if [[ "$line" =~ ^#\ binary\ \ ([0-9a-f]{64})\ \ bin/qsua$ ]]; then
        MANIFEST_QSUA_SHA="${BASH_REMATCH[1]}"
        continue
    fi
    case "$line" in ''|'#'*) continue ;; esac
    [[ "$line" =~ ^[0-9a-f]{64}\ \ (.+)$ ]] || die "Malformed manifest line: $line"
    rel="${BASH_REMATCH[1]}"
    qsua_validate_rel_path "$rel" "manifest path"
    if [ "$PURGE" -eq 0 ] && [[ "$(basename -- "$rel")" =~ $RUNTIME_RE ]]; then continue; fi
    if bad=$(qsua_first_symlink_parent "$TARGET" "$rel"); then
        warn "Skipping manifest entry with symlinked directory inside target: $bad"
        continue
    fi
    [ -e "$TARGET/$rel" ] || [ -L "$TARGET/$rel" ] || continue
    REMOVE+=("$TARGET/$rel")
done < "$MANIFEST"

# Verify bin/qsua SHA256 against manifest/state before scheduling removal.
EXPECTED_QSUA_SHA="${MANIFEST_QSUA_SHA:-$STATE_QSUA_SHA}"
REMOVE_QSUA=0
if [ -f "$TARGET/bin/qsua" ] && [ ! -L "$TARGET/bin/qsua" ]; then
    if [ -n "$EXPECTED_QSUA_SHA" ] && command -v sha256sum >/dev/null 2>&1; then
        ACTUAL_QSUA_SHA=$(sha256sum -- "$TARGET/bin/qsua" | awk '{print $1}')
        if [ "$ACTUAL_QSUA_SHA" = "$EXPECTED_QSUA_SHA" ]; then
            REMOVE_QSUA=1
            REMOVE+=("$TARGET/bin/qsua")
        else
            warn "Keeping $TARGET/bin/qsua: SHA256 mismatch (expected $EXPECTED_QSUA_SHA, got $ACTUAL_QSUA_SHA)."
        fi
    else
        warn "Keeping $TARGET/bin/qsua: no recorded SHA256 in manifest/state."
    fi
fi

# Check ~/.local/bin/wave symlink: remove ONLY if readlink -f resolves inside $TARGET.
WAVE_LINK="$HOME_CANON/.local/bin/wave"
REMOVE_WAVE=0
if [ -L "$WAVE_LINK" ]; then
    WAVE_RESOLVED=$(readlink -f -- "$WAVE_LINK" 2>/dev/null || true)
    if [ -n "$WAVE_RESOLVED" ] && qsua_path_within "$WAVE_RESOLVED" "$TARGET"; then
        REMOVE_WAVE=1
    else
        warn "Keeping $WAVE_LINK: points outside $TARGET (${WAVE_RESOLVED:-unresolved})."
    fi
fi

AI_SECRETS_FOUND=0
[ -f "$TARGET/ai_secrets.json" ] && AI_SECRETS_FOUND=1
CLIP_SOCK=""
if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "$XDG_RUNTIME_DIR/qsua-clip.sock" ]; then
    CLIP_SOCK="$XDG_RUNTIME_DIR/qsua-clip.sock"
fi

if [ "$PURGE" -eq 1 ]; then
    while IFS= read -r -d '' f; do REMOVE+=("$f"); done < <(
        find "$TARGET" -maxdepth 1 -type f \( -name 'settings.json' -o -name 'widgets.json' -o -name 'widgets.json.bak' \
            -o -name 'palette.json' -o -name 'widget-notes-*.txt' -o -name 'widget-tasks-*.json' -o -name 'widget-cava-*.conf' \) -print0
    )
    if [ "$PURGE_SECRETS" -eq 1 ]; then
        [ ! -f "$TARGET/ai_secrets.json" ] || REMOVE+=("$TARGET/ai_secrets.json")
        [ ! -f "$TARGET/ai_secrets.json.tmp" ] || REMOVE+=("$TARGET/ai_secrets.json.tmp")
    fi
fi

# Stop ONLY processes belonging strictly to $TARGET ($TARGET/shell.qml or $TARGET/bin/qsua).
stop_own_processes() {
    local pdir="" pid="" cmd=""
    local -a own_pids=()
    local -a own_desc=()
    for pdir in /proc/[0-9]*; do
        pid="${pdir#/proc/}"
        [ "$pid" != "$$" ] || continue
        [ -r "$pdir/cmdline" ] || continue
        cmd=$(tr '\0' ' ' < "$pdir/cmdline" 2>/dev/null || true)
        case "$cmd" in
            *"$TARGET/shell.qml"*|*"$TARGET/bin/qsua"*)
                own_pids+=("$pid")
                own_desc+=("pid=$pid")
                ;;
        esac
    done
    if [ "${#own_pids[@]}" -eq 0 ]; then
        return 0
    fi
    if [ "$DRY" -eq 1 ]; then
        say "Dry run: would stop own QuickShellUA processes for $TARGET: ${own_desc[*]}"
        return 0
    fi
    for pid in "${own_pids[@]}"; do
        kill "$pid" 2>/dev/null || true
    done
    sleep 0.3
    say "Stopped own QuickShellUA processes for $TARGET: ${own_desc[*]}"
}

# Pure-awk fallback for restoring Hyprland configs when python3 is unavailable.
restore_hyprland_config_awk() {
    local hypr_dir=$1 main_lua=$2 main_conf=$3
    local fp="" tmp=""
    while IFS= read -r -d '' fp; do
        tmp=$(mktemp "$hypr_dir/.qsua-restore.XXXXXX")
        case "$fp" in
            *.lua)
                awk -v is_main="$([ "$fp" = "$main_lua" ] && printf 1 || printf 0)" '
                    { lines[NR] = $0 }
                    END {
                        n = 0
                        skipws = 0
                        for (i = 1; i <= NR; i++) {
                            line = lines[i]
                            if (line ~ /^[[:space:]]*--[[:space:]]*>>>[[:space:]]*QuickShellUA workspace binds[[:space:]]*>>>[[:space:]]*$/) { skipws = 1; continue }
                            if (skipws == 1) {
                                if (line ~ /^[[:space:]]*--[[:space:]]*<<<[[:space:]]*QuickShellUA workspace binds[[:space:]]*<<<[[:space:]]*$/) skipws = 0
                                continue
                            }
                            if (is_main == 1 && line ~ /^[[:space:]]*(pcall[[:space:]]*\([[:space:]]*require[[:space:]]*,[[:space:]]*["'\'']quickshellua["'\''][[:space:]]*\)|require[[:space:]]*\(?[[:space:]]*["'\'']quickshellua["'\''][[:space:]]*\)?)[[:space:]]*(--.*)?$/) {
                                if (n > 0 && out[n] ~ /^[[:space:]]*--[[:space:]]*QuickShellUA/) n--
                                while (n > 0 && out[n] ~ /^[[:space:]]*$/) n--
                                continue
                            }
                            if (is_main == 1 && line ~ /^[[:space:]]*--[[:space:]]*QuickShellUA/ && i < NR && lines[i + 1] ~ /quickshellua/) continue
                            sub(/^--[[:space:]]*\[disabled by QuickShellUA\][[:space:]]?/, "", line)
                            out[++n] = line
                        }
                        for (i = 1; i <= n; i++) print out[i]
                    }
                ' "$fp" > "$tmp"
                ;;
            *.conf)
                awk -v is_main="$([ "$fp" = "$main_conf" ] && printf 1 || printf 0)" '
                    { lines[NR] = $0 }
                    END {
                        n = 0
                        skipws = 0
                        for (i = 1; i <= NR; i++) {
                            line = lines[i]
                            low = tolower(line)
                            if (line ~ /^[[:space:]]*#[[:space:]]*>>>[[:space:]]*(QuickShellUA|Obriy) workspace binds[[:space:]]*>>>[[:space:]]*$/) { skipws = 1; continue }
                            if (skipws == 1) {
                                if (line ~ /^[[:space:]]*#[[:space:]]*<<<[[:space:]]*(QuickShellUA|Obriy) workspace binds[[:space:]]*<<<[[:space:]]*$/) skipws = 0
                                continue
                            }
                            if (is_main == 1 && low ~ /^[[:space:]]*source[[:space:]]*=.*(quickshellua|obriy-binds)\.conf[[:space:]]*(#.*)?$/) {
                                if (n > 0 && out[n] ~ /^[[:space:]]*#[[:space:]]*(QuickShellUA|Obriy)/) n--
                                while (n > 0 && out[n] ~ /^[[:space:]]*$/) n--
                                continue
                            }
                            if (is_main == 1 && line ~ /^[[:space:]]*#[[:space:]]*(QuickShellUA|Obriy)/ && i < NR && tolower(lines[i + 1]) ~ /^[[:space:]]*source[[:space:]]*=.*(quickshellua|obriy-binds)\.conf/) continue
                            sub(/^#[[:space:]]*(\[obriy-disabled\]|\[disabled by (QuickShellUA|Obriy)\]|disabled by (QuickShellUA|Obriy):)[[:space:]]?/, "", line)
                            out[++n] = line
                        }
                        for (i = 1; i <= n; i++) print out[i]
                    }
                ' "$fp" > "$tmp"
                ;;
        esac
        if ! cmp -s -- "$fp" "$tmp"; then
            if [[ "$fp" == *.lua ]] && command -v luac >/dev/null 2>&1; then
                if ! luac -p "$tmp" >/dev/null 2>&1; then
                    rm -f -- "$tmp"
                    continue
                fi
            fi
            mv -- "$tmp" "$fp"
            printf 'RESTORED:%s\n' "$fp"
        else
            rm -f -- "$tmp"
        fi
    done < <(find "$hypr_dir" -type f \( -name '*.lua' -o -name '*.conf' \) -print0 | sort -z)
    return 0
}

restore_hyprland_config() {
    local hypr_dir="$XDG_CONFIG_CANON/hypr"
    local main_lua="$hypr_dir/hyprland.lua"
    local qsua_lua="$hypr_dir/quickshellua.lua"
    local main_conf="$hypr_dir/hyprland.conf"
    local obriy_conf="$hypr_dir/obriy-binds.conf"
    local qsua_conf="$hypr_dir/quickshellua.conf"

    local sway_dir="$XDG_CONFIG_CANON/sway"
    local sway_conf="$sway_dir/config"
    local sway_dropin=""
    for sway_dropin in "$sway_dir/config.d/90-obriy.conf" "$sway_dir/config.d/90-obriy-autostart.conf"; do
        if [ -f "$sway_dropin" ]; then
            if [ "$DRY" -eq 1 ]; then
                say "Dry run: would remove $sway_dropin"
            else
                rm -f -- "$sway_dropin"
                say "Removed $sway_dropin"
            fi
        fi
    done
    if [ -f "$sway_conf" ] && [ -w "$sway_conf" ]; then
        if [ "$DRY" -eq 1 ]; then
            say "Dry run: would restore Sway config $sway_conf"
        else
            local tmp_sway=""
            tmp_sway=$(mktemp "$sway_dir/.obriy-sway-restore.XXXXXX")
            awk '
                { lines[NR] = $0 }
                END {
                    n = 0
                    for (i = 1; i <= NR; i++) {
                        line = lines[i]
                        low = tolower(line)
                        if (low ~ /^[[:space:]]*include[[:space:]]+.*90-obriy(-autostart)?\.conf["'\'']?[[:space:]]*(#.*)?$/) {
                            if (n > 0 && out[n] ~ /^[[:space:]]*#[[:space:]]*Obriy/) n--
                            while (n > 0 && out[n] ~ /^[[:space:]]*$/) n--
                            continue
                        }
                        if (line ~ /^[[:space:]]*#[[:space:]]*Obriy/ && i < NR && tolower(lines[i + 1]) ~ /^[[:space:]]*include[[:space:]]+.*90-obriy/) continue
                        sub(/^#[[:space:]]*\[obriy-disabled\][[:space:]]?/, "", line)
                        out[++n] = line
                    }
                    for (i = 1; i <= n; i++) print out[i]
                }
            ' "$sway_conf" > "$tmp_sway"
            if ! cmp -s -- "$sway_conf" "$tmp_sway"; then
                mv -- "$tmp_sway" "$sway_conf"
                say "Restored Sway config: $sway_conf"
            else
                rm -f -- "$tmp_sway"
            fi
        fi
    fi

    local niri_conf="$XDG_CONFIG_CANON/niri/config.kdl"
    if [ -f "$niri_conf" ] && [ -w "$niri_conf" ]; then
        if grep -qE '(>>> Obriy >>>|\[obriy-autostart\]|\[obriy-disabled\])' "$niri_conf" 2>/dev/null; then
            if [ "$DRY" -eq 1 ]; then
                say "Dry run: would restore Niri config $niri_conf"
            else
                local tmp_niri=""
                tmp_niri=$(mktemp "$XDG_CONFIG_CANON/niri/.obriy-restore.XXXXXX")
                awk '
                    /^[[:space:]]*\/\/[[:space:]]*>>>[[:space:]]*Obriy[[:space:]]*>>>[[:space:]]*$/ { skip = 1; next }
                    skip == 1 {
                        if ($0 ~ /^[[:space:]]*\/\/[[:space:]]*<<<[[:space:]]*Obriy[[:space:]]*<<<[[:space:]]*$/) skip = 0
                        next
                    }
                    /\[obriy-autostart\]/ { next }
                    {
                        line = $0
                        sub(/^\/\/[[:space:]]*\[obriy-disabled\][[:space:]]?/, "", line)
                        lines[++n] = line
                    }
                    END {
                        while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
                        for (i = 1; i <= n; i++) print lines[i]
                    }
                ' "$niri_conf" > "$tmp_niri"
                mv -- "$tmp_niri" "$niri_conf"
                say "Restored Niri config: $niri_conf"
            fi
        fi
    fi

    [ -d "$hypr_dir" ] || return 0

    if [ "$DRY" -eq 1 ]; then
        [ ! -f "$qsua_lua" ] || say "Dry run: would remove $qsua_lua"
        [ ! -f "$main_lua" ] || say "Dry run: would remove 'pcall(require, \"quickshellua\")' and restore '-- [disabled by QuickShellUA]' lines under $hypr_dir"
        [ ! -f "$obriy_conf" ] || say "Dry run: would remove $obriy_conf"
        [ ! -f "$qsua_conf" ] || say "Dry run: would remove $qsua_conf"
        [ ! -f "$main_conf" ] || say "Dry run: would remove 'source = .../obriy-binds.conf' and restore '# [disabled by Obriy]' lines under $hypr_dir"
        return 0
    fi

    if [ -f "$qsua_lua" ]; then
        rm -f -- "$qsua_lua"
        say "Removed $qsua_lua"
    fi
    if [ -f "$obriy_conf" ]; then
        rm -f -- "$obriy_conf"
        say "Removed $obriy_conf"
    fi
    if [ -f "$qsua_conf" ]; then
        rm -f -- "$qsua_conf"
        say "Removed $qsua_conf"
    fi

    if command -v python3 >/dev/null 2>&1; then
        python3 - "$hypr_dir" "$main_lua" "$main_conf" <<'PYEOF'
import os, re, shutil, subprocess, sys

hypr_dir = os.path.abspath(sys.argv[1])
main_lua = os.path.abspath(sys.argv[2])
main_conf = os.path.abspath(sys.argv[3])
has_luac = shutil.which("luac") is not None

lua_disabled_re = re.compile(r"^--\s*\[disabled by QuickShellUA\]\s?")
lua_require_re = re.compile(
    r"^\s*(?:pcall\s*\(\s*require\s*,\s*[\"']quickshellua[\"']\s*\)|require\s*\(?\s*[\"']quickshellua[\"']\s*\)?)\s*(?:--.*)?$"
)
lua_header_re = re.compile(r"^\s*--\s*QuickShellUA\b")
lua_ws_start_re = re.compile(r"^\s*--\s*>>>\s*QuickShellUA workspace binds\s*>>>\s*$")
lua_ws_end_re = re.compile(r"^\s*--\s*<<<\s*QuickShellUA workspace binds\s*<<<\s*$")

conf_disabled_re = re.compile(r"^#\s*(?:\[obriy-disabled\]|\[disabled by (?:QuickShellUA|Obriy)\]|disabled by (?:QuickShellUA|Obriy):)\s?")
conf_source_re = re.compile(r"^\s*source\s*=\s*.*(?:quickshellua|obriy-binds)\.conf\s*(?:#.*)?$", re.IGNORECASE)
conf_header_re = re.compile(r"^\s*#\s*(?:QuickShellUA|Obriy)\b")
conf_ws_start_re = re.compile(r"^\s*#\s*>>>\s*(?:QuickShellUA|Obriy) workspace binds\s*>>>\s*$")
conf_ws_end_re = re.compile(r"^\s*#\s*<<<\s*(?:QuickShellUA|Obriy) workspace binds\s*<<<\s*$")

restored_files = []
for root_dir, _dirs, files in os.walk(hypr_dir):
    for name in sorted(files):
        is_lua = name.endswith(".lua")
        is_conf = name.endswith(".conf")
        if not (is_lua or is_conf):
            continue
        fp = os.path.abspath(os.path.join(root_dir, name))
        try:
            with open(fp, "r", encoding="utf-8", errors="replace") as f:
                lines = f.readlines()
        except OSError:
            continue

        new_lines = []
        changed = False
        in_ws_block = False
        for line in lines:
            if is_lua:
                if lua_ws_start_re.match(line):
                    in_ws_block = True
                    changed = True
                    continue
                if in_ws_block:
                    if lua_ws_end_re.match(line):
                        in_ws_block = False
                    changed = True
                    continue
                if fp == main_lua and lua_require_re.match(line):
                    if new_lines and lua_header_re.match(new_lines[-1]):
                        new_lines.pop()
                        while new_lines and new_lines[-1].strip() == "":
                            new_lines.pop()
                    changed = True
                    continue
                m = lua_disabled_re.match(line)
                if m:
                    new_lines.append(line[m.end():])
                    changed = True
                else:
                    new_lines.append(line)
            else:
                if conf_ws_start_re.match(line):
                    in_ws_block = True
                    changed = True
                    continue
                if in_ws_block:
                    if conf_ws_end_re.match(line):
                        in_ws_block = False
                    changed = True
                    continue
                if fp == main_conf and conf_source_re.match(line):
                    if new_lines and conf_header_re.match(new_lines[-1]):
                        new_lines.pop()
                        while new_lines and new_lines[-1].strip() == "":
                            new_lines.pop()
                    changed = True
                    continue
                m = conf_disabled_re.match(line)
                if m:
                    new_lines.append(line[m.end():])
                    changed = True
                else:
                    new_lines.append(line)

        if changed:
            prev_content = "".join(lines)
            with open(fp, "w", encoding="utf-8") as f:
                f.writelines(new_lines)
            if is_lua and has_luac:
                res = subprocess.run(["luac", "-p", fp], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if res.returncode != 0:
                    with open(fp, "w", encoding="utf-8") as f:
                        f.write(prev_content)
                    continue
            restored_files.append(fp)

for fp in restored_files:
    print("RESTORED:" + fp)
PYEOF
    else
        restore_hyprland_config_awk "$hypr_dir" "$main_lua" "$main_conf"
    fi
}

restore_xdg_autostart() {
    local backup_dir="$STATE_BASE/autostart-disabled"
    local autostart_dir="$XDG_CONFIG_CANON/autostart"
    [ -d "$backup_dir" ] || return 0

    local restored=()
    local f="" bn=""
    for f in "$backup_dir"/*.desktop; do
        [ -f "$f" ] || continue
        bn=$(basename -- "$f")
        if [ "$DRY" -eq 1 ]; then
            restored+=("$bn")
        else
            mkdir -p -- "$autostart_dir"
            mv -- "$f" "$autostart_dir/$bn"
            restored+=("$bn")
        fi
    done

    if [ "${#restored[@]}" -gt 0 ]; then
        if [ "$DRY" -eq 1 ]; then
            say "Dry run: would restore XDG autostart entries: ${restored[*]}"
        else
            say "Restored XDG autostart entries: ${restored[*]}"
            rmdir -- "$backup_dir" 2>/dev/null || true
        fi
    fi
}

restore_dbus_services() {
    local user_dbus_dir="$XDG_DATA_CANON/dbus-1/services"
    [ -d "$user_dbus_dir" ] || return 0
    local f=""
    for f in "$user_dbus_dir"/*.service; do
        [ -f "$f" ] || continue
        if grep -q '^# \[obriy-disabled\]' "$f" 2>/dev/null; then
            if [ "$DRY" -eq 1 ]; then
                say "Dry run: would remove Obriy D-Bus activation override $f"
            else
                rm -f -- "$f"
                say "Removed Obriy D-Bus activation override: $f"
            fi
        fi
    done
    if [ "$DRY" -eq 0 ]; then
        rmdir -- "$user_dbus_dir" 2>/dev/null || true
        rmdir -- "$XDG_DATA_CANON/dbus-1" 2>/dev/null || true
    fi
}

handle_compositor_backups() {
    local -a baks=()
    local cdir="" bf=""
    for cdir in "$XDG_CONFIG_CANON/hypr" "$XDG_CONFIG_CANON/sway" "$XDG_CONFIG_CANON/niri"; do
        [ -d "$cdir" ] || continue
        while IFS= read -r -d '' bf; do
            baks+=("$bf")
        done < <(find "$cdir" -type f \( -name '*.obriy.bak' -o -name '*.quickshellua.bak' -o -name '*.qsua-ws.bak' \) -print0 2>/dev/null | sort -z)
    done
    [ "${#baks[@]}" -gt 0 ] || return 0

    if [ "$PURGE" -eq 1 ]; then
        if [ "$DRY" -eq 1 ]; then
            for bf in "${baks[@]}"; do
                say "Dry run: would remove compositor backup $bf (--purge)"
            done
        else
            for bf in "${baks[@]}"; do
                rm -f -- "$bf"
            done
            say "Removed ${#baks[@]} compositor config backup file(s) (--purge)."
        fi
    else
        say "Preserved compositor config backup(s) (pass --purge or delete manually if no longer needed):"
        for bf in "${baks[@]}"; do
            printf '    - %s\n' "$bf"
        done
    fi
}

if [ "$DRY" -eq 1 ]; then
    stop_own_processes
    say "Dry run: ${#REMOVE[@]} files (+ manifest) would be removed from $TARGET"
    [ "$REMOVE_QSUA" -eq 1 ] && say "Dry run: would remove verified binary $TARGET/bin/qsua"
    [ "$REMOVE_WAVE" -eq 1 ] && say "Dry run: would remove symlink $WAVE_LINK -> $WAVE_RESOLVED"
    if [ "$PURGE" -eq 1 ]; then
        say "Dry run: user runtime data would also be removed (--purge)."
        [ -n "$CLIP_SOCK" ] && say "Dry run: would remove runtime socket $CLIP_SOCK"
        if [ "$AI_SECRETS_FOUND" -eq 1 ]; then
            if [ "$PURGE_SECRETS" -eq 1 ]; then
                say "Dry run: ai_secrets.json (AI API keys) would be deleted (--purge-secrets)."
            else
                say "Dry run: ai_secrets.json (AI API keys) would be PRESERVED (pass --purge-secrets to delete)."
            fi
        fi
    fi
    restore_hyprland_config
    restore_xdg_autostart
    restore_dbus_services
    handle_compositor_backups
    exit 0
fi

if [ "$PURGE" -eq 1 ] && [ "$YES" -eq 0 ]; then
    printf 'Type PURGE to delete settings and widget data: '
    read -r answer; [ "$answer" = "PURGE" ] || die "Cancelled."
fi

# Stop and remove optional systemd user units (quickshellua.service / obriy.service)
for unit_name in quickshellua.service obriy.service; do
    SYSTEMD_UNIT="$XDG_CONFIG_CANON/systemd/user/$unit_name"
    if [ -f "$SYSTEMD_UNIT" ]; then
        if command -v systemctl >/dev/null 2>&1; then
            systemctl --user disable --now "$unit_name" >/dev/null 2>&1 || true
        fi
        rm -f -- "$SYSTEMD_UNIT"
        if command -v systemctl >/dev/null 2>&1; then
            systemctl --user daemon-reload >/dev/null 2>&1 || true
        fi
        say "Removed systemd user unit: $SYSTEMD_UNIT"
    fi
done

# Stop own processes strictly belonging to $TARGET before removing files.
stop_own_processes

# Trap during file removal so manifest is guaranteed to be removed strictly last.
REMOVAL_IN_PROGRESS=1
uninstall_trap() {
    if [ "$REMOVAL_IN_PROGRESS" -eq 1 ] && [ -f "$MANIFEST" ]; then
        warn "Uninstall was interrupted; manifest $MANIFEST was kept intact so you can safely re-run uninstall.sh."
    fi
    release_lock
}
trap uninstall_trap EXIT INT TERM

BACKUP=""
if [ "${#REMOVE[@]}" -gt 0 ] || [ -f "$MANIFEST" ]; then
    mkdir -p -- "$STATE_BASE"; chmod 700 -- "$STATE_BASE" 2>/dev/null || true
    BACKUP=$(mktemp -d "$STATE_BASE/uninstall-$(date +%Y%m%d-%H%M%S).XXXXXX")
    for f in "${REMOVE[@]}"; do
        rel="${f#"$TARGET"/}"
        mkdir -p -- "$BACKUP/$(dirname -- "$rel")"
        cp -a -- "$f" "$BACKUP/$rel"
    done
    if [ -f "$MANIFEST" ]; then
        cp -a -- "$MANIFEST" "$BACKUP/.quickshellua-manifest"
    fi
    for f in "${REMOVE[@]}"; do
        rm -f -- "$f"
    done
    # Remove wave symlink if verified to point inside $TARGET
    if [ "$REMOVE_WAVE" -eq 1 ]; then
        rm -f -- "$WAVE_LINK"
        say "Removed symlink: $WAVE_LINK"
    fi
    # Remove manifest strictly LAST after all other files are gone
    if [ -f "$MANIFEST" ]; then
        rm -f -- "$MANIFEST"
    fi
    REMOVAL_IN_PROGRESS=0
    find "$TARGET" -mindepth 1 -type d -empty -delete 2>/dev/null || true
    say "Removed ${#REMOVE[@]} files (+ manifest). Backup: $BACKUP"
else
    REMOVAL_IN_PROGRESS=0
    say "No files to remove."
fi
trap - EXIT INT TERM

rm -f -- "$STATE_FILE"

if [ -d "$TARGET" ] && [ -z "$(find "$TARGET" -mindepth 1 -maxdepth 1 -print -quit)" ]; then
    rmdir -- "$TARGET" 2>/dev/null || true
fi

if [ "$PURGE" -eq 1 ]; then
    if [ -n "$CLIP_SOCK" ]; then
        rm -f -- "$CLIP_SOCK"
        say "Removed runtime clipboard socket: $CLIP_SOCK"
    fi
    local_rt="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    rm -f -- "$local_rt/qsua/daemon.sock" 2>/dev/null || true
    rmdir -- "$local_rt/qsua" 2>/dev/null || true
    rm -rf -- "$XDG_CACHE_CANON/qsua" "$XDG_CACHE_CANON/quickshellua/build" 2>/dev/null || true
    if [ -d "$HOME_CANON/.local/share/quickshell/notes" ]; then
        rm -rf -- "$HOME_CANON/.local/share/quickshell/notes"
        say "Removed notes directory: $HOME_CANON/.local/share/quickshell/notes (--purge)"
    fi
    say "User runtime files and caches were removed (--purge)."
    if [ "$AI_SECRETS_FOUND" -eq 1 ]; then
        if [ "$PURGE_SECRETS" -eq 1 ]; then
            say "AI API keys ($TARGET/ai_secrets.json) were REMOVED (--purge-secrets)."
        else
            say "AI API keys ($TARGET/ai_secrets.json) were PRESERVED for safety (pass --purge-secrets or delete manually)."
        fi
    fi
else
    say "User runtime files were preserved."
fi

while IFS= read -r line; do
    case "$line" in
        RESTORED:*) say "Restored Hyprland config: ${line#RESTORED:}" ;;
        *) [ -z "$line" ] || printf '%s\n' "$line" ;;
    esac
done < <(restore_hyprland_config)
restore_xdg_autostart
restore_dbus_services
handle_compositor_backups
release_lock
