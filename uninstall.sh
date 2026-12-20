#!/usr/bin/env bash
# QuickShellUA uninstaller. Removes files listed in the installation manifest.
set -euo pipefail
export LC_ALL=C

TARGET="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell"
STATE_BASE="${XDG_STATE_HOME:-$HOME/.local/state}/quickshellua/backups"
DRY=0; PURGE=0; YES=0; RESTORE=""
say(){ printf '==> %s\n' "$*"; }
die(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage(){ cat <<'EOF'
Usage: ./uninstall.sh [OPTIONS]
  --target DIR       Target directory (default: ${XDG_CONFIG_HOME:-$HOME/.config}/quickshell)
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
        --target) [ $# -ge 2 ] || die "--target needs a directory"; TARGET="$2"; shift 2 ;;
        --target=*) TARGET="${1#*=}"; shift ;;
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
case "$TARGET" in "~") TARGET="$HOME" ;; "~/"*) TARGET="$HOME/${TARGET#\~/}" ;; esac
case "$TARGET" in /*) ;; *) die "Target must be absolute"; ;; esac
while [ "$TARGET" != "/" ] && [ "${TARGET%/}" != "$TARGET" ]; do TARGET="${TARGET%/}"; done
case "$TARGET" in /|"$HOME"|"$HOME/.config"|"$HOME/.local"|"$HOME/.local/share"|"$HOME/.local/state") die "Unsafe target: $TARGET" ;; esac
[ -L "$TARGET" ] && die "Target is a symlink: $TARGET"

# ----- Restore from backup -----
if [ -n "$RESTORE" ]; then
    if [ "$RESTORE" = "latest" ]; then
        [ -d "$STATE_BASE" ] || die "Backup directory not found: $STATE_BASE"
        RESTORE=$(find "$STATE_BASE" -mindepth 1 -maxdepth 1 -type d -name 'install-*' -printf '%T@ %p\n' 2>/dev/null | sort -nr | sed -n '1s/^[^ ]* //p')
        [ -n "$RESTORE" ] || die "No install-* backups found in $STATE_BASE"
    fi
    [ -d "$RESTORE" ] || die "Backup directory does not exist: $RESTORE"
    SRC="$RESTORE/quickshell"
    [ -d "$SRC" ] || SRC="$RESTORE"
    [ -d "$SRC" ] && [ -n "$(find "$SRC" -mindepth 1 -maxdepth 1 -print -quit)" ] || die "Backup has no files to restore: $RESTORE"
    say "Restore source: $SRC"
    say "Restore target: $TARGET"
    if [ "$DRY" -eq 1 ]; then say "Dry run: target would be restored from $SRC"; exit 0; fi
    mkdir -p -- "$(dirname -- "$TARGET")"
    SAFETY=""
    if [ -e "$TARGET" ]; then
        mkdir -p -- "$STATE_BASE"; chmod 700 -- "$STATE_BASE" 2>/dev/null || true
        SAFETY=$(mktemp -d "$STATE_BASE/before-restore-$(date +%Y%m%d-%H%M%S).XXXXXX")
        mv -- "$TARGET" "$SAFETY/quickshell" || die "Could not move current target aside"
        say "Current target saved at: $SAFETY/quickshell"
    fi
    if ! cp -a -- "$SRC" "$TARGET"; then
        rm -rf -- "$TARGET" 2>/dev/null || true
        [ -n "$SAFETY" ] && [ -d "$SAFETY/quickshell" ] && mv -- "$SAFETY/quickshell" "$TARGET"
        die "Restore failed; previous target was put back when possible"
    fi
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
    case "$rel" in /*|*..*|*$'\n'*) die "Unsafe manifest path: $rel" ;; esac
    if [ "$PURGE" -eq 0 ] && [[ "$(basename -- "$rel")" =~ $RUNTIME_RE ]]; then continue; fi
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

if [ "$DRY" -eq 1 ]; then
    say "Dry run: ${#REMOVE[@]} files would be removed from $TARGET"
    [ "$PURGE" -eq 1 ] && say "User runtime data would also be removed (--purge)."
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
