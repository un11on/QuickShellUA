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
HYPR_LUA="$HYPR_DIR/hyprland.lua"
mkdir -p "$HYPR_DIR"
cat > "$HYPR_LUA" <<'EOF'
-- clean lua hyprland config
hl.bind("SUPER + Q", hl.dsp.exec_cmd("kitty"))
EOF
cp "$HYPR_LUA" "$TMP_ROOT/hyprland.lua.orig"

qsua_run_install "$TMP_ROOT/install.log"

assert_file_exists "$HYPR_LUA.qsua-ws.bak"
assert_ok "lua workspace backup matches original" \
    cmp -s "$TMP_ROOT/hyprland.lua.orig" "$HYPR_LUA.qsua-ws.bak"
assert_eq "1" "$(grep -Fc -- '-- >>> QuickShellUA workspace binds >>>' "$HYPR_LUA")" \
    "lua workspace start marker count"
assert_eq "1" "$(grep -Fc -- '-- <<< QuickShellUA workspace binds <<<' "$HYPR_LUA")" \
    "lua workspace end marker count"
assert_contains "$HYPR_LUA" 'for i = 1, 9 do'
assert_contains "$HYPR_LUA" 'hl.bind("SUPER + " .. i, hl.dsp.focus({ workspace = i }))'
assert_contains "$HYPR_LUA" 'hl.bind("SUPER + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))'
assert_contains "$HYPR_LUA" 'hl.bind("SUPER + 0", hl.dsp.focus({ workspace = 10 }))'
assert_contains "$HYPR_LUA" 'hl.bind("SUPER + SHIFT + 0", hl.dsp.window.move({ workspace = 10 }))'
if command -v luac >/dev/null 2>&1; then
    assert_ok "patched hyprland.lua passes luac -p" luac -p "$HYPR_LUA"
fi

assert_contains "$TMP_ROOT/install.log" "Added Super+1..9/0 workspace binds to $HYPR_LUA"
assert_contains "$TMP_ROOT/install.log" "$HYPR_LUA.qsua-ws.bak"

printf 'workspace_binds_lua: PASS\n'
