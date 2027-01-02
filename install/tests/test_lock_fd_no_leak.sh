#!/usr/bin/env bash
# Regression test for install.lock FD leakage into background-launched shell:
# verifies that when install.sh launches quickshell in the background, the
# long-lived child process does NOT inherit install.lock, so an immediate
# re-lock / re-install succeeds without waiting 30s, and that an active lock
# holder reports a diagnostic fuser -v hint on timeout.
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

HOST_NOHUP=$(command -v nohup 2>/dev/null || true)

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

# Ensure nohup is available in the minimal sandbox PATH for obriy-launch.sh --detach.
if [ ! -x "$TMP_ROOT/tools/nohup" ] && [ -n "$HOST_NOHUP" ]; then
    ln -s -- "$HOST_NOHUP" "$TMP_ROOT/tools/nohup"
fi

# Track spawned background helper PIDs and always clean them up on exit.
BG_PIDS=()
cleanup_bg_procs() {
    local p=""
    for p in "${BG_PIDS[@]}"; do
        [ -z "$p" ] || kill "$p" 2>/dev/null || true
    done
    BG_PIDS=()
    if [ -n "${MOCK_QS_PID_FILE:-}" ] && [ -f "$MOCK_QS_PID_FILE" ]; then
        p=$(cat "$MOCK_QS_PID_FILE" 2>/dev/null || true)
        [ -z "$p" ] || kill "$p" 2>/dev/null || true
        rm -f -- "$MOCK_QS_PID_FILE"
    fi
}
# shellcheck disable=SC2317 # invoked via trap on EXIT/INT/TERM
cleanup_all() {
    cleanup_bg_procs
    rm -rf -- "${TMP_ROOT:-}"
}
trap cleanup_all EXIT INT TERM

export MOCK_QS_PID_FILE="$TMP_ROOT/mock-qs.pid"
export MOCK_RT_DIR="$TMP_ROOT/runtime"
mkdir -p "$MOCK_RT_DIR"

# Fake quickshell: responds to --version, and when launched with -p stays alive
# in the background without closing inherited FDs (reproducing real quickshell).
cat > "$TMP_ROOT/fake/quickshell" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then
    printf 'quickshell 0.3.2\n'
    exit 0
fi
printf '%s\n' "$$" > "${MOCK_QS_PID_FILE:?}"
sleep 60
EOF
chmod 755 "$TMP_ROOT/fake/quickshell"

# Fake pgrep: reports fake quickshell as alive when queried for shell.qml.
cat > "$TMP_ROOT/fake/pgrep" <<'EOF'
#!/bin/sh
case "$*" in
    *shell.qml*)
        if [ -n "${MOCK_QS_PID_FILE:-}" ] && [ -f "$MOCK_QS_PID_FILE" ]; then
            pid=$(cat "$MOCK_QS_PID_FILE" 2>/dev/null || true)
            if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
                printf '%s\n' "$pid"
                exit 0
            fi
        fi
        exit 1
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod 755 "$TMP_ROOT/fake/pgrep"

# Create a minimal Hyprland config so install.sh executes its full flow.
HYPR_DIR="$XDG_CONFIG_HOME/hypr"
mkdir -p "$HYPR_DIR"
printf 'bind = SUPER, Q, exec, kitty\n' > "$HYPR_DIR/hyprland.conf"

# 1) Run install.sh WITH live launch enabled (no --no-launch).
env HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    XDG_DATA_HOME="$XDG_DATA_HOME" \
    XDG_STATE_HOME="$XDG_STATE_HOME" \
    XDG_CACHE_HOME="$XDG_CACHE_HOME" \
    XDG_RUNTIME_DIR="$MOCK_RT_DIR" \
    WAYLAND_DISPLAY="wayland-test" \
    OBRIY_WAYLAND_WAIT_STEPS="1" \
    OBRIY_QUICKSHELL_BIN="$TMP_ROOT/fake/quickshell" \
    TMPDIR="$TMPDIR" \
    XDG_CURRENT_DESKTOP=Hyprland \
    PATH="$PATH" \
    MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
    OS_RELEASE_FILE="$OS_RELEASE_FILE" \
    bash "$INSTALL_SH" --no-deps --no-native --yes >"$TMP_ROOT/first-install.log" 2>&1

assert_file_exists "$MOCK_QS_PID_FILE"
QS_PID=$(cat "$MOCK_QS_PID_FILE")
assert_ok "background fake quickshell is still alive after install.sh returns" \
    kill -0 "$QS_PID"

LOCK_FILE="$XDG_STATE_HOME/quickshellua/install.lock"
assert_file_exists "$LOCK_FILE"

# 2) Verify install.lock is NOT held by the lingering background quickshell.
if command -v flock >/dev/null 2>&1; then
    assert_ok "install.lock can be re-locked immediately while background shell runs" \
        flock -n "$LOCK_FILE" sh -c ':'
fi

# 3) On Linux /proc, verify none of the child's open FDs point to install.lock.
if [ -d "/proc/$QS_PID/fd" ]; then
    leaked_fd=""
    for fd_link in "/proc/$QS_PID/fd"/*; do
        target_fd=$(readlink -- "$fd_link" 2>/dev/null || true)
        case "$target_fd" in
            *"install.lock"*)
                leaked_fd="$fd_link -> $target_fd"
                break
                ;;
        esac
    done
    assert_eq "" "$leaked_fd" "background shell must not inherit install.lock FD"
fi

# 4) Re-run install.sh immediately while background shell is still alive.
env HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    XDG_DATA_HOME="$XDG_DATA_HOME" \
    XDG_STATE_HOME="$XDG_STATE_HOME" \
    XDG_CACHE_HOME="$XDG_CACHE_HOME" \
    TMPDIR="$TMPDIR" \
    XDG_CURRENT_DESKTOP=Hyprland \
    QSUA_LOCK_WAIT_SECS=2 \
    PATH="$PATH" \
    MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
    OS_RELEASE_FILE="$OS_RELEASE_FILE" \
    bash "$INSTALL_SH" --no-deps --no-native --yes --no-launch \
    >"$TMP_ROOT/second-install.log" 2>&1

cleanup_bg_procs

# 5) Verify timeout error message includes fuser -v hint when lock is truly held.
if command -v flock >/dev/null 2>&1; then
    (
        exec 201>"$LOCK_FILE"
        flock 201
        sleep 10
    ) </dev/null >/dev/null 2>&1 &
    HOLDER_PID=$!
    BG_PIDS+=("$HOLDER_PID")
    sleep 0.3

    if env HOME="$HOME" \
        XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
        XDG_DATA_HOME="$XDG_DATA_HOME" \
        XDG_STATE_HOME="$XDG_STATE_HOME" \
        XDG_CACHE_HOME="$XDG_CACHE_HOME" \
        TMPDIR="$TMPDIR" \
        XDG_CURRENT_DESKTOP=Hyprland \
        QSUA_LOCK_WAIT_SECS=1 \
        PATH="$PATH" \
        MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
        OS_RELEASE_FILE="$OS_RELEASE_FILE" \
        bash "$INSTALL_SH" --no-deps --no-native --yes --no-launch \
        >"$TMP_ROOT/locked.log" 2>&1; then
        qsua_fail "install.sh unexpectedly succeeded while install.lock was held"
    fi
    assert_contains "$TMP_ROOT/locked.log" "Could not acquire lock"
    assert_contains "$TMP_ROOT/locked.log" "fuser -v"

    cleanup_bg_procs
    wait "$HOLDER_PID" 2>/dev/null || true
fi

printf 'lock_fd_no_leak: PASS\n'
