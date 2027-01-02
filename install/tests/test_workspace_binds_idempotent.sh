#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

# --- Clean hyprland.conf patched twice: single source line at very end -----
HYPR_DIR="$XDG_CONFIG_HOME/hypr"
HYPR_CONF="$HYPR_DIR/hyprland.conf"
mkdir -p "$HYPR_DIR"
cat > "$HYPR_CONF" <<'EOF'
# clean conf for idempotence
bind = SUPER, Q, exec, kitty
EOF
cp "$HYPR_CONF" "$TMP_ROOT/hyprland.conf.orig"

qsua_run_install "$TMP_ROOT/conf-first.log"
FIRST_SHA=$(sha256sum -- "$HYPR_CONF" | awk '{print $1}')
qsua_run_install "$TMP_ROOT/conf-second.log"
SECOND_SHA=$(sha256sum -- "$HYPR_CONF" | awk '{print $1}')

assert_eq "$FIRST_SHA" "$SECOND_SHA" "hyprland.conf identical across reruns"
assert_eq "1" "$(grep -Ec '^\s*source\s*=\s*.*obriy-binds\.conf' "$HYPR_CONF")" \
    "conf source line stays unique"
assert_ok "conf backup preserved across rerun" \
    cmp -s "$TMP_ROOT/hyprland.conf.orig" "$HYPR_CONF.obriy.bak"

# --- Clean hyprland.lua patched twice in an isolated XDG home -------------
LUA_CASE="$TMP_ROOT/lua-idempotent"
mkdir -p "$LUA_CASE/home" "$LUA_CASE/config/hypr" "$LUA_CASE/tmp"
LUA_CONF="$LUA_CASE/config/hypr/hyprland.lua"
cat > "$LUA_CONF" <<'EOF'
-- clean lua for idempotence
hl.bind("SUPER + Q", hl.dsp.exec_cmd("kitty"))
EOF
cp "$LUA_CONF" "$TMP_ROOT/hyprland.lua.orig"

run_lua_install() {
    local log=$1
    env HOME="$LUA_CASE/home" \
        XDG_CONFIG_HOME="$LUA_CASE/config" \
        XDG_DATA_HOME="$LUA_CASE/home/.local/share" \
        XDG_STATE_HOME="$LUA_CASE/home/.local/state" \
        XDG_CACHE_HOME="$LUA_CASE/home/.cache" \
        TMPDIR="$LUA_CASE/tmp" \
        XDG_CURRENT_DESKTOP=Hyprland \
        PATH="$PATH" \
        MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
        OS_RELEASE_FILE="$OS_RELEASE_FILE" \
        bash "$INSTALL_SH" --no-deps --yes --no-launch >"$log" 2>&1
}

run_lua_install "$TMP_ROOT/lua-first.log"
run_lua_install "$TMP_ROOT/lua-second.log"

assert_eq "1" "$(grep -Fc -- '-- >>> QuickShellUA workspace binds >>>' "$LUA_CONF")" \
    "lua workspace start marker stays unique"
assert_eq "1" "$(grep -Fc -- '-- <<< QuickShellUA workspace binds <<<' "$LUA_CONF")" \
    "lua workspace end marker stays unique"
assert_ok "lua workspace backup preserved across rerun" \
    cmp -s "$TMP_ROOT/hyprland.lua.orig" "$LUA_CONF.qsua-ws.bak"

printf 'workspace_binds_idempotent: PASS\n'
