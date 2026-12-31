#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

HYPR_DIR="$XDG_CONFIG_HOME/hypr"
HYPR_CONF="$HYPR_DIR/hyprland.conf"
mkdir -p "$HYPR_DIR"
cat > "$HYPR_CONF" <<'EOF'
# clean hyprland config
bind = SUPER, Q, exec, kitty
EOF
cp "$HYPR_CONF" "$TMP_ROOT/hyprland.conf.orig"

qsua_run_install "$TMP_ROOT/install.log"

assert_file_exists "$HYPR_CONF.qsua-ws.bak"
assert_ok "conf workspace backup matches original" \
    cmp -s "$TMP_ROOT/hyprland.conf.orig" "$HYPR_CONF.qsua-ws.bak"
assert_eq "1" "$(grep -Fc '# >>> QuickShellUA workspace binds >>>' "$HYPR_CONF")" \
    "conf workspace start marker count"
assert_eq "1" "$(grep -Fc '# <<< QuickShellUA workspace binds <<<' "$HYPR_CONF")" \
    "conf workspace end marker count"

for key in 1 2 3 4 5 6 7 8 9; do
    assert_contains "$HYPR_CONF" "bind = SUPER, $key, workspace, $key"
    assert_contains "$HYPR_CONF" "bind = SUPER SHIFT, $key, movetoworkspace, $key"
done
assert_contains "$HYPR_CONF" "bind = SUPER, 0, workspace, 10"
assert_contains "$HYPR_CONF" "bind = SUPER SHIFT, 0, movetoworkspace, 10"

assert_contains "$TMP_ROOT/install.log" "Added Super+1..9/0 workspace binds to $HYPR_CONF"
assert_contains "$TMP_ROOT/install.log" "$HYPR_CONF.qsua-ws.bak"

# --- --skip-hypr-binds leaves workspace binds untouched -------------------
SKIP_CASE="$TMP_ROOT/skip-binds"
mkdir -p "$SKIP_CASE/home" "$SKIP_CASE/config/hypr" "$SKIP_CASE/tmp"
SKIP_CONF="$SKIP_CASE/config/hypr/hyprland.conf"
cat > "$SKIP_CONF" <<'EOF'
bind = SUPER, Q, exec, kitty
EOF
env HOME="$SKIP_CASE/home" \
    XDG_CONFIG_HOME="$SKIP_CASE/config" \
    XDG_DATA_HOME="$SKIP_CASE/home/.local/share" \
    XDG_STATE_HOME="$SKIP_CASE/home/.local/state" \
    XDG_CACHE_HOME="$SKIP_CASE/home/.cache" \
    TMPDIR="$SKIP_CASE/tmp" \
    XDG_CURRENT_DESKTOP=Hyprland \
    PATH="$PATH" \
    MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
    OS_RELEASE_FILE="$OS_RELEASE_FILE" \
    bash "$INSTALL_SH" --no-deps --yes --no-launch --skip-hypr-binds \
    >"$TMP_ROOT/skip-binds.log" 2>&1
assert_contains "$TMP_ROOT/skip-binds.log" "Skipping Hyprland workspace keybinds (--skip-hypr-binds)."
assert_not_contains "$SKIP_CONF" "QuickShellUA workspace binds"
assert_file_missing "$SKIP_CONF.qsua-ws.bak"

printf 'workspace_binds_conf: PASS\n'
