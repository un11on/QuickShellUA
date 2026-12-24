#!/usr/bin/env bash
# QuickShellUA uninstaller. Removes files listed in the installation manifest.
set -euo pipefail
export LC_ALL=C

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
TARGET=""
TARGET_SET=0
STATE_BASE=""
DRY=0; PURGE=0; YES=0; RESTORE=""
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
  --purge            Also delete settings.json, widgets.json, palette.json, notes/tasks
                     and generated cava configs in the target directory
                     (requires typing PURGE unless --yes is given)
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
if [ "$TARGET_SET" -eq 1 ]; then
    TARGET=$(qsua_canonicalize_path "$TARGET" "Target")
else
    TARGET=$(qsua_canonicalize_path "$XDG_CONFIG_CANON/quickshell" "Target")
fi
qsua_validate_target_safety "$TARGET" "$SCRIPT_DIR" "$STATE_BASE"
if [ -e "$TARGET" ] && [ ! -d "$TARGET" ]; then die "Target exists and is not a directory: $TARGET"; fi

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
    restore_cleanup() {
        [ -z "$R_STAGE" ] || [ ! -d "$R_STAGE" ] || rm -rf -- "$R_STAGE"
        if [ "$R_MOVED" -eq 1 ] && [ ! -e "$TARGET" ] && [ -n "$R_SAFETY" ] && [ -d "$R_SAFETY" ]; then
            mv -- "$R_SAFETY" "$TARGET" 2>/dev/null || true
        fi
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
[ -f "$MANIFEST" ] && head -n1 "$MANIFEST" | grep -q '^# QuickShellUA manifest' || die "No QuickShellUA manifest in $TARGET; refusing to guess."

RUNTIME_RE='^(settings\.json|widgets\.json|widgets\.json\.bak|palette\.json|widget-notes-.*\.txt|widget-tasks-.*\.json|widget-cava-.*\.conf)$'
REMOVE=()
while IFS= read -r line; do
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

if [ "$PURGE" -eq 1 ]; then
    while IFS= read -r -d '' f; do REMOVE+=("$f"); done < <(
        find "$TARGET" -maxdepth 1 -type f \( -name 'settings.json' -o -name 'widgets.json' -o -name 'widgets.json.bak' \
            -o -name 'palette.json' -o -name 'widget-notes-*.txt' -o -name 'widget-tasks-*.json' -o -name 'widget-cava-*.conf' \) -print0
    )
fi
# The manifest belongs to the installation and is removed on any uninstall.
[ ! -f "$MANIFEST" ] || REMOVE+=("$MANIFEST")

restore_hyprland_config() {
    local hypr_dir="$XDG_CONFIG_CANON/hypr"
    local main_lua="$hypr_dir/hyprland.lua"
    local qsua_lua="$hypr_dir/quickshellua.lua"
    local main_conf="$hypr_dir/hyprland.conf"
    local qsua_conf="$hypr_dir/quickshellua.conf"
    [ -d "$hypr_dir" ] || return 0

    if [ "$DRY" -eq 1 ]; then
        [ ! -f "$qsua_lua" ] || say "Dry run: would remove $qsua_lua"
        [ ! -f "$main_lua" ] || say "Dry run: would remove 'pcall(require, \"quickshellua\")' and restore '-- [disabled by QuickShellUA]' lines under $hypr_dir"
        [ ! -f "$qsua_conf" ] || say "Dry run: would remove $qsua_conf"
        [ ! -f "$main_conf" ] || say "Dry run: would remove 'source = ~/.config/hypr/quickshellua.conf' and restore '# [disabled by QuickShellUA]' lines under $hypr_dir"
        return 0
    fi

    if [ -f "$qsua_lua" ]; then
        rm -f -- "$qsua_lua"
        say "Removed $qsua_lua"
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

conf_disabled_re = re.compile(r"^#\s*(?:\[disabled by QuickShellUA\]|disabled by QuickShellUA:)\s?")
conf_source_re = re.compile(r"^\s*source\s*=\s*.*quickshellua\.conf\s*(?:#.*)?$", re.IGNORECASE)
conf_header_re = re.compile(r"^\s*#\s*QuickShellUA\b")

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
        for line in lines:
            if is_lua:
                if fp == main_lua and lua_require_re.match(line):
                    if new_lines and lua_header_re.match(new_lines[-1]):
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
                if fp == main_conf and conf_source_re.match(line):
                    if new_lines and conf_header_re.match(new_lines[-1]):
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

if [ "$DRY" -eq 1 ]; then
    say "Dry run: ${#REMOVE[@]} files would be removed from $TARGET"
    [ "$PURGE" -eq 1 ] && say "User runtime data would also be removed (--purge)."
    restore_hyprland_config
    restore_xdg_autostart
    exit 0
fi
if [ "$PURGE" -eq 1 ] && [ "$YES" -eq 0 ]; then
    printf 'Type PURGE to delete settings and widget data: '
    read -r answer; [ "$answer" = "PURGE" ] || die "Cancelled."
fi
BACKUP=""
if [ "${#REMOVE[@]}" -gt 0 ]; then
    mkdir -p -- "$STATE_BASE"; chmod 700 -- "$STATE_BASE" 2>/dev/null || true
    BACKUP=$(mktemp -d "$STATE_BASE/uninstall-$(date +%Y%m%d-%H%M%S).XXXXXX")
    for f in "${REMOVE[@]}"; do rel="${f#"$TARGET"/}"; mkdir -p -- "$BACKUP/$(dirname -- "$rel")"; cp -a -- "$f" "$BACKUP/$rel"; done
    for f in "${REMOVE[@]}"; do rm -f -- "$f"; done
    find "$TARGET" -mindepth 1 -type d -empty -delete 2>/dev/null || true
    say "Removed ${#REMOVE[@]} files. Backup: $BACKUP"
else
    say "No files to remove."
fi
if [ -d "$TARGET" ] && [ -z "$(find "$TARGET" -mindepth 1 -maxdepth 1 -print -quit)" ]; then rmdir -- "$TARGET" 2>/dev/null || true; fi
if [ "$PURGE" -eq 1 ]; then
    say "User runtime files in the target directory were removed (--purge)."
    say "External state/cache (display-manager.json, palette-apps cache, backups) was left untouched."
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
