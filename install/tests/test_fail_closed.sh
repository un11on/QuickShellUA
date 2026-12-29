#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_make_tools_bin "$TMP_ROOT/tools"
qsua_init_fake_tools "$TMP_ROOT/fake"
qsua_write_mock_curl "$TMP_ROOT/fake/curl"

# A cargo stub that always fails: after rejecting a prebuilt download the
# installer falls through to local build, which must not fabricate bin/qsua.
cat > "$TMP_ROOT/fake/cargo" <<'EOF'
#!/bin/sh
printf 'cargo build deliberately disabled in fail-closed test\n' >&2
exit 1
EOF
chmod 755 "$TMP_ROOT/fake/cargo"

export PATH="$TMP_ROOT/fake:$TMP_ROOT/tools"
export MOCK_RELEASE_DIR="$TMP_ROOT/release"
export MOCK_CURL_LOG="$TMP_ROOT/curl.log"
export OS_RELEASE_FILE="$TMP_ROOT/os-arch"

cat > "$OS_RELEASE_FILE" <<'EOF'
NAME="Arch Linux"
PRETTY_NAME="Arch Linux"
ID=arch
ID_LIKE=arch
VERSION_ID="rolling"
EOF

TARGET="$HOME/.config/quickshell"

reset_case() {
    rm -rf -- "$HOME/.config" "$HOME/.local" "$MOCK_RELEASE_DIR"
    mkdir -p -- "$HOME"
    : > "$MOCK_CURL_LOG"
}

run_fail_closed() {
    local out=$1
    bash "$INSTALL_SH" --no-deps --no-autostart --no-launch --no-conflicts --yes \
        >"$out" 2>&1
}

# --- Case 1: manifest SHA-256 does not match downloaded binary -----------
reset_case
mkdir -p "$MOCK_RELEASE_DIR"
qsua_write_mock_qsua "$MOCK_RELEASE_DIR/qsua-linux-x86_64"
MARKER="$TMP_ROOT/should-not-run.marker"
cat > "$MOCK_RELEASE_DIR/qsua-linux-x86_64" <<EOF
#!/bin/sh
: > "$MARKER"
printf 'qsua %s\n' "$REPO_VERSION"
exit 0
EOF
chmod 755 "$MOCK_RELEASE_DIR/qsua-linux-x86_64"
cat > "$MOCK_RELEASE_DIR/manifest.json" <<'EOF'
{
  "schema": 1,
  "assets": {
    "x86_64-linux-gnu": {
      "file": "qsua-linux-x86_64",
      "sha256": "0000000000000000000000000000000000000000000000000000000000000000",
      "glibc_min": "2.31"
    }
  }
}
EOF
run_fail_closed "$TMP_ROOT/case-wrong-sha.log"
assert_contains "$TMP_ROOT/case-wrong-sha.log" "SHA256 mismatch"
assert_contains "$TMP_ROOT/case-wrong-sha.log" "qsua_mode=absent"
assert_file_missing "$TARGET/bin/qsua"
assert_file_missing "$MARKER"
assert_contains "$MOCK_CURL_LOG" "qsua-linux-x86_64"
assert_file_missing "$HOME/.local/bin/wave"
assert_contains "$XDG_STATE_HOME/quickshellua/state" "qsua_mode=absent"

# --- Case 2: manifest glibc_min is newer than host glibc -----------------
reset_case
mkdir -p "$MOCK_RELEASE_DIR"
qsua_write_mock_qsua "$MOCK_RELEASE_DIR/qsua-linux-x86_64"
sha=$(sha256sum -- "$MOCK_RELEASE_DIR/qsua-linux-x86_64" | awk '{print $1}')
cat > "$MOCK_RELEASE_DIR/manifest.json" <<EOF
{
  "schema": 1,
  "assets": {
    "x86_64-linux-gnu": {
      "file": "qsua-linux-x86_64",
      "sha256": "$sha",
      "glibc_min": "9.99"
    }
  }
}
EOF
run_fail_closed "$TMP_ROOT/case-glibc.log"
assert_contains "$TMP_ROOT/case-glibc.log" "System glibc (2.39) is older than prebuilt binary requirement (9.99)"
assert_contains "$TMP_ROOT/case-glibc.log" "qsua_mode=absent"
assert_file_missing "$TARGET/bin/qsua"
assert_file_missing "$HOME/.local/bin/wave"
assert_contains "$MOCK_CURL_LOG" "manifest.json"
assert_not_contains "$MOCK_CURL_LOG" "qsua-linux-x86_64"

# --- Case 3: missing checksums/manifest -> fail-closed -------------------
reset_case
mkdir -p "$MOCK_RELEASE_DIR"
cat > "$TMP_ROOT/fake/curl" <<'EOF'
#!/bin/sh
out=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out=$2; shift 2 ;;
        --connect-timeout|--max-time) shift 2 ;;
        -*) shift ;;
        *) shift ;;
    esac
done
[ -n "$out" ] || exit 2
printf 'not found\n' > "$out"
exit 22
EOF
chmod 755 "$TMP_ROOT/fake/curl"
run_fail_closed "$TMP_ROOT/case-no-checksum.log"
assert_contains "$TMP_ROOT/case-no-checksum.log" "Could not download manifest.json or SHA256SUMS.txt"
assert_contains "$TMP_ROOT/case-no-checksum.log" "qsua_mode=absent"
assert_file_missing "$TARGET/bin/qsua"
assert_contains "$XDG_STATE_HOME/quickshellua/state" "qsua_mode=absent"

# --- Case 4: aarch64 selects assets["aarch64-linux-gnu"] & enforces SHA-256
qsua_write_mock_curl "$TMP_ROOT/fake/curl"
reset_case
qsua_write_mock_release "$MOCK_RELEASE_DIR"
MOCK_UNAME_M="aarch64" run_fail_closed "$TMP_ROOT/case-aarch64-ok.log"
assert_contains "$TMP_ROOT/case-aarch64-ok.log" "(aarch64-linux-gnu)"
assert_contains "$MOCK_CURL_LOG" "qsua-linux-aarch64"
assert_not_contains "$MOCK_CURL_LOG" "qsua-linux-x86_64"
assert_file_exists "$TARGET/bin/qsua"
assert_file_missing "$TARGET/settings.json"
assert_file_exists "$TARGET/scripts/self_update.sh"
assert_file_exists "$TARGET/scripts/profile_io.py"
assert_contains "$XDG_STATE_HOME/quickshellua/state" "qsua_mode=release"

reset_case
mkdir -p "$MOCK_RELEASE_DIR"
qsua_write_mock_qsua "$MOCK_RELEASE_DIR/qsua-linux-aarch64"
cat > "$MOCK_RELEASE_DIR/manifest.json" <<'EOF'
{
  "schema": 1,
  "assets": {
    "aarch64-linux-gnu": {
      "file": "qsua-linux-aarch64",
      "sha256": "1111111111111111111111111111111111111111111111111111111111111111",
      "glibc_min": "2.31"
    }
  }
}
EOF
MOCK_UNAME_M="aarch64" run_fail_closed "$TMP_ROOT/case-aarch64-badsha.log"
assert_contains "$TMP_ROOT/case-aarch64-badsha.log" "SHA256 mismatch"
assert_file_missing "$TARGET/bin/qsua"
assert_contains "$XDG_STATE_HOME/quickshellua/state" "qsua_mode=absent"

printf 'fail_closed: PASS\n'
