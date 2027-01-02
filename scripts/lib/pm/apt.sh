#!/usr/bin/env bash
# Debian / Ubuntu / Pop!_OS / Mint PM adapter (availability & version check + guide).
# shellcheck shell=bash
# shellcheck disable=SC2034

PM_ID="apt"
PM_AUTO_INSTALL=0

PM_SKIPPED=0
PM_REPO_MISSING=()
PM_EXTRA_MISSING=()
PM_NOTES=()

_apt_candidate_version() {
    local pkg=$1
    command -v apt-cache >/dev/null 2>&1 || return 1
    apt-cache policy "$pkg" 2>/dev/null \
        | awk '/Candidate:/ { print $2; exit }' \
        | grep -v '^(\?none)\?$' || true
}

pm_check_plan() {
    PM_SKIPPED=0
    PM_REPO_MISSING=()
    PM_EXTRA_MISSING=()
    PM_NOTES=()

    local -a core_pkgs=(
        qt6-base-dev qt6-declarative-dev qt6-wayland
        qml6-module-qtquick qml6-module-qtquick-controls
        qml6-module-qtquick-layouts qml6-module-qtquick-effects
        libqt6svg6 upower wireplumber network-manager bluez
    )
    local pkg=""
    for pkg in "${core_pkgs[@]}"; do
        if command -v dpkg-query >/dev/null 2>&1 \
                && dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -q "install ok installed"; then
            PM_SKIPPED=$((PM_SKIPPED + 1))
        else
            PM_REPO_MISSING+=("$pkg")
        fi
    done

    local qs_cand="" hypr_cand="" qt_cand="" qt_num=""
    qs_cand=$(_apt_candidate_version quickshell)
    hypr_cand=$(_apt_candidate_version hyprland)
    qt_cand=$(_apt_candidate_version qt6-base-dev)
    qt_num=$(printf '%s\n' "$qt_cand" | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)

    if ! command -v quickshell >/dev/null 2>&1 && ! command -v qs >/dev/null 2>&1; then
        if [ -z "$qs_cand" ]; then
            PM_NOTES+=("apt: 'quickshell' is not available in configured APT repositories (build QuickShell >= ${QUICKSHELL_MIN_VER:-0.3.2} from source).")
        else
            PM_NOTES+=("apt: 'quickshell' candidate version is $qs_cand (minimum required: ${QUICKSHELL_MIN_VER:-0.3.2}).")
        fi
    fi

    if ! command -v hyprctl >/dev/null 2>&1 \
            && ! command -v swaymsg >/dev/null 2>&1 \
            && ! command -v sway >/dev/null 2>&1 \
            && ! command -v niri >/dev/null 2>&1; then
        if [ -z "$hypr_cand" ]; then
            PM_NOTES+=("apt: no supported compositor (hyprland/sway/niri) found; 'hyprland' is not in configured APT repositories (install sway, niri, or Hyprland).")
        else
            PM_NOTES+=("apt: 'hyprland' candidate version is $hypr_cand.")
        fi
    fi

    if [ -n "$qt_num" ] && ! qsua_version_ge "$qt_num" "6.6"; then
        PM_NOTES+=("apt: qt6-base-dev candidate ($qt_num) is older than Qt 6.6 recommended for QuickShell.")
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
    FAILED_PKGS+=("quickshell >= ${QUICKSHELL_MIN_VER:-0.3.2} (not in standard APT repos; see https://quickshell.org/docs/)")
    return 1
}

pm_install_deps() {
    pm_check_plan
    local note=""
    for note in "${PM_NOTES[@]}"; do
        say "APT check: $note"
    done
    if [ "${#PREFLIGHT_MISSING[@]}" -gt 0 ]; then
        qsua_print_cross_distro_guide "apt" "${PREFLIGHT_MISSING[@]}"
        return 1
    fi
    return 0
}

pm_install_rust() {
    sudo apt-get update && sudo apt-get install -y rustc cargo
}
