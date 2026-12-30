#!/usr/bin/env bash
# Simulates the AUR package layout: a read-only /usr/share/quickshellua tree
# with a bundled bin/qsua binary, deployed for the user via quickshellua-setup
# (install.sh --no-deps). Must install offline without touching curl.
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_make_tools_bin "$TMP_ROOT/tools"
qsua_make_tools_bin "$TMP_ROOT/tools-nopy" python3
qsua_init_fake_tools "$TMP_ROOT/fake"
qsua_write_mock_curl "$TMP_ROOT/fake/curl"

export PATH="$TMP_ROOT/fake:$TMP_ROOT/tools"
export QSUA_IGNORE_BUNDLED_BIN=0
export MOCK_CURL_LOG="$TMP_ROOT/curl.log"
export OS_RELEASE_FILE="$TMP_ROOT/os-arch"
export MOCK_INSTALL_LOG="$TMP_ROOT/unused.log"
: > "$MOCK_CURL_LOG"

cat > "$OS_RELEASE_FILE" <<'EOF'
NAME="Arch Linux"
PRETTY_NAME="Arch Linux"
ID=arch
ID_LIKE=arch
VERSION_ID="rolling"
EOF

SYS_TREE="$TMP_ROOT/usr-share-quickshellua"
mkdir -p "$SYS_TREE/scripts/lib" "$SYS_TREE/components" "$SYS_TREE/shaders" "$SYS_TREE/bin"
cp "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$SYS_TREE/"
cp "$REPO_ROOT"/scripts/lib/*.sh "$SYS_TREE/scripts/lib/"
cp "$REPO_ROOT/VERSION" "$REPO_ROOT/LICENSE" "$SYS_TREE/"
printf '// stub shell\n' > "$SYS_TREE/shell.qml"
printf '// stub config\n' > "$SYS_TREE/components/Config.qml"
qsua_write_mock_qsua "$SYS_TREE/bin/qsua"
chmod 755 "$SYS_TREE/install.sh" "$SYS_TREE/uninstall.sh" "$SYS_TREE/bin/qsua"
chmod -R a-w "$SYS_TREE"

TARGET="$HOME/.config/quickshell"
WAVE_LINK="$HOME/.local/bin/wave"
STATE_FILE="$XDG_STATE_HOME/quickshellua/state"

# --- Dry-run advertises the bundled binary and writes nothing ------------
bash "$SYS_TREE/install.sh" --dry-run --no-deps >"$TMP_ROOT/dry-run.log" 2>&1
assert_contains "$TMP_ROOT/dry-run.log" "bundled $SYS_TREE/bin/qsua (SHA-256 + smoke test) -> $TARGET/bin/qsua"
assert_file_missing "$TARGET"
assert_file_missing "$STATE_FILE"
assert_file_missing "$WAVE_LINK"

# --- Offline per-user deployment from the read-only system tree ----------
bash "$SYS_TREE/install.sh" --no-deps --yes --no-launch --no-autostart --no-conflicts \
    >"$TMP_ROOT/install.log" 2>&1
assert_file_exists "$TARGET/bin/qsua"
assert_ok "bundled binary copied intact" cmp -s "$SYS_TREE/bin/qsua" "$TARGET/bin/qsua"
assert_contains "$TMP_ROOT/install.log" "Installed bundled native backend: $TARGET/bin/qsua"
assert_contains "$STATE_FILE" "qsua_mode=bundled"
assert_contains "$TARGET/.quickshellua-manifest" "# binary  "
assert_ok "wave symlink points to installed binary" \
    test "$(readlink -- "$WAVE_LINK")" = "$TARGET/bin/qsua"
assert_eq "" "$(cat "$MOCK_CURL_LOG")" "bundled install must not invoke curl"
assert_not_contains "$TMP_ROOT/install.log" "Downloading prebuilt"

# --- Uninstall removes the verified bundled binary -----------------------
env PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" \
    bash "$SYS_TREE/uninstall.sh" >"$TMP_ROOT/uninstall.log" 2>&1
assert_file_missing "$TARGET/bin/qsua"
assert_file_missing "$WAVE_LINK"
assert_file_missing "$STATE_FILE"
assert_file_missing "$TARGET/.quickshellua-manifest"

chmod -R u+w "$SYS_TREE"
printf 'bundled_system_tree: PASS\n'
