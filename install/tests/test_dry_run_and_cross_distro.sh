#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_make_tools_bin "$TMP_ROOT/tools"
qsua_init_fake_tools "$TMP_ROOT/fake"
export PATH="$TMP_ROOT/fake:$TMP_ROOT/tools"

# Mock pacman used only for the Arch dry-run plan (read-only queries).
cat > "$TMP_ROOT/fake/pacman" <<'EOF'
#!/bin/sh
case "${1:-}" in
    -Q) exit 1 ;;
    -Si)
        case "${2:-}" in
            ttf-jetbrains-mono-nerd) exit 1 ;;
            *) exit 0 ;;
        esac
        ;;
    *) exit 0 ;;
esac
EOF
chmod 755 "$TMP_ROOT/fake/pacman"

cat > "$TMP_ROOT/os-arch" <<'EOF'
NAME="Arch Linux"
PRETTY_NAME="Arch Linux"
ID=arch
ID_LIKE=arch
VERSION_ID="rolling"
EOF

cat > "$TMP_ROOT/os-fedora" <<'EOF'
NAME=Fedora
PRETTY_NAME="Fedora Linux 40 (Workstation Edition)"
ID=fedora
VERSION_ID=40
EOF

run_dry_run() {
    local name=$1
    local case_root="$TMP_ROOT/$name"
    mkdir -p "$case_root/home" "$case_root/tmp"
    (
        export HOME="$case_root/home"
        export XDG_CONFIG_HOME="$HOME/.config"
        export XDG_DATA_HOME="$HOME/.local/share"
        export XDG_STATE_HOME="$HOME/.local/state"
        export XDG_CACHE_HOME="$HOME/.cache"
        export TMPDIR="$case_root/tmp"
        bash "$INSTALL_SH" --dry-run > "$case_root/out.log" 2>&1
    )
}

# --- Arch dry-run: full plan, zero writes --------------------------------
export OS_RELEASE_FILE="$TMP_ROOT/os-arch"
run_dry_run arch
ARCH_OUT="$TMP_ROOT/arch/out.log"
assert_contains "$ARCH_OUT" "=== Dry-Run Installation Plan (no changes will be written to disk) ==="
assert_contains "$ARCH_OUT" "Distribution: Arch Linux (pkg manager: pacman, arch-family: 1)"
assert_contains "$ARCH_OUT" "Dependencies  : Arch/pacman"
assert_contains "$ARCH_OUT" "pacman      :"
assert_contains "$ARCH_OUT" "AUR         : ttf-jetbrains-mono-nerd"
assert_contains "$ARCH_OUT" "fail-closed download via manifest.json"
assert_contains "$ARCH_OUT" "Dry run complete. No files or directories were created or modified."
assert_not_contains "$ARCH_OUT" "Cross-Distro Preflight Summary"
assert_file_missing "$TMP_ROOT/arch/home/.config/quickshell"
assert_file_missing "$TMP_ROOT/arch/home/.local/state/quickshellua"
assert_file_missing "$TMP_ROOT/arch/home/.local/bin/wave"
assert_dir_empty "$TMP_ROOT/arch/home"
assert_dir_empty "$TMP_ROOT/arch/tmp"

# --- Fedora dry-run: cross-distro guide with dnf hints, zero writes ------
rm -f "$TMP_ROOT/fake/pacman" "$TMP_ROOT/fake/quickshell"
export OS_RELEASE_FILE="$TMP_ROOT/os-fedora"
run_dry_run fedora
FEDORA_OUT="$TMP_ROOT/fedora/out.log"
assert_contains "$FEDORA_OUT" "=== Dry-Run Installation Plan (no changes will be written to disk) ==="
assert_contains "$FEDORA_OUT" "=== QuickShellUA Cross-Distro Preflight Summary ==="
assert_contains "$FEDORA_OUT" "Distribution    : Fedora Linux 40 (Workstation Edition) (ID=fedora, ID_LIKE=none)"
assert_contains "$FEDORA_OUT" "Package manager : dnf"
assert_contains "$FEDORA_OUT" "sudo dnf install -y hyprland qt6-qtbase"
assert_contains "$FEDORA_OUT" "sudo dnf copr enable -y errornointernet/quickshell"
assert_contains "$FEDORA_OUT" "quickshell >= 0.3.0"
assert_contains "$FEDORA_OUT" "Dry run complete. No files or directories were created or modified."
assert_file_missing "$TMP_ROOT/fedora/home/.config/quickshell"
assert_file_missing "$TMP_ROOT/fedora/home/.local/state/quickshellua"
assert_dir_empty "$TMP_ROOT/fedora/home"
assert_dir_empty "$TMP_ROOT/fedora/tmp"

printf 'dry_run_and_cross_distro: PASS\n'
