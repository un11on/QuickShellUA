#!/usr/bin/env bash
# Cross-distro rootless system update checker for QuickShellUA UpdateMonitorService.
# Outputs compact JSON: {"ok":true,"pm":"...","upgradeCmd":"...","count":N,"packages":[...]}
set -u

PM="unknown"
UPGRADE_CMD=""
TMP_LINES="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/qsua-upd.XXXXXX")"
trap 'rm -f "$TMP_LINES"' EXIT

if command -v checkupdates >/dev/null 2>&1; then
    PM="arch"
    timeout 25 checkupdates 2>/dev/null >> "$TMP_LINES" || true
    if command -v paru >/dev/null 2>&1; then
        UPGRADE_CMD="paru -Syu"
        timeout 15 paru -Qua 2>/dev/null >> "$TMP_LINES" || true
    elif command -v yay >/dev/null 2>&1; then
        UPGRADE_CMD="yay -Syu"
        timeout 15 yay -Qua 2>/dev/null >> "$TMP_LINES" || true
    else
        UPGRADE_CMD="sudo pacman -Syu"
    fi
elif command -v dnf >/dev/null 2>&1; then
    PM="fedora"
    UPGRADE_CMD="sudo dnf upgrade"
    timeout 25 dnf check-update -q 2>/dev/null | awk 'NF >= 2 && $1 !~ /^Obsoleting/ && $1 ~ /\./ { print $1 " - -> " $2 }' >> "$TMP_LINES" || true
elif command -v apt >/dev/null 2>&1; then
    PM="debian"
    UPGRADE_CMD="sudo apt update && sudo apt upgrade"
    timeout 20 apt list --upgradable 2>/dev/null | awk -F'[ /\\[\\]]+' 'NR > 1 && NF >= 3 { print $1 " " $6 " -> " $3 }' >> "$TMP_LINES" || true
elif command -v zypper >/dev/null 2>&1; then
    PM="opensuse"
    UPGRADE_CMD="sudo zypper dup"
    timeout 25 zypper -q list-updates 2>/dev/null | awk -F'|' 'NF >= 5 && $1 ~ /v/ { gsub(/ /, "", $3); gsub(/ /, "", $4); gsub(/ /, "", $5); print $3 " " $4 " -> " $5 }' >> "$TMP_LINES" || true
elif command -v xbps-install >/dev/null 2>&1; then
    PM="void"
    UPGRADE_CMD="sudo xbps-install -Su"
    timeout 25 xbps-install -Mun 2>/dev/null | awk 'NF >= 2 { print $1 " - -> " $2 }' >> "$TMP_LINES" || true
elif [ -e /etc/NIXOS ] || command -v nixos-rebuild >/dev/null 2>&1; then
    PM="nixos"
    UPGRADE_CMD="sudo nixos-rebuild switch --upgrade"
fi

python3 - "$PM" "$UPGRADE_CMD" "$TMP_LINES" <<'PY'
import json, sys

pm, cmd, path = sys.argv[1], sys.argv[2], sys.argv[3]
seen = set()
pkgs = []
try:
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            line = raw.strip()
            if not line:
                continue
            parts = line.split()
            if len(parts) >= 4 and parts[2] == "->":
                name, old_v, new_v = parts[0], parts[1], parts[3]
            elif len(parts) >= 2:
                name, old_v, new_v = parts[0], "", parts[-1]
            else:
                continue
            if name in seen:
                continue
            seen.add(name)
            pkgs.append({"name": name, "oldVer": old_v, "newVer": new_v})
except OSError:
    pass

print(json.dumps({
    "ok": pm != "unknown",
    "pm": pm,
    "upgradeCmd": cmd,
    "count": len(pkgs),
    "packages": pkgs[:150]
}, ensure_ascii=False))
PY
