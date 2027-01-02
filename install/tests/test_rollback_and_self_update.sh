#!/usr/bin/env bash
# Sandboxed tests for `install.sh --rollback` and `scripts/self_update.sh`:
#   1) Upgrade snapshot (.previous) and `--rollback` preserve & restore
#      `shaders/` and `docs/` while keeping user `settings.json` untouched.
#   2) `scripts/self_update.sh` queries `un11on/Obriy` by default, exposes
#      accurate `updateAvailable` semver comparison, blocks accidental
#      downgrades / same-version overwrites unless `--force` is passed, and
#      updates & rolls back `shaders/` and `docs/` cleanly.
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

mkdir -p "$XDG_CONFIG_HOME/hypr"
printf 'bind = SUPER, Q, exec, kitty\n' > "$XDG_CONFIG_HOME/hypr/hyprland.conf"

TARGET="$XDG_CONFIG_HOME/quickshell"

# ---------------------------------------------------------------------------
# 1) install.sh upgrade -> .previous snapshot -> install.sh --rollback
# ---------------------------------------------------------------------------
qsua_run_install "$TMP_ROOT/install-v1.log"
assert_file_exists "$TARGET/shell.qml"

# Modify real managed files in shaders/ and docs/ (+ user settings.json) to simulate v1 state
REAL_SHADER="$TARGET/shaders/wallpaper_transition.frag.qsb"
REAL_DOC="$TARGET/docs/sway.conf"
assert_file_exists "$REAL_SHADER"
assert_file_exists "$REAL_DOC"
printf 'custom-v1-shader\n' > "$REAL_SHADER"
printf '# custom-v1-doc\n' > "$REAL_DOC"
printf '{"Theme":{"activeTheme":"UserCustom"}}\n' > "$TARGET/settings.json"

# Run upgrade (overwrites managed files with repo v2 files and saves v1 into .previous)
qsua_run_install "$TMP_ROOT/install-v2.log"
assert_file_exists "$TARGET/.previous/shaders/wallpaper_transition.frag.qsb"
assert_file_exists "$TARGET/.previous/docs/sway.conf"
assert_contains "$TARGET/.previous/shaders/wallpaper_transition.frag.qsb" "custom-v1-shader"
assert_contains "$TARGET/.previous/docs/sway.conf" "custom-v1-doc"
assert_not_contains "$REAL_SHADER" "custom-v1-shader"
assert_not_contains "$REAL_DOC" "custom-v1-doc"

# Execute --rollback -> restores v1 shaders/ and docs/ while preserving settings.json
bash "$INSTALL_SH" --rollback >"$TMP_ROOT/rollback.log" 2>&1
assert_contains "$REAL_SHADER" "custom-v1-shader"
assert_contains "$REAL_DOC" "custom-v1-doc"
assert_contains "$TARGET/settings.json" "UserCustom"

# Plant extra sentinels before self_update.sh directory swap test
printf 'custom-v1-shader\n' > "$TARGET/shaders/rollback_sentinel.qsb"
printf 'custom-v1-doc\n' > "$TARGET/docs/rollback_sentinel.conf"

# ---------------------------------------------------------------------------
# 2) scripts/self_update.sh: Obriy repo URL, downgrade guard, shaders/docs swap
# ---------------------------------------------------------------------------
export MOCK_SU_DIR="$TMP_ROOT/su-release"
export MOCK_CURL_LOG="$TMP_ROOT/su-curl.log"
mkdir -p "$MOCK_SU_DIR"

cat > "$TMP_ROOT/fake/curl" <<'EOF'
#!/bin/sh
out=""
url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out=$2; shift 2 ;;
        -H|--connect-timeout|--max-time|--retry|--retry-delay|--speed-limit|--speed-time) shift 2 ;;
        -*) shift ;;
        *) url=$1; shift ;;
    esac
done
if [ -n "${MOCK_CURL_LOG:-}" ]; then
    printf '%s\n' "$url" >> "$MOCK_CURL_LOG"
fi
[ -n "$out" ] || exit 2
base=${url##*/}
src="${MOCK_SU_DIR:?}/$base"
[ -f "$src" ] || exit 22
cp -- "$src" "$out"
EOF
chmod 755 "$TMP_ROOT/fake/curl"

make_mock_su_release() {
    local rel_ver=$1 shader_marker=$2 doc_marker=$3
    rm -rf -- "$TMP_ROOT/su-tree" "$MOCK_SU_DIR"
    mkdir -p "$TMP_ROOT/su-tree/Obriy-${rel_ver}/components" \
             "$TMP_ROOT/su-tree/Obriy-${rel_ver}/scripts" \
             "$TMP_ROOT/su-tree/Obriy-${rel_ver}/shaders" \
             "$TMP_ROOT/su-tree/Obriy-${rel_ver}/docs" \
             "$TMP_ROOT/su-tree/Obriy-${rel_ver}/assets" \
             "$MOCK_SU_DIR"
    local tree="$TMP_ROOT/su-tree/Obriy-${rel_ver}"
    printf '// shell %s\n' "$rel_ver" > "$tree/shell.qml"
    printf '// comp %s\n' "$rel_ver" > "$tree/components/Dummy.qml"
    cp -p -- "$REPO_ROOT/scripts/self_update.sh" "$tree/scripts/self_update.sh"
    printf '%s\n' "$shader_marker" > "$tree/shaders/update_test.qsb"
    printf '%s\n' "$doc_marker" > "$tree/docs/update_test.conf"
    printf 'wall\n' > "$tree/assets/obriy-wallpaper.jpg"
    printf '%s\n' "$rel_ver" > "$tree/VERSION"

    local tarball="obriy-v${rel_ver}.tar.gz"
    tar -czf "$MOCK_SU_DIR/$tarball" -C "$TMP_ROOT/su-tree" "Obriy-${rel_ver}"
    qsua_write_mock_qsua "$MOCK_SU_DIR/qsua-linux-x86_64"
    qsua_write_mock_qsua "$MOCK_SU_DIR/qsua-linux-aarch64"

    local src_sha bin_sha_x86 bin_sha_arm
    src_sha=$(sha256sum -- "$MOCK_SU_DIR/$tarball" | awk '{print $1}')
    bin_sha_x86=$(sha256sum -- "$MOCK_SU_DIR/qsua-linux-x86_64" | awk '{print $1}')
    bin_sha_arm=$(sha256sum -- "$MOCK_SU_DIR/qsua-linux-aarch64" | awk '{print $1}')

    cat > "$MOCK_SU_DIR/manifest.json" <<EOF
{
  "version": "${rel_ver}",
  "tag": "v${rel_ver}",
  "source": {
    "file": "${tarball}",
    "sha256": "${src_sha}"
  },
  "assets": {
    "x86_64-linux-gnu": {
      "file": "qsua-linux-x86_64",
      "sha256": "${bin_sha_x86}"
    },
    "aarch64-linux-gnu": {
      "file": "qsua-linux-aarch64",
      "sha256": "${bin_sha_arm}"
    }
  }
}
EOF
}

printf '3.0.0\n' > "$TARGET/VERSION"

# 2a) Remote version older than installed (2.9.0 < 3.0.0) -> updateAvailable:false & update blocked
make_mock_su_release "2.9.0" "old-shader" "old-doc"
: > "$MOCK_CURL_LOG"
bash "$TARGET/scripts/self_update.sh" check >"$TMP_ROOT/su-check-old.json"
assert_contains "$MOCK_CURL_LOG" "https://github.com/un11on/Obriy/releases/latest/download/manifest.json"
assert_not_contains "$MOCK_CURL_LOG" "QuickShellUA"
assert_contains "$TMP_ROOT/su-check-old.json" '"updateAvailable":false'

if bash "$TARGET/scripts/self_update.sh" update >"$TMP_ROOT/su-downgrade.log" 2>&1; then
    qsua_fail "self_update.sh allowed an accidental downgrade from 3.0.0 to 2.9.0"
fi
assert_contains "$TMP_ROOT/su-downgrade.log" "ERROR|up_to_date_or_older|"
assert_eq "3.0.0" "$(tr -d '[:space:]' < "$TARGET/VERSION")" "VERSION unchanged after blocked downgrade"

# 2b) Remote version newer (3.1.0 > 3.0.0) -> updateAvailable:true, updates shaders/ & docs/, and rollback restores 3.0.0
make_mock_su_release "3.1.0" "shader-v310" "doc-v310"
bash "$TARGET/scripts/self_update.sh" check >"$TMP_ROOT/su-check-new.json"
assert_contains "$TMP_ROOT/su-check-new.json" '"updateAvailable":true'

bash "$TARGET/scripts/self_update.sh" update >"$TMP_ROOT/su-update.log" 2>&1
assert_contains "$TMP_ROOT/su-update.log" 'RESULT|{"ok":true,"action":"update","version":"3.1.0"'
assert_eq "3.1.0" "$(tr -d '[:space:]' < "$TARGET/VERSION")" "VERSION updated to 3.1.0"
assert_contains "$TARGET/shaders/update_test.qsb" "shader-v310"
assert_contains "$TARGET/docs/update_test.conf" "doc-v310"
assert_contains "$TARGET/settings.json" "UserCustom"

# Self-updater rollback restores previous shaders/, docs/, and VERSION 3.0.0
bash "$TARGET/scripts/self_update.sh" rollback >"$TMP_ROOT/su-rollback.log" 2>&1
assert_eq "3.0.0" "$(tr -d '[:space:]' < "$TARGET/VERSION")" "VERSION rolled back to 3.0.0"
assert_file_exists "$TARGET/shaders/rollback_sentinel.qsb"
assert_file_exists "$TARGET/docs/rollback_sentinel.conf"
assert_contains "$TARGET/settings.json" "UserCustom"

printf 'rollback_and_self_update: PASS\n'
