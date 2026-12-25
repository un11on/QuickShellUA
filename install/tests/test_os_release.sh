#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_make_tools_bin "$TMP_ROOT/tools"
export PATH="$TMP_ROOT/tools"

# shellcheck source=scripts/lib/os_release.sh
. "$REPO_ROOT/scripts/lib/os_release.sh"

write_fixture() {
    local path=$1
    cat > "$path"
}

# --- Arch ---------------------------------------------------------------
write_fixture "$TMP_ROOT/os-arch" <<'EOF'
NAME="Arch Linux"
PRETTY_NAME="Arch Linux"
ID=arch
ID_LIKE=arch
VERSION_ID="rolling"
EOF
OS_RELEASE_FILE="$TMP_ROOT/os-arch"
assert_ok "load Arch os-release" qsua_load_os_release
assert_eq "arch" "$OS_ID" "Arch ID"
assert_eq "Arch Linux" "$OS_NAME" "Arch NAME quotes stripped"
assert_eq "rolling" "$OS_VERSION_ID" "Arch VERSION_ID"
assert_eq "1" "$IS_ARCH_FAMILY" "Arch is Arch family"
assert_eq "pacman" "$(detect_pkg_manager)" "Arch package manager"

# --- CachyOS ------------------------------------------------------------
write_fixture "$TMP_ROOT/os-cachy" <<'EOF'
NAME="CachyOS Linux"
PRETTY_NAME="CachyOS Linux"
ID=cachyos
ID_LIKE="arch"
VERSION_ID="rolling"
EOF
OS_RELEASE_FILE="$TMP_ROOT/os-cachy"
assert_ok "load CachyOS os-release" qsua_load_os_release
assert_eq "cachyos" "$OS_ID" "CachyOS ID"
assert_eq "1" "$IS_ARCH_FAMILY" "CachyOS is Arch family via ID_LIKE"
assert_eq "pacman" "$(detect_pkg_manager)" "CachyOS package manager"

# --- Fedora -------------------------------------------------------------
write_fixture "$TMP_ROOT/os-fedora" <<'EOF'
NAME=Fedora
PRETTY_NAME="Fedora Linux 40 (Workstation Edition)"
ID=fedora
VERSION_ID=40
EOF
OS_RELEASE_FILE="$TMP_ROOT/os-fedora"
assert_ok "load Fedora os-release" qsua_load_os_release
assert_eq "fedora" "$OS_ID" "Fedora ID"
assert_eq "0" "$IS_ARCH_FAMILY" "Fedora is not Arch family"
assert_eq "dnf" "$(detect_pkg_manager)" "Fedora package manager"

# --- Ubuntu -------------------------------------------------------------
write_fixture "$TMP_ROOT/os-ubuntu" <<'EOF'
NAME="Ubuntu"
PRETTY_NAME="Ubuntu 24.04.1 LTS"
ID=ubuntu
ID_LIKE=debian
VERSION_ID="24.04"
EOF
OS_RELEASE_FILE="$TMP_ROOT/os-ubuntu"
assert_ok "load Ubuntu os-release" qsua_load_os_release
assert_eq "ubuntu" "$OS_ID" "Ubuntu ID"
assert_eq "24.04" "$OS_VERSION_ID" "Ubuntu VERSION_ID"
assert_eq "apt" "$(detect_pkg_manager)" "Ubuntu package manager"

# --- openSUSE -----------------------------------------------------------
write_fixture "$TMP_ROOT/os-opensuse" <<'EOF'
NAME="openSUSE Tumbleweed"
PRETTY_NAME="openSUSE Tumbleweed"
ID="opensuse-tumbleweed"
ID_LIKE="opensuse suse"
VERSION_ID="20261224"
EOF
OS_RELEASE_FILE="$TMP_ROOT/os-opensuse"
assert_ok "load openSUSE os-release" qsua_load_os_release
assert_eq "opensuse-tumbleweed" "$OS_ID" "openSUSE ID with double quotes"
assert_eq "zypper" "$(detect_pkg_manager)" "openSUSE package manager"

# --- Quoting, last assignment wins -------------------------------------
write_fixture "$TMP_ROOT/os-quotes" <<'EOF'
ID=first
ID='final-id'
NAME="Value With Spaces"
PRETTY_NAME='Single Quoted Name'
ID_LIKE="first second"
ID_LIKE=debian
EOF
OS_RELEASE_FILE="$TMP_ROOT/os-quotes"
assert_ok "load quoted os-release" qsua_load_os_release
assert_eq "final-id" "$OS_ID" "last ID assignment wins"
assert_eq "Value With Spaces" "$OS_NAME" "double quotes stripped"
assert_eq "Single Quoted Name" "$OS_PRETTY_NAME" "single quotes stripped"
assert_eq "debian" "$OS_ID_LIKE" "last ID_LIKE assignment wins"
assert_eq "apt" "$(detect_pkg_manager)" "quoted ID_LIKE maps to apt"

# --- CRLF line endings --------------------------------------------------
printf 'NAME="CRLF Arch"\r\nID=arch\r\nID_LIKE=arch\r\nVERSION_ID="rolling"\r\n' \
    > "$TMP_ROOT/os-crlf"
OS_RELEASE_FILE="$TMP_ROOT/os-crlf"
assert_ok "load CRLF os-release" qsua_load_os_release
assert_eq "CRLF Arch" "$OS_NAME" "CRLF stripped from quoted NAME"
assert_eq "arch" "$OS_ID" "CRLF stripped from ID"
assert_eq "1" "$IS_ARCH_FAMILY" "CRLF Arch family detected"
assert_eq "pacman" "$(detect_pkg_manager)" "CRLF Arch package manager"

# --- Missing file resets globals and returns failure --------------------
OS_RELEASE_FILE="$TMP_ROOT/does-not-exist"
assert_fail "missing os-release returns non-zero" qsua_load_os_release
assert_eq "" "$OS_ID" "globals reset on missing os-release"
assert_eq "0" "$IS_ARCH_FAMILY" "Arch family reset on missing os-release"

# --- /usr/lib/os-release fallback --------------------------------------
write_fixture "$TMP_ROOT/usr-lib-os-release" <<'EOF'
NAME="Fallback Fedora"
ID=fedora
VERSION_ID=41
EOF
OS_RELEASE_FILE=""
QS_OS_RELEASE_ETC="$TMP_ROOT/no-etc-os-release" \
    QS_OS_RELEASE_LIB="$TMP_ROOT/usr-lib-os-release" \
    qsua_load_os_release
assert_eq "fedora" "$OS_ID" "fallback to /usr/lib/os-release"
assert_eq "Fallback Fedora" "$OS_NAME" "fallback NAME parsed"
assert_eq "dnf" "$(detect_pkg_manager)" "fallback distro package manager"

# --- /etc/os-release preferred over /usr/lib/os-release ----------------
write_fixture "$TMP_ROOT/etc-os-release" <<'EOF'
ID=arch
NAME="Etc Arch"
EOF
OS_RELEASE_FILE=""
QS_OS_RELEASE_ETC="$TMP_ROOT/etc-os-release" \
    QS_OS_RELEASE_LIB="$TMP_ROOT/usr-lib-os-release" \
    qsua_load_os_release
assert_eq "arch" "$OS_ID" "etc override preferred over usr/lib override"
assert_eq "1" "$IS_ARCH_FAMILY" "etc override sets Arch family"

# --- detect_pkg_manager binary fallback ---------------------------------
OS_ID=unknown
OS_ID_LIKE=""
mkdir -p "$TMP_ROOT/pm-only-dnf" "$TMP_ROOT/pm-all" "$TMP_ROOT/pm-empty"
printf '#!/bin/sh\nexit 0\n' > "$TMP_ROOT/pm-only-dnf/dnf"
printf '#!/bin/sh\nexit 0\n' > "$TMP_ROOT/pm-all/dnf"
printf '#!/bin/sh\nexit 0\n' > "$TMP_ROOT/pm-all/apt-get"
printf '#!/bin/sh\nexit 0\n' > "$TMP_ROOT/pm-all/pacman"
printf '#!/bin/sh\nexit 0\n' > "$TMP_ROOT/pm-all/zypper"
chmod 755 "$TMP_ROOT"/pm-only-dnf/* "$TMP_ROOT"/pm-all/*
assert_eq "dnf" "$(PATH="$TMP_ROOT/pm-only-dnf" detect_pkg_manager)" "binary fallback dnf"
assert_eq "pacman" "$(PATH="$TMP_ROOT/pm-all" detect_pkg_manager)" "binary fallback priority pacman"
assert_eq "unknown" "$(PATH="$TMP_ROOT/pm-empty" detect_pkg_manager)" "binary fallback unknown"
OS_ID=arch
assert_eq "pacman" "$(PATH="$TMP_ROOT/pm-only-dnf" detect_pkg_manager)" "ID takes priority over PATH binaries"

# --- Version comparison --------------------------------------------------
assert_ok "0.3.2 >= 0.3.0" qsua_version_ge 0.3.2 0.3.0
assert_fail "0.2.9 < 0.3.0" qsua_version_ge 0.2.9 0.3.0
assert_ok "2.10 >= 2.9" qsua_version_ge 2.10 2.9
assert_fail "missing version is not >=" qsua_version_ge "" 0.3.0

printf 'os_release: PASS\n'
