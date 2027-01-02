#!/usr/bin/env bash
# Sandboxed tests for:
#   1) Custom `--target` path containing spaces and `&` (across Hyprland Lua,
#      Hyprland conf, Sway, and Niri without sed crashes or word-splitting).
#   2) Prebuilt `bin/qsua` fallback when `v${APP_VERSION}` returns HTTP 404
#      (unreleased `main` VERSION bump) -> `releases/latest/download/manifest.json`
#      with full fail-closed SHA-256 verification.
#   3) Explicit warning (not silent skip) when running non-interactively
#      without `--yes` and without a controlling `/dev/tty`.
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

# ---------------------------------------------------------------------------
# 1) Custom --target containing spaces and '&' with hyprland.lua + sway + niri
# ---------------------------------------------------------------------------
SPACED_CASE="$TMP_ROOT/spaced-case"
SPACED_TARGET="$SPACED_CASE/My Custom & Obriy Shell"
mkdir -p "$SPACED_CASE/home/.config/hypr" \
         "$SPACED_CASE/home/.config/sway" \
         "$SPACED_CASE/home/.config/niri" \
         "$SPACED_CASE/tmp"

cat > "$SPACED_CASE/home/.config/hypr/hyprland.lua" <<'EOF'
hl.bind("SUPER + Q", hl.dsp.exec_cmd("kitty"))
EOF
printf 'bindsym Mod4+Return exec foot\n' > "$SPACED_CASE/home/.config/sway/config"
printf 'binds {\n    Mod+T { spawn "foot"; }\n}\n' > "$SPACED_CASE/home/.config/niri/config.kdl"

env HOME="$SPACED_CASE/home" \
    XDG_CONFIG_HOME="$SPACED_CASE/home/.config" \
    XDG_DATA_HOME="$SPACED_CASE/home/.local/share" \
    XDG_STATE_HOME="$SPACED_CASE/home/.local/state" \
    XDG_CACHE_HOME="$SPACED_CASE/home/.cache" \
    TMPDIR="$SPACED_CASE/tmp" \
    XDG_CURRENT_DESKTOP=Hyprland \
    PATH="$PATH" \
    MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
    OS_RELEASE_FILE="$OS_RELEASE_FILE" \
    bash "$INSTALL_SH" --target "$SPACED_TARGET" --no-deps --yes --no-launch \
    >"$TMP_ROOT/spaced.log" 2>&1

assert_file_exists "$SPACED_TARGET/shell.qml"
assert_file_exists "$SPACED_TARGET/bin/qsua"
assert_file_exists "$SPACED_CASE/home/.config/hypr/quickshellua.lua"
assert_contains "$SPACED_CASE/home/.config/hypr/quickshellua.lua" \
    "local shell_path = \"$SPACED_TARGET/shell.qml\""
assert_contains "$SPACED_CASE/home/.config/hypr/quickshellua.lua" \
    "local plugins_path = \"$SPACED_TARGET/plugins\""
if command -v luac >/dev/null 2>&1; then
    assert_ok "quickshellua.lua with spaced & target passes luac -p" \
        luac -p "$SPACED_CASE/home/.config/hypr/quickshellua.lua"
fi
assert_contains "$SPACED_CASE/home/.config/sway/config.d/90-obriy.conf" \
    "set \$obriy_ipc quickshell ipc -p \"$SPACED_TARGET/shell.qml\" call"
assert_contains "$SPACED_CASE/home/.config/niri/config.kdl" \
    "\"$SPACED_TARGET/shell.qml\""

# ---------------------------------------------------------------------------
# 2) 404 on v${APP_VERSION} -> fallback to releases/latest/download/manifest.json
# ---------------------------------------------------------------------------
export MOCK_CURL_LOG="$TMP_ROOT/fallback-curl.log"
: > "$MOCK_CURL_LOG"

cat > "$TMP_ROOT/fake/curl" <<'EOF'
#!/bin/sh
out=""
url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out=$2; shift 2 ;;
        --connect-timeout|--max-time|--retry|--speed-limit|--speed-time) shift 2 ;;
        -*) shift ;;
        *) url=$1; shift ;;
    esac
done
if [ -n "${MOCK_CURL_LOG:-}" ]; then
    printf '%s\n' "$url" >> "$MOCK_CURL_LOG"
fi
[ -n "$out" ] || exit 2
case "$url" in
    */releases/download/v*)
        # Simulate VERSION bumped on main ahead of published GitHub Release (HTTP 404)
        exit 22
        ;;
    */releases/latest/download/manifest.json)
        cp -- "${MOCK_RELEASE_DIR:?}/manifest.json" "$out"
        exit 0
        ;;
    */releases/latest/download/qsua-linux-x86_64)
        cp -- "${MOCK_RELEASE_DIR:?}/qsua-linux-x86_64" "$out"
        exit 0
        ;;
    */releases/latest/download/qsua-linux-aarch64)
        cp -- "${MOCK_RELEASE_DIR:?}/qsua-linux-aarch64" "$out"
        exit 0
        ;;
    *)
        exit 22
        ;;
esac
EOF
chmod 755 "$TMP_ROOT/fake/curl"

FB_CASE="$TMP_ROOT/fallback-case"
mkdir -p "$FB_CASE/home/.config/hypr" "$FB_CASE/tmp"
printf 'bind = SUPER, Q, exec, kitty\n' > "$FB_CASE/home/.config/hypr/hyprland.conf"

env HOME="$FB_CASE/home" \
    XDG_CONFIG_HOME="$FB_CASE/home/.config" \
    XDG_DATA_HOME="$FB_CASE/home/.local/share" \
    XDG_STATE_HOME="$FB_CASE/home/.local/state" \
    XDG_CACHE_HOME="$FB_CASE/home/.cache" \
    TMPDIR="$FB_CASE/tmp" \
    XDG_CURRENT_DESKTOP=Hyprland \
    PATH="$PATH" \
    MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
    OS_RELEASE_FILE="$OS_RELEASE_FILE" \
    bash "$INSTALL_SH" --no-deps --yes --no-launch >"$TMP_ROOT/fallback.log" 2>&1

assert_file_exists "$FB_CASE/home/.config/quickshell/bin/qsua"
assert_contains "$FB_CASE/home/.local/state/quickshellua/state" "qsua_mode=release"
assert_contains "$MOCK_CURL_LOG" "/releases/download/v${REPO_VERSION}/manifest.json"
assert_contains "$MOCK_CURL_LOG" "/releases/latest/download/manifest.json"
assert_contains "$TMP_ROOT/fallback.log" "trying latest published GitHub release"

# ---------------------------------------------------------------------------
# 3) Non-interactive run without TTY and without --yes emits explicit warning
# ---------------------------------------------------------------------------
if command -v python3 >/dev/null 2>&1; then
    NOTTY_CASE="$TMP_ROOT/notty-case"
    mkdir -p "$NOTTY_CASE/home/.config/hypr" "$NOTTY_CASE/tmp"
    printf 'bind = SUPER, Q, exec, kitty\n' > "$NOTTY_CASE/home/.config/hypr/hyprland.conf"

    python3 - "$INSTALL_SH" "$NOTTY_CASE" "$TMP_ROOT/notty.log" <<'PYEOF'
import os, subprocess, sys
install_sh, root, log_path = sys.argv[1], sys.argv[2], sys.argv[3]
env = os.environ.copy()
env.update({
    "HOME": root + "/home",
    "XDG_CONFIG_HOME": root + "/home/.config",
    "XDG_DATA_HOME": root + "/home/.local/share",
    "XDG_STATE_HOME": root + "/home/.local/state",
    "XDG_CACHE_HOME": root + "/home/.cache",
    "TMPDIR": root + "/tmp",
    "XDG_CURRENT_DESKTOP": "Hyprland",
})
with open(log_path, "wb") as lf:
    subprocess.run(
        ["bash", install_sh, "--no-deps", "--no-native"],
        stdin=subprocess.DEVNULL,
        stdout=lf,
        stderr=subprocess.STDOUT,
        env=env,
        start_new_session=True,
        check=True,
    )
PYEOF
    assert_contains "$TMP_ROOT/notty.log" "Non-interactive session without TTY (and --yes not passed)"
fi

printf 'target_spaces_and_qsua_fallback: PASS\n'
