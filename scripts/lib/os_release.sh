#!/usr/bin/env bash
# Shared OS detection, package manager detection, version comparison, and
# cross-distro preflight helpers for QuickShellUA install.sh.
# shellcheck shell=bash
# shellcheck disable=SC2034 # globals are read by callers that source this library

OS_ID=""
OS_ID_LIKE=""
OS_NAME=""
OS_PRETTY_NAME=""
OS_VERSION_ID=""
PKG_MANAGER=""
IS_ARCH_FAMILY=0

# Parse os-release safely without sourcing arbitrary shell code.
# Respects OS_RELEASE_FILE override for testing, falling back to
# /etc/os-release and /usr/lib/os-release.
qsua_load_os_release() {
    local file="${OS_RELEASE_FILE:-}"
    if [ -z "$file" ]; then
        # QS_OS_RELEASE_ETC / QS_OS_RELEASE_LIB are test-only overrides for the
        # standard fallback locations.
        local etc_file="${QS_OS_RELEASE_ETC:-/etc/os-release}"
        local lib_file="${QS_OS_RELEASE_LIB:-/usr/lib/os-release}"
        if [ -r "$etc_file" ]; then
            file="$etc_file"
        elif [ -r "$lib_file" ]; then
            file="$lib_file"
        fi
    fi

    OS_ID=""
    OS_ID_LIKE=""
    OS_NAME=""
    OS_PRETTY_NAME=""
    OS_VERSION_ID=""
    IS_ARCH_FAMILY=0

    if [ -z "$file" ] || [ ! -f "$file" ] || [ ! -r "$file" ]; then
        return 1
    fi

    local line="" key="" val=""
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        case "$line" in
            ''|'#'*) continue ;;
            *=*) ;;
            *) continue ;;
        esac
        key="${line%%=*}"
        val="${line#*=}"
        # Strip matching leading/trailing double or single quotes.
        case "$val" in
            \"*\") val="${val#\"}"; val="${val%\"}" ;;
            \'*\') val="${val#\'}"; val="${val%\'}" ;;
        esac
        case "$key" in
            ID) OS_ID="$val" ;;
            ID_LIKE) OS_ID_LIKE="$val" ;;
            NAME) OS_NAME="$val" ;;
            PRETTY_NAME) OS_PRETTY_NAME="$val" ;;
            VERSION_ID) OS_VERSION_ID="$val" ;;
        esac
    done < "$file"

    local tokens=" ${OS_ID,,} ${OS_ID_LIKE,,} "
    case "$tokens" in
        *" arch "*|*" cachyos "*|*" endeavouros "*|*" manjaro "*|*" garuda "*|*" artix "*)
            IS_ARCH_FAMILY=1
            ;;
    esac
    return 0
}

# Detect package manager with priority on ID / ID_LIKE, then binary in PATH.
detect_pkg_manager() {
    local tokens=" ${OS_ID,,} ${OS_ID_LIKE,,} "
    case "$tokens" in
        *" arch "*|*" cachyos "*|*" endeavouros "*|*" manjaro "*|*" garuda "*|*" artix "*)
            PKG_MANAGER="pacman"
            ;;
        *" fedora "*|*" rhel "*|*" centos "*|*" rocky "*|*" alma "*|*" nobara "*)
            PKG_MANAGER="dnf"
            ;;
        *" debian "*|*" ubuntu "*|*" pop "*|*" linuxmint "*|*" elementary "*|*" kali "*)
            PKG_MANAGER="apt"
            ;;
        *" opensuse"*|*" suse "*|*" sles "*)
            PKG_MANAGER="zypper"
            ;;
        *)
            if command -v pacman >/dev/null 2>&1; then
                PKG_MANAGER="pacman"
            elif command -v dnf >/dev/null 2>&1; then
                PKG_MANAGER="dnf"
            elif command -v apt-get >/dev/null 2>&1; then
                PKG_MANAGER="apt"
            elif command -v zypper >/dev/null 2>&1; then
                PKG_MANAGER="zypper"
            else
                PKG_MANAGER="unknown"
            fi
            ;;
    esac
    printf '%s\n' "$PKG_MANAGER"
}

# Return 0 if version $1 >= version $2 using GNU sort -V.
qsua_version_ge() {
    local have=$1 min=$2
    [ -n "$have" ] && [ -n "$min" ] || return 1
    [ "$(printf '%s\n%s\n' "$min" "$have" | sort -V | head -n1)" = "$min" ]
}

# Extract glibc version (e.g. "2.41") via getconf or ldd --version.
qsua_detect_glibc_version() {
    local ver=""
    if command -v getconf >/dev/null 2>&1; then
        ver=$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}' | grep -Eo '^[0-9]+\.[0-9]+' || true)
    fi
    if [ -z "$ver" ] && command -v ldd >/dev/null 2>&1; then
        ver=$(ldd --version 2>&1 | head -n1 | grep -Eo '[0-9]+\.[0-9]+$' || true)
    fi
    printf '%s\n' "$ver"
}

# Extract installed quickshell version (e.g. "0.3.2").
qsua_detect_quickshell_version() {
    local bin="" out="" ver=""
    if command -v quickshell >/dev/null 2>&1; then
        bin="quickshell"
    elif command -v qs >/dev/null 2>&1; then
        bin="qs"
    else
        return 1
    fi
    out=$("$bin" --version 2>&1 | head -n1 || true)
    ver=$(printf '%s\n' "$out" | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)
    printf '%s\n' "$ver"
}

# Print structured cross-distro preflight summary and manual install commands.
qsua_print_cross_distro_guide() {
    local pm=$1
    shift
    local -a missing=("$@")

    printf '\n'
    printf '=== QuickShellUA Cross-Distro Preflight Summary ===\n'
    printf '  Distribution    : %s (ID=%s, ID_LIKE=%s)\n' "${OS_PRETTY_NAME:-${OS_NAME:-unknown}}" "${OS_ID:-unknown}" "${OS_ID_LIKE:-none}"
    printf '  Package manager : %s\n' "${pm:-unknown}"
    if [ "${#missing[@]}" -gt 0 ]; then
        printf '  Missing items   :\n'
        local item=""
        for item in "${missing[@]}"; do
            printf '    - %s\n' "$item"
        done
    else
        printf '  Missing items   : none\n'
    fi
    printf '\n'

    case "$pm" in
        dnf)
            cat <<'EOF'
  Install runtime & build dependencies on Fedora:
    sudo dnf install -y hyprland qt6-qtbase qt6-qtdeclarative qt6-qtwayland \
      qt6-qtsvg qt6-qtimageformats qt6-qtshadertools qt6-qt5compat qt6-qtmultimedia \
      polkit upower wireplumber NetworkManager bluez ddcutil \
      cmake ninja-build git pkg-config rust cargo curl python3

  Install QuickShell >= 0.3.2 on Fedora (COPR or build from source):
    sudo dnf copr enable -y errornointernet/quickshell && sudo dnf install -y quickshell
    # Or build from source: https://quickshell.org/docs/
EOF
            ;;
        apt)
            cat <<'EOF'
  Install runtime & build dependencies on Debian / Ubuntu:
    sudo apt-get update && sudo apt-get install -y hyprland qt6-base-dev \
      qt6-declarative-dev qt6-wayland qml6-module-qtquick qml6-module-qtquick-controls \
      qml6-module-qtquick-layouts qml6-module-qtquick-effects \
      qml6-module-qt5compat-graphicaleffects qt6-shadertools-dev libqt6svg6 \
      qt6-image-formats-plugins polkitd upower wireplumber network-manager bluez \
      ddcutil cmake ninja-build git pkg-config rustc cargo curl python3

  Install QuickShell >= 0.3.2 on Debian / Ubuntu (build from source):
    # See https://quickshell.org/docs/ (requires Qt 6.6+, CMake, Ninja, pkg-config)
EOF
            ;;
        zypper)
            cat <<'EOF'
  Install runtime & build dependencies on openSUSE:
    sudo zypper install -y hyprland qt6-base-common-devel qt6-declarative-imports \
      qt6-wayland qt6-svg qt6-imageformats qt6-shadertools qt6-qt5compat-imports \
      qt6-multimedia-imports polkit upower wireplumber NetworkManager bluez \
      ddcutil cmake ninja git pkg-config rust cargo curl python3

  Install QuickShell >= 0.3.2 on openSUSE:
    sudo zypper install -y quickshell   # if available in your repo/OBS
    # Or build from source: https://quickshell.org/docs/
EOF
            ;;
        *)
            cat <<'EOF'
  Automatic dependency installation is only automated on Arch / CachyOS / EndeavourOS.
  Please install:
    - hyprland, quickshell (>= 0.3.2), Qt 6 (base, declarative, wayland, svg, imageformats, shadertools, 5compat, multimedia)
    - polkit, upower, wireplumber, networkmanager, bluez, ddcutil (optional external monitors)
    - Nerd Font (e.g. JetBrainsMono Nerd Font), curl, sha256sum, python3, rust/cargo (if building from source)
    - QuickShell docs: https://quickshell.org/docs/
EOF
            ;;
    esac
    printf '  After installing the prerequisites, re-run: ./install.sh --no-deps\n\n'
}
