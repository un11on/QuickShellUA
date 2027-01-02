#!/usr/bin/env bash
# openSUSE Tumbleweed / Leap PM adapter (availability & version check + guide).
# shellcheck shell=bash
# shellcheck disable=SC2034

PM_ID="zypper"
PM_AUTO_INSTALL=0

PM_SKIPPED=0
PM_REPO_MISSING=()
PM_EXTRA_MISSING=()
PM_NOTES=()

_zypper_repo_version() {
    local pkg=$1
    command -v zypper >/dev/null 2>&1 || return 1
    zypper --non-interactive info "$pkg" 2>/dev/null \
        | awk -F: '/^[[:space:]]*Version[[:space:]]*:/ { gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit }' || true
}

pm_check_plan() {
    PM_SKIPPED=0
    PM_REPO_MISSING=()
    PM_EXTRA_MISSING=()
    PM_NOTES=()

    local -a core_pkgs=(
        qt6-base-common-devel qt6-declarative-imports qt6-wayland
        qt6-svg qt6-imageformats qt6-shadertools qt6-qt5compat-imports
        qt6-multimedia-imports polkit upower wireplumber NetworkManager bluez
    )
    local pkg=""
    for pkg in "${core_pkgs[@]}"; do
        if command -v rpm >/dev/null 2>&1 && rpm -q "$pkg" >/dev/null 2>&1; then
            PM_SKIPPED=$((PM_SKIPPED + 1))
        else
            PM_REPO_MISSING+=("$pkg")
        fi
    done

    if [ "${#PM_REPO_MISSING[@]}" -gt 0 ]; then
        PM_NOTES+=("zypper: install missing Tumbleweed packages with: sudo zypper install -y ${PM_REPO_MISSING[*]}")
    fi

    local -a fast_missing=()
    local fpkg=""
    for fpkg in qt6-declarative-devel cmake; do
        if ! (command -v rpm >/dev/null 2>&1 && rpm -q "$fpkg" >/dev/null 2>&1); then
            fast_missing+=("$fpkg")
        fi
    done
    if [ "${#fast_missing[@]}" -gt 0 ]; then
        PM_NOTES+=("zypper (optional for QsuaFast plugin): sudo zypper install -y ${fast_missing[*]}")
    fi

    local qs_ver="" hypr_ver="" qt_ver="" qt_num=""
    qs_ver=$(_zypper_repo_version quickshell)
    hypr_ver=$(_zypper_repo_version hyprland)
    qt_ver=$(_zypper_repo_version qt6-base-common-devel)
    qt_num=$(printf '%s\n' "$qt_ver" | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)

    if ! command -v quickshell >/dev/null 2>&1 && ! command -v qs >/dev/null 2>&1; then
        if [ -z "$qs_ver" ]; then
            PM_NOTES+=("zypper: 'quickshell' is not in configured repositories (install from OBS or build QuickShell >= ${QUICKSHELL_MIN_VER:-0.3.2} from source).")
        else
            PM_NOTES+=("zypper: 'quickshell' repository version is $qs_ver (minimum required: ${QUICKSHELL_MIN_VER:-0.3.2}).")
        fi
    fi

    if ! command -v hyprctl >/dev/null 2>&1 \
            && ! command -v swaymsg >/dev/null 2>&1 \
            && ! command -v sway >/dev/null 2>&1 \
            && ! command -v niri >/dev/null 2>&1; then
        if [ -z "$hypr_ver" ]; then
            PM_NOTES+=("zypper: no supported compositor (hyprland/sway/niri) found; 'hyprland' is not in configured repositories (install sway, niri, or Hyprland).")
        else
            PM_NOTES+=("zypper: 'hyprland' repository version is $hypr_ver.")
        fi
    fi

    if [ -n "$qt_num" ] && ! qsua_version_ge "$qt_num" "6.6"; then
        PM_NOTES+=("zypper: qt6-base-common-devel ($qt_num) is older than Qt 6.6 recommended for QuickShell.")
    fi
}

pm_install_quickshell() {
    if command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1; then
        return 0
    fi
    pm_check_plan
    local note=""
    for note in "${PM_NOTES[@]}"; do
        warn "$note"
    done
    FAILED_PKGS+=("quickshell >= ${QUICKSHELL_MIN_VER:-0.3.2} (install via OBS or build from source: https://quickshell.org/docs/)")
    return 1
}

pm_install_deps() {
    pm_check_plan
    local note=""
    for note in "${PM_NOTES[@]}"; do
        say "zypper check: $note"
    done
    if [ "${#PREFLIGHT_MISSING[@]}" -gt 0 ]; then
        qsua_print_cross_distro_guide "zypper" "${PREFLIGHT_MISSING[@]}"
        return 1
    fi
    return 0
}

pm_install_rust() {
    sudo zypper --non-interactive install rust cargo
}
