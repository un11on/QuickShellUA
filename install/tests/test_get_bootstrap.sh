#!/usr/bin/env bash
# Sandboxed tests for install/get.sh: release resolution, fail-closed checksum
# verification, SHA256SUMS fallback and argument forwarding.
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_make_tools_bin "$TMP_ROOT/tools"
qsua_make_tools_bin "$TMP_ROOT/tools-nopy" python3
qsua_init_fake_tools "$TMP_ROOT/fake"

export MOCK_GET_RELEASE="$TMP_ROOT/release"
export MOCK_INSTALL_LOG="$TMP_ROOT/install-stub.log"
export MOCK_CURL_LOG="$TMP_ROOT/curl.log"
export MOCK_LATEST_TAG="v$REPO_VERSION"

cat > "$TMP_ROOT/fake/curl" <<'EOF'
#!/bin/sh
out=""
url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o)
            out=$2
            shift 2
            ;;
        -H|--connect-timeout|--max-time|--retry|--speed-limit|--speed-time)
            shift 2
            ;;
        -*)
            shift
            ;;
        *)
            url=$1
            shift
            ;;
    esac
done
if [ -n "${MOCK_CURL_LOG:-}" ]; then
    printf '%s\n' "$url" >> "$MOCK_CURL_LOG"
fi
case "$url" in
    */releases/latest)
        printf '{"tag_name":"%s"}\n' "${MOCK_LATEST_TAG:?}"
        exit 0
        ;;
esac
[ -n "$out" ] || exit 2
base=${url##*/}
src="${MOCK_GET_RELEASE:?}/$base"
[ -f "$src" ] || exit 22
cp -- "$src" "$out"
EOF
chmod 755 "$TMP_ROOT/fake/curl"

ARCHIVE_NAME="quickshellua-v${REPO_VERSION}.tar.gz"
ARCHIVE="$MOCK_GET_RELEASE/$ARCHIVE_NAME"

build_release() {
    rm -rf -- "$TMP_ROOT/archive-build" "$MOCK_GET_RELEASE"
    mkdir -p -- "$TMP_ROOT/archive-build/QuickShellUA-${REPO_VERSION}" "$MOCK_GET_RELEASE"
    local stub_dir="$TMP_ROOT/archive-build/QuickShellUA-${REPO_VERSION}"
    cat > "$stub_dir/install.sh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "${MOCK_INSTALL_LOG:?}"
printf 'stub install.sh ran\n'
EOF
    chmod 755 "$stub_dir/install.sh"
    tar -czf "$ARCHIVE" -C "$TMP_ROOT/archive-build" "QuickShellUA-${REPO_VERSION}"

    local sha size
    sha=$(sha256sum -- "$ARCHIVE" | awk '{print $1}')
    size=$(stat -c '%s' "$ARCHIVE")
    cat > "$MOCK_GET_RELEASE/manifest.json" <<EOF
{
  "schema": 1,
  "version": "${REPO_VERSION}",
  "source": {
    "file": "${ARCHIVE_NAME}",
    "sha256": "${sha}",
    "size": ${size}
  }
}
EOF
    printf '%s  %s\n' "$sha" "$ARCHIVE_NAME" > "$MOCK_GET_RELEASE/SHA256SUMS.txt"
}

reset_logs() {
    : > "$MOCK_INSTALL_LOG"
    : > "$MOCK_CURL_LOG"
}

# --- 1) Latest release via GitHub API, manifest verification -------------
build_release
reset_logs
PATH="$TMP_ROOT/fake:$TMP_ROOT/tools" bash "$REPO_ROOT/install/get.sh" \
    --no-deps --yes >"$TMP_ROOT/latest.log" 2>&1
assert_contains "$TMP_ROOT/latest.log" "Resolving latest QuickShellUA release..."
assert_contains "$TMP_ROOT/latest.log" "QuickShellUA installer bootstrap for v${REPO_VERSION}"
assert_contains "$TMP_ROOT/latest.log" "SHA-256 verified"
assert_contains "$TMP_ROOT/latest.log" "Running verified install.sh with arguments: --no-deps --yes"
assert_contains "$MOCK_INSTALL_LOG" "--no-deps --yes"
assert_contains "$MOCK_CURL_LOG" "/releases/latest"
assert_contains "$MOCK_CURL_LOG" "/manifest.json"

# --- 2) Pinned version without python3 (pure-shell manifest parsing) -----
build_release
reset_logs
PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" bash "$REPO_ROOT/install/get.sh" \
    --version "${REPO_VERSION}" --no-native >"$TMP_ROOT/pinned.log" 2>&1
assert_contains "$TMP_ROOT/pinned.log" "QuickShellUA installer bootstrap for v${REPO_VERSION}"
assert_contains "$TMP_ROOT/pinned.log" "SHA-256 verified"
assert_not_contains "$TMP_ROOT/pinned.log" "Resolving latest"
assert_contains "$MOCK_INSTALL_LOG" "--no-native"

# --- 3) SHA256SUMS.txt fallback when manifest.json is absent -------------
build_release
rm -f -- "$MOCK_GET_RELEASE/manifest.json"
reset_logs
PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" bash "$REPO_ROOT/install/get.sh" \
    --version "v${REPO_VERSION}" --no-launch >"$TMP_ROOT/sums.log" 2>&1
assert_contains "$TMP_ROOT/sums.log" "SHA256SUMS.txt"
assert_contains "$TMP_ROOT/sums.log" "SHA-256 verified"
assert_contains "$MOCK_INSTALL_LOG" "--no-launch"

# --- 4) Archive checksum mismatch -> fail closed, installer never runs ---
build_release
reset_logs
printf 'tampered archive contents\n' > "$ARCHIVE"
if PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" bash "$REPO_ROOT/install/get.sh" \
        --version "v${REPO_VERSION}" --dry-run >"$TMP_ROOT/mismatch.log" 2>&1; then
    qsua_fail "get.sh accepted a tampered archive"
fi
assert_contains "$TMP_ROOT/mismatch.log" "SHA-256 mismatch"
assert_eq "" "$(cat "$MOCK_INSTALL_LOG")" "install.sh must not run on checksum mismatch"

# --- 5) Missing checksum sources -> fail closed --------------------------
build_release
rm -f -- "$MOCK_GET_RELEASE/manifest.json" "$MOCK_GET_RELEASE/SHA256SUMS.txt"
reset_logs
if PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" bash "$REPO_ROOT/install/get.sh" \
        --version "v${REPO_VERSION}" >"$TMP_ROOT/no-checksum.log" 2>&1; then
    qsua_fail "get.sh accepted a release with no checksums"
fi
assert_contains "$TMP_ROOT/no-checksum.log" "Fail-closed: no valid SHA-256"
assert_not_contains "$MOCK_CURL_LOG" "$ARCHIVE_NAME"
assert_eq "" "$(cat "$MOCK_INSTALL_LOG")" "install.sh must not run without checksums"

# --- 6) Invalid tag rejected before any network access -------------------
: > "$MOCK_CURL_LOG"
if PATH="$TMP_ROOT/fake:$TMP_ROOT/tools" bash "$REPO_ROOT/install/get.sh" \
        --version 'v1;evil' >"$TMP_ROOT/invalid-tag.log" 2>&1; then
    qsua_fail "get.sh accepted an invalid tag"
fi
assert_contains "$TMP_ROOT/invalid-tag.log" "Invalid version/tag"
assert_eq "" "$(cat "$MOCK_CURL_LOG")" "invalid tag must not trigger network access"

# --- 7) --help is offline and exits 0 ------------------------------------
PATH="$TMP_ROOT/fake:$TMP_ROOT/tools" bash "$REPO_ROOT/install/get.sh" \
    --help >"$TMP_ROOT/help.log" 2>&1
assert_contains "$TMP_ROOT/help.log" "Usage: install/get.sh"

printf 'get_bootstrap: PASS\n'
