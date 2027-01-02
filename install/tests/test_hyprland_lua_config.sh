#!/usr/bin/env bash
# Regression test for Hyprland Lua config generation (`hyprland.lua` + `quickshellua.lua`):
# verifies that all `hl.config` calls pass a Lua table (never string args that trigger
# Hyprland's "hl.config: argument must be a table" error), stale broken lines are cleaned
# on reinstall, `luac -p` validates syntax, and executing the module under a strict mock
# `hl` runtime succeeds with zero errors.
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

HOST_LUA=$(command -v lua 2>/dev/null || true)

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

if [ -n "$HOST_LUA" ] && [ ! -x "$TMP_ROOT/tools/lua" ]; then
    ln -s -- "$HOST_LUA" "$TMP_ROOT/tools/lua"
fi

HYPR_DIR="$XDG_CONFIG_HOME/hypr"
HYPR_LUA="$HYPR_DIR/hyprland.lua"
QSUA_LUA="$HYPR_DIR/quickshellua.lua"
mkdir -p "$HYPR_DIR"

# Pre-seed a broken legacy quickshellua.lua and broken string-arg hl.config lines in hyprland.lua.
cat > "$QSUA_LUA" <<'EOF'
if hl.config then
    pcall(hl.config, "misc:disable_hyprland_logo", true)
    pcall(hl.config, "misc:force_default_wallpaper", 0)
end
EOF

cat > "$HYPR_LUA" <<'EOF'
-- Existing valid user config
hl.config({
    input = {
        kb_layout = "us,ua",
    },
})
-- Stale broken calls from an older install attempt
pcall(hl.config, "misc:disable_hyprland_logo", true)
hl.config("misc:force_default_wallpaper", 0)
hl.bind("SUPER + Q", hl.dsp.exec_cmd("kitty"))
EOF

# Run install twice to verify both cleanup and idempotency.
qsua_run_install "$TMP_ROOT/lua-install-1.log"
qsua_run_install "$TMP_ROOT/lua-install-2.log"

assert_file_exists "$QSUA_LUA"
assert_contains "$HYPR_LUA" 'pcall(require, "quickshellua")'
assert_contains "$HYPR_LUA" 'kb_layout = "us,ua"'

# Verify no non-table hl.config(...) calls remain in either file.
assert_eq "0" "$(grep -Ec '(pcall\s*\(\s*hl\.config\s*,\s*|hl\.config\s*\(\s*)["'\'']' "$QSUA_LUA")" \
    "quickshellua.lua must not pass string arguments to hl.config"
assert_eq "0" "$(grep -Ec '(pcall\s*\(\s*hl\.config\s*,\s*|hl\.config\s*\(\s*)["'\'']' "$HYPR_LUA")" \
    "hyprland.lua must not retain broken string arguments to hl.config"

assert_contains "$QSUA_LUA" "disable_hyprland_logo = true"
assert_contains "$QSUA_LUA" "force_default_wallpaper = 0"

# Validate Lua bytecode syntax when luac is installed.
if command -v luac >/dev/null 2>&1; then
    assert_ok "quickshellua.lua passes luac -p" luac -p "$QSUA_LUA"
    assert_ok "hyprland.lua passes luac -p" luac -p "$HYPR_LUA"
fi

# Execute quickshellua.lua under a strict mock Hyprland Lua runtime if lua is available.
if command -v lua >/dev/null 2>&1; then
    cat > "$TMP_ROOT/run_mock_hypr.lua" <<'EOF'
local config_calls = 0
local saw_logo = false
local saw_wall = false

hl = {
    config = function(tbl)
        if type(tbl) ~= "table" then
            error("hl.config: argument must be a table")
        end
        config_calls = config_calls + 1
        if tbl.misc then
            if tbl.misc.disable_hyprland_logo == true then
                saw_logo = true
            end
            if tbl.misc.force_default_wallpaper == 0 then
                saw_wall = true
            end
        end
    end,
    bind = function() end,
    unbind = function() end,
    on = function() end,
    exec_cmd = function() end,
    layer_rule = function()
        return { set_enabled = function() end }
    end,
    dsp = {
        exec_cmd = function(c) return c end,
        global = function(g) return g end,
        focus = function(t) return t end,
        window = { move = function(t) return t end },
    },
}

-- Wrap pcall so any error inside hl.config still fails the test immediately.
local orig_pcall = pcall
pcall = function(fn, ...)
    if fn == hl.config then
        fn(...)
        return true
    end
    return orig_pcall(fn, ...)
end

dofile(arg[1])
assert(config_calls >= 1, "expected at least one hl.config table call")
assert(saw_logo, "expected misc.disable_hyprland_logo = true")
assert(saw_wall, "expected misc.force_default_wallpaper = 0")
EOF
    assert_ok "quickshellua.lua executes cleanly with strict table-only hl.config" \
        lua "$TMP_ROOT/run_mock_hypr.lua" "$QSUA_LUA"
fi

printf 'hyprland_lua_config: PASS\n'
