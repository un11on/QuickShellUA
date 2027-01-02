#!/usr/bin/env bash
# Arch Linux / CachyOS / EndeavourOS / Manjaro / Garuda / Artix PM adapter.
# shellcheck shell=bash
# shellcheck disable=SC2034

PM_ID="pacman"
PM_AUTO_INSTALL=1

PM_SKIPPED=0
PM_REPO_MISSING=()
PM_EXTRA_MISSING=()
PM_NOTES=()

pm_find_aur_helper() {
    if command -v paru >/dev/null 2>&1; then
        printf 'paru\n'
        return 0
    elif command -v yay >/dev/null 2>&1; then
        printf 'yay\n'
        return 0
    fi
    return 1
}

pm_ensure_aur_helper() {
    local helper=""
    if helper=$(pm_find_aur_helper); then
        printf '%s\n' "$helper"
        return 0
    fi
    say "No AUR helper (paru/yay) found. Bootstrapping yay-bin..."
    sudo pacman -S --needed git base-devel || die "Failed to install git and base-devel for yay-bin."
    local tmp_aur=""
    tmp_aur=$(mktemp -d "${TMPDIR:-/tmp}/qsua-yay.XXXXXX")
    TEMP_DIRS+=("$tmp_aur")
    if ! git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$tmp_aur/yay-bin"; then
        die "Failed to clone yay-bin from AUR."
    fi
    if ! ( cd "$tmp_aur/yay-bin" && makepkg -si --needed ); then
        die "Failed to build/install yay-bin."
    fi
    helper=$(pm_find_aur_helper) || die "yay-bin installation finished, but yay is still not in PATH."
    printf '%s\n' "$helper"
}

pm_check_plan() {
    PM_SKIPPED=0
    PM_REPO_MISSING=()
    PM_EXTRA_MISSING=()
    PM_NOTES=()

    local -a core_pkgs=(
        qt6-base qt6-declarative qt6-wayland qt6-svg qt6-imageformats
        qt6-shadertools qt6-5compat qt6-multimedia polkit upower python
        wireplumber networkmanager bluez bluez-utils
    )
    if ! command -v hyprctl >/dev/null 2>&1 \
            && ! command -v swaymsg >/dev/null 2>&1 \
            && ! command -v sway >/dev/null 2>&1 \
            && ! command -v niri >/dev/null 2>&1; then
        core_pkgs=(hyprland "${core_pkgs[@]}")
    fi

    local pkg=""
    for pkg in "${core_pkgs[@]}"; do
        if pacman -Q "$pkg" >/dev/null 2>&1; then
            PM_SKIPPED=$((PM_SKIPPED + 1))
        elif pacman -Si "$pkg" >/dev/null 2>&1; then
            PM_REPO_MISSING+=("$pkg")
        else
            PM_EXTRA_MISSING+=("$pkg")
        fi
    done

    if pacman -Q ttf-jetbrains-mono-nerd >/dev/null 2>&1 \
            || pacman -Q ttf-nerd-fonts-symbols-common >/dev/null 2>&1 \
            || pacman -Q ttf-nerd-fonts-symbols >/dev/null 2>&1; then
        PM_SKIPPED=$((PM_SKIPPED + 1))
    elif pacman -Si ttf-jetbrains-mono-nerd >/dev/null 2>&1; then
        PM_REPO_MISSING+=("ttf-jetbrains-mono-nerd")
    else
        PM_EXTRA_MISSING+=("ttf-jetbrains-mono-nerd")
    fi

    # Keep legacy Arch variable aliases populated for dry-run output & tests.
    ARCH_SKIPPED=$PM_SKIPPED
    REPO_MISSING=("${PM_REPO_MISSING[@]}")
    AUR_MISSING=("${PM_EXTRA_MISSING[@]}")
}

pm_install_quickshell() {
    if command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1; then
        say "quickshell: already installed (skipping)."
        return 0
    fi
    if pacman -Si quickshell >/dev/null 2>&1; then
        say "Installing quickshell from pacman repositories..."
        sudo pacman -S --needed quickshell
    elif pacman -Si quickshell-git >/dev/null 2>&1; then
        say "Installing quickshell-git from pacman repositories..."
        sudo pacman -S --needed quickshell-git
    else
        local helper=""
        helper=$(pm_ensure_aur_helper)
        if "$helper" -Si quickshell >/dev/null 2>&1; then
            say "Installing quickshell from AUR via $helper..."
            "$helper" -S --needed quickshell
        else
            say "Installing quickshell-git from AUR via $helper..."
            "$helper" -S --needed quickshell-git
        fi
    fi
    command -v quickshell >/dev/null 2>&1 || command -v qs >/dev/null 2>&1 \
        || die "quickshell is still not available in PATH after installation."
    say "quickshell installed successfully."
}

pm_install_deps() {
    pm_check_plan
    say "Dependency check: $PM_SKIPPED already installed (skipped)."
    if [ "${#PM_REPO_MISSING[@]}" -eq 0 ] && [ "${#PM_EXTRA_MISSING[@]}" -eq 0 ]; then
        say "All required packages and fonts are already installed."
        return 0
    fi
    if [ "${#PM_REPO_MISSING[@]}" -gt 0 ]; then
        say "Installing missing repository packages: ${PM_REPO_MISSING[*]}"
        sudo pacman -S --needed "${PM_REPO_MISSING[@]}"
    fi
    if [ "${#PM_EXTRA_MISSING[@]}" -gt 0 ]; then
        local helper=""
        helper=$(pm_ensure_aur_helper)
        say "Installing missing AUR packages via $helper: ${PM_EXTRA_MISSING[*]}"
        if ! "$helper" -S --needed "${PM_EXTRA_MISSING[@]}"; then
            warn "Some AUR packages failed to install: ${PM_EXTRA_MISSING[*]}"
            local p=""
            for p in "${PM_EXTRA_MISSING[@]}"; do
                FAILED_PKGS+=("$p (AUR: $helper -S --needed $p)")
            done
        fi
    fi
}

pm_install_rust() {
    sudo pacman -S --needed rust
}
