#!/usr/bin/env bash
# Fedora / Nobara / Ultramarine / RHEL-family PM adapter (full dnf install).
# shellcheck shell=bash
# shellcheck disable=SC2034

PM_ID="dnf"
PM_AUTO_INSTALL=1

PM_SKIPPED=0
PM_REPO_MISSING=()
PM_EXTRA_MISSING=()
PM_NOTES=()

pm_check_plan() {
    PM_SKIPPED=0
    PM_REPO_MISSING=()
    PM_EXTRA_MISSING=()
    PM_NOTES=()

    local -a core_pkgs=(
        qt6-qtbase qt6-qtdeclarative qt6-qtwayland qt6-qtsvg qt6-qtimageformats
        qt6-qtshadertools qt6-qt5compat qt6-qtmultimedia polkit upower python3
        wireplumber NetworkManager bluez
    )
    if ! command -v hyprctl >/dev/null 2>&1 \
            && ! command -v swaymsg >/dev/null 2>&1 \
            && ! command -v sway >/dev/null 2>&1 \
            && ! command -v niri >/dev/null 2>&1; then
        core_pkgs=(hyprland "${core_pkgs[@]}")
    fi

    local pkg=""
    for pkg in "${core_pkgs[@]}"; do
        if rpm -q "$pkg" >/dev/null 2>&1; then
            PM_SKIPPED=$((PM_SKIPPED + 1))
        else
            PM_REPO_MISSING+=("$pkg")
        fi
    done

    if ! command -v dnf >/dev/null 2>&1 && command -v rpm-ostree >/dev/null 2>&1; then
        PM_AUTO_INSTALL=0
        PM_NOTES+=("Fedora Atomic (rpm-ostree) detected: layer packages with 'rpm-ostree install ${core_pkgs[*]}' and reboot, then re-run install.sh.")
    fi

    if ! command -v quickshell >/dev/null 2>&1 && ! command -v qs >/dev/null 2>&1; then
        PM_EXTRA_MISSING+=("quickshell")
        PM_NOTES+=("quickshell on Fedora is installed from repo or COPR errornointernet/quickshell")
    fi

    local -a fast_missing=()
    local fpkg=""
    for fpkg in qt6-qtdeclarative-devel cmake; do
        if ! rpm -q "$fpkg" >/dev/null 2>&1; then
            fast_missing+=("$fpkg")
        fi
    done
    if [ "${#fast_missing[@]}" -gt 0 ]; then
        PM_NOTES+=("Optional for QsuaFast C++ Scene Graph plugin: sudo dnf install -y ${fast_missing[*]}")
    fi
}

pm_install_quickshell() {
    if command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1; then
        say "quickshell: already installed (skipping)."
        return 0
    fi

    if dnf info quickshell >/dev/null 2>&1; then
        say "Installing quickshell via dnf..."
        if sudo dnf install -y quickshell; then
            say "quickshell installed successfully."
            return 0
        fi
    fi

    if ask_yes_no "Enable Fedora COPR 'errornointernet/quickshell' and install quickshell via dnf?"; then
        if sudo dnf copr enable -y errornointernet/quickshell && sudo dnf install -y quickshell; then
            say "quickshell installed via COPR."
            return 0
        fi
    fi

    FAILED_PKGS+=("quickshell >= ${QUICKSHELL_MIN_VER:-0.3.2} (sudo dnf copr enable -y errornointernet/quickshell && sudo dnf install -y quickshell)")
    warn "quickshell could not be installed automatically via dnf."
    return 1
}

pm_install_deps() {
    pm_check_plan
    if ! command -v dnf >/dev/null 2>&1 && command -v rpm-ostree >/dev/null 2>&1; then
        local note=""
        for note in "${PM_NOTES[@]}"; do
            warn "$note"
        done
        return 1
    fi
    say "Dependency check (dnf): $PM_SKIPPED already installed (skipped)."
    if [ "${#PM_REPO_MISSING[@]}" -gt 0 ]; then
        say "Installing missing Fedora packages: ${PM_REPO_MISSING[*]}"
        if ! sudo dnf install -y "${PM_REPO_MISSING[@]}"; then
            warn "Bulk dnf install failed; retrying packages individually so non-critical gaps are reported."
            local pkg=""
            for pkg in "${PM_REPO_MISSING[@]}"; do
                if ! sudo dnf install -y "$pkg"; then
                    FAILED_PKGS+=("$pkg (sudo dnf install -y $pkg)")
                fi
            done
        fi
    else
        say "All required Fedora core packages are already installed."
    fi

    # Optional QsuaFast C++ Scene Graph build dependencies (non-fatal)
    local -a fast_pkgs=()
    local fpkg=""
    for fpkg in qt6-qtdeclarative-devel cmake; do
        if ! rpm -q "$fpkg" >/dev/null 2>&1; then
            fast_pkgs+=("$fpkg")
        fi
    done
    if [ "${#fast_pkgs[@]}" -gt 0 ]; then
        sudo dnf install -y "${fast_pkgs[@]}" >/dev/null 2>&1 \
            || warn "Optional QsuaFast build deps (${fast_pkgs[*]}) not installed; QML fallback will be used."
    fi

    # Optional Nerd Font / monospace fallback (non-fatal)
    if ! fc-list 2>/dev/null | grep -qiE "JetBrainsMono.*Nerd|Symbols Nerd Font"; then
        if dnf info jetbrains-mono-fonts >/dev/null 2>&1; then
            if ! sudo dnf install -y jetbrains-mono-fonts >/dev/null 2>&1; then
                FAILED_PKGS+=("jetbrains-mono-fonts (optional: install JetBrainsMono Nerd Font)")
            fi
        else
            FAILED_PKGS+=("JetBrainsMono Nerd Font (optional: download from nerdfonts.com)")
        fi
    fi
}

pm_install_rust() {
    sudo dnf install -y rust cargo
}
