#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

run_case_install() {
    local case_root=$1 log=$2
    env HOME="$case_root/home" \
        XDG_CONFIG_HOME="$case_root/config" \
        XDG_DATA_HOME="$case_root/home/.local/share" \
        XDG_STATE_HOME="$case_root/home/.local/state" \
        XDG_CACHE_HOME="$case_root/home/.cache" \
        TMPDIR="$case_root/tmp" \
        XDG_CURRENT_DESKTOP=Hyprland \
        PATH="$PATH" \
        MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
        OS_RELEASE_FILE="$OS_RELEASE_FILE" \
        bash "$INSTALL_SH" --no-deps --yes --no-launch >"$log" 2>&1
}

# --- Existing user bind in hyprland.conf: untouched, no backup ------------
CONF_CASE="$TMP_ROOT/user-conf"
mkdir -p "$CONF_CASE/home" "$CONF_CASE/config/hypr" "$CONF_CASE/tmp"
CONF_FILE="$CONF_CASE/config/hypr/hyprland.conf"
cat > "$CONF_FILE" <<'EOF'
# user workspace keybinds already present
bind = SUPER, 1, workspace, 1
bind = SUPER, Q, exec, kitty
EOF
# Keep the main config untouched by the separate autostart include step so the
# assertion checks the workspace-bind behavior in isolation.
chmod 444 "$CONF_FILE"
cp "$CONF_FILE" "$TMP_ROOT/user-conf.orig"
run_case_install "$CONF_CASE" "$TMP_ROOT/user-conf.log"
assert_contains "$TMP_ROOT/user-conf.log" "Workspace keybinds already configured — skipping"
assert_ok "existing conf user workspace binds left byte-for-byte untouched" \
    cmp -s "$TMP_ROOT/user-conf.orig" "$CONF_FILE"
assert_file_missing "$CONF_FILE.qsua-ws.bak"

# --- Existing user bind in hyprland.lua: untouched, no backup -------------
LUA_CASE="$TMP_ROOT/user-lua"
mkdir -p "$LUA_CASE/home" "$LUA_CASE/config/hypr" "$LUA_CASE/tmp"
LUA_FILE="$LUA_CASE/config/hypr/hyprland.lua"
cat > "$LUA_FILE" <<'EOF'
-- user workspace keybinds already present
hl.bind("SUPER + 1", hl.dsp.focus({ workspace = 1 }))
hl.bind("SUPER + Q", hl.dsp.exec_cmd("kitty"))
EOF
chmod 444 "$LUA_FILE"
cp "$LUA_FILE" "$TMP_ROOT/user-lua.orig"
run_case_install "$LUA_CASE" "$TMP_ROOT/user-lua.log"
assert_contains "$TMP_ROOT/user-lua.log" "Workspace keybinds already configured — skipping"
assert_ok "existing lua user workspace binds left byte-for-byte untouched" \
    cmp -s "$TMP_ROOT/user-lua.orig" "$LUA_FILE"
assert_file_missing "$LUA_FILE.qsua-ws.bak"

# --- Existing user bind in a sourced conf file: untouched -----------------
INC_CONF_CASE="$TMP_ROOT/user-conf-include"
mkdir -p "$INC_CONF_CASE/home" "$INC_CONF_CASE/config/hypr" "$INC_CONF_CASE/tmp"
INC_CONF_MAIN="$INC_CONF_CASE/config/hypr/hyprland.conf"
INC_CONF_EXTRA="$INC_CONF_CASE/config/hypr/workspaces.conf"
cat > "$INC_CONF_EXTRA" <<'EOF'
bind = SUPER, 1, workspace, 1
EOF
cat > "$INC_CONF_MAIN" <<EOF
source = $INC_CONF_EXTRA
bind = SUPER, Q, exec, kitty
EOF
chmod 444 "$INC_CONF_MAIN" "$INC_CONF_EXTRA"
cp "$INC_CONF_MAIN" "$TMP_ROOT/user-conf-include-main.orig"
cp "$INC_CONF_EXTRA" "$TMP_ROOT/user-conf-include-extra.orig"
run_case_install "$INC_CONF_CASE" "$TMP_ROOT/user-conf-include.log"
assert_contains "$TMP_ROOT/user-conf-include.log" "Workspace keybinds already configured — skipping"
assert_ok "sourced conf user workspace binds left byte-for-byte untouched" \
    cmp -s "$TMP_ROOT/user-conf-include-main.orig" "$INC_CONF_MAIN"
assert_ok "sourced conf include file left byte-for-byte untouched" \
    cmp -s "$TMP_ROOT/user-conf-include-extra.orig" "$INC_CONF_EXTRA"
assert_file_missing "$INC_CONF_MAIN.qsua-ws.bak"

# --- Existing user bind in a dofile() lua file: untouched -----------------
INC_LUA_CASE="$TMP_ROOT/user-lua-include"
mkdir -p "$INC_LUA_CASE/home" "$INC_LUA_CASE/config/hypr" "$INC_LUA_CASE/tmp"
INC_LUA_MAIN="$INC_LUA_CASE/config/hypr/hyprland.lua"
INC_LUA_EXTRA="$INC_LUA_CASE/config/hypr/workspaces.lua"
cat > "$INC_LUA_EXTRA" <<'EOF'
for i = 1, 9 do
    hl.bind("SUPER + " .. i, hl.dsp.focus({ workspace = i }))
end
EOF
cat > "$INC_LUA_MAIN" <<EOF
dofile("$INC_LUA_EXTRA")
hl.bind("SUPER + Q", hl.dsp.exec_cmd("kitty"))
EOF
chmod 444 "$INC_LUA_MAIN" "$INC_LUA_EXTRA"
cp "$INC_LUA_MAIN" "$TMP_ROOT/user-lua-include-main.orig"
cp "$INC_LUA_EXTRA" "$TMP_ROOT/user-lua-include-extra.orig"
run_case_install "$INC_LUA_CASE" "$TMP_ROOT/user-lua-include.log"
assert_contains "$TMP_ROOT/user-lua-include.log" "Workspace keybinds already configured — skipping"
assert_ok "dofile lua user workspace binds left byte-for-byte untouched" \
    cmp -s "$TMP_ROOT/user-lua-include-main.orig" "$INC_LUA_MAIN"
assert_ok "dofile lua include file left byte-for-byte untouched" \
    cmp -s "$TMP_ROOT/user-lua-include-extra.orig" "$INC_LUA_EXTRA"
assert_file_missing "$INC_LUA_MAIN.qsua-ws.bak"

printf 'workspace_binds_preserve: PASS\n'
