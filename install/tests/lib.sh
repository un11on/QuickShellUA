#!/usr/bin/env bash
# shellcheck shell=bash
# Shared sandbox, mock-tool and assertion helpers for QuickShellUA installer tests.
# Everything written by tests lives under a per-test TMP_ROOT; real $HOME and
# real system services are never touched.

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
REPO_ROOT=$(cd -- "$TESTS_DIR/../.." && pwd -P)
# shellcheck disable=SC2034 # consumed by test scripts that source this library
INSTALL_SH="$REPO_ROOT/install.sh"
# shellcheck disable=SC2034 # consumed by test scripts that source this library
UNINSTALL_SH="$REPO_ROOT/uninstall.sh"
REPO_VERSION=$(tr -d '[:space:]' < "$REPO_ROOT/VERSION")

QS_TOOL_COMMANDS=(
    bash sh env awk sed grep head tail tr cut sort uniq wc cat cp mv rm rmdir
    mkdir chmod ln readlink realpath dirname basename find mktemp date stat uname
    id sha256sum cmp df install touch flock tar gzip python3 getconf ldd xargs ls
    sleep tee diff
)

qsua_fail() {
    printf 'ASSERT FAILED: %s\n' "$*" >&2
    exit 1
}

assert_eq() {
    local expected=$1 actual=$2 msg=${3:-values differ}
    if [ "$expected" != "$actual" ]; then
        printf 'ASSERT FAILED: %s\n  expected: %q\n  actual  : %q\n' \
            "$msg" "$expected" "$actual" >&2
        exit 1
    fi
}

assert_ok() {
    local msg=$1
    shift
    if ! "$@"; then
        qsua_fail "$msg"
    fi
}

assert_fail() {
    local msg=$1
    shift
    if "$@"; then
        qsua_fail "expected failure but command succeeded: $msg"
    fi
}

assert_file_exists() {
    local path=$1
    if [ ! -e "$path" ] && [ ! -L "$path" ]; then
        qsua_fail "expected file/symlink to exist: $path"
    fi
}

assert_file_missing() {
    local path=$1
    if [ -e "$path" ] || [ -L "$path" ]; then
        qsua_fail "expected path to be absent: $path"
    fi
}

assert_contains() {
    local file=$1 needle=$2
    if ! grep -Fq -- "$needle" "$file"; then
        printf 'ASSERT FAILED: expected %s to contain: %s\n' "$file" "$needle" >&2
        exit 1
    fi
}

assert_not_contains() {
    local file=$1 needle=$2
    if grep -Fq -- "$needle" "$file"; then
        printf 'ASSERT FAILED: expected %s NOT to contain: %s\n' "$file" "$needle" >&2
        exit 1
    fi
}

assert_dir_empty() {
    local dir=$1 count
    count=$(find "$dir" -mindepth 1 -print | wc -l | tr -d '[:space:]')
    assert_eq "0" "$count" "expected directory to be empty: $dir"
}

qsua_test_sandbox() {
    TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/quickshellua-test.XXXXXX")
    export TMP_ROOT
    export TMPDIR="$TMP_ROOT/tmp"
    export HOME="$TMP_ROOT/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_STATE_HOME="$HOME/.local/state"
    export XDG_CACHE_HOME="$HOME/.cache"
    mkdir -p -- "$TMPDIR" "$HOME"
    unset OS_RELEASE_FILE QSUA_VERSION QS_OS_RELEASE_ETC QS_OS_RELEASE_LIB \
        MOCK_RELEASE_DIR MOCK_CURL_LOG
    # Ignore any locally built $REPO_ROOT/bin/qsua in a live unified checkout unless
    # a test explicitly enables bundled-binary mode (e.g. test_bundled_system_tree.sh).
    export QSUA_IGNORE_BUNDLED_BIN=1
    trap 'rm -rf -- "${TMP_ROOT:-}"' EXIT
}

qsua_make_tools_bin() {
    local dest=$1
    shift
    local -a omit=("$@")
    local cmd src skip o
    mkdir -p -- "$dest"
    for cmd in "${QS_TOOL_COMMANDS[@]}"; do
        skip=0
        if [ "${#omit[@]}" -gt 0 ]; then
            for o in "${omit[@]}"; do
                if [ "$o" = "$cmd" ]; then
                    skip=1
                    break
                fi
            done
        fi
        [ "$skip" -eq 0 ] || continue
        src=$(command -v "$cmd" 2>/dev/null || true)
        if [ -z "$src" ]; then
            printf 'Missing host tool required by tests: %s\n' "$cmd" >&2
            exit 1
        fi
        ln -s -- "$src" "$dest/$cmd"
    done
}

qsua_init_fake_tools() {
    local dest=$1
    mkdir -p -- "$dest"

    cat > "$dest/brightnessctl" <<'EOF'
#!/bin/sh
exit 0
EOF

    cat > "$dest/sudo" <<'EOF'
#!/bin/sh
printf 'sudo must never be invoked by sandboxed installer tests\n' >&2
exit 99
EOF

    cat > "$dest/systemctl" <<'EOF'
#!/bin/sh
exit 1
EOF

    cat > "$dest/pgrep" <<'EOF'
#!/bin/sh
exit 1
EOF

    cat > "$dest/pkill" <<'EOF'
#!/bin/sh
exit 0
EOF

    cat > "$dest/hyprctl" <<'EOF'
#!/bin/sh
exit 0
EOF

    cat > "$dest/quickshell" <<'EOF'
#!/bin/sh
printf 'quickshell 0.3.2\n'
exit 0
EOF

    cat > "$dest/getconf" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "GNU_LIBC_VERSION" ]; then
    printf 'glibc 2.39\n'
    exit 0
fi
exit 1
EOF

    cat > "$dest/uname" <<'EOF'
#!/bin/sh
case "${1:-}" in
    -m) printf '%s\n' "${MOCK_UNAME_M:-x86_64}" ;;
    *) printf 'Linux\n' ;;
esac
EOF

    cat > "$dest/curl" <<'EOF'
#!/bin/sh
printf 'curl is not configured for this test\n' >&2
exit 22
EOF

    chmod 755 -- \
        "$dest/brightnessctl" "$dest/sudo" "$dest/systemctl" \
        "$dest/pgrep" "$dest/pkill" "$dest/hyprctl" "$dest/quickshell" \
        "$dest/getconf" "$dest/uname" "$dest/curl"
}

qsua_write_mock_qsua() {
    local path=$1
    cat > "$path" <<EOF
#!/bin/sh
case "\${1:-}" in
    --version) printf 'qsua %s\n' "$REPO_VERSION" ;;
    doctor) printf '{"checks":[]}\n' ;;
esac
exit 0
EOF
    chmod 755 -- "$path"
}

qsua_write_mock_release() {
    local dir=$1
    mkdir -p -- "$dir"
    qsua_write_mock_qsua "$dir/qsua-linux-x86_64"
    qsua_write_mock_qsua "$dir/qsua-linux-aarch64"
    local sha size sha_arm size_arm
    sha=$(sha256sum -- "$dir/qsua-linux-x86_64" | awk '{print $1}')
    size=$(stat -c '%s' "$dir/qsua-linux-x86_64")
    sha_arm=$(sha256sum -- "$dir/qsua-linux-aarch64" | awk '{print $1}')
    size_arm=$(stat -c '%s' "$dir/qsua-linux-aarch64")
    cat > "$dir/manifest.json" <<EOF
{
  "schema": 1,
  "name": "QuickShellUA",
  "version": "$REPO_VERSION",
  "assets": {
    "x86_64-linux-gnu": {
      "file": "qsua-linux-x86_64",
      "sha256": "$sha",
      "size": $size,
      "glibc_min": "2.31",
      "qsua_version": "$REPO_VERSION"
    },
    "aarch64-linux-gnu": {
      "file": "qsua-linux-aarch64",
      "sha256": "$sha_arm",
      "size": $size_arm,
      "glibc_min": "2.31",
      "qsua_version": "$REPO_VERSION"
    }
  }
}
EOF
    {
        printf '%s  qsua-linux-x86_64\n' "$sha"
        printf '%s  qsua-linux-aarch64\n' "$sha_arm"
    } > "$dir/SHA256SUMS.txt"
}

qsua_write_mock_curl() {
    local path=$1
    cat > "$path" <<'EOF'
#!/bin/sh
out=""
url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o)
            out=$2
            shift 2
            ;;
        --connect-timeout|--max-time|--retry|--speed-limit|--speed-time)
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
[ -n "$out" ] || exit 2
case "$url" in
    */manifest.json) src="${MOCK_RELEASE_DIR:?}/manifest.json" ;;
    */SHA256SUMS.txt) src="${MOCK_RELEASE_DIR:?}/SHA256SUMS.txt" ;;
    */qsua-linux-x86_64) src="${MOCK_RELEASE_DIR:?}/qsua-linux-x86_64" ;;
    */qsua-linux-aarch64) src="${MOCK_RELEASE_DIR:?}/qsua-linux-aarch64" ;;
    *) exit 22 ;;
esac
[ -f "$src" ] || exit 22
cp -- "$src" "$out"
EOF
    chmod 755 -- "$path"
}

qsua_setup_install_fixture() {
    local tool_path=""
    qsua_make_tools_bin "$TMP_ROOT/tools"
    qsua_make_tools_bin "$TMP_ROOT/tools-nopy" python3
    qsua_init_fake_tools "$TMP_ROOT/fake"
    qsua_write_mock_release "$TMP_ROOT/release" "$REPO_VERSION"
    qsua_write_mock_curl "$TMP_ROOT/fake/curl"
    tool_path=$(command -v luac 2>/dev/null || true)
    if [ -n "$tool_path" ]; then
        ln -s -- "$tool_path" "$TMP_ROOT/tools/luac"
    fi
    export PATH="$TMP_ROOT/fake:$TMP_ROOT/tools"
    export MOCK_RELEASE_DIR="$TMP_ROOT/release"
    export OS_RELEASE_FILE="$TMP_ROOT/os-arch"
    cat > "$OS_RELEASE_FILE" <<'EOF'
NAME="Arch Linux"
PRETTY_NAME="Arch Linux"
ID=arch
ID_LIKE=arch
VERSION_ID="rolling"
EOF
}

qsua_run_install() {
    local log=$1
    shift
    bash "$INSTALL_SH" --no-deps --yes --no-launch "$@" >"$log" 2>&1
}
