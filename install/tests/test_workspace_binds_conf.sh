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
OBRIY_CONF="$HYPR_DIR/obriy-binds.conf"
mkdir -p "$HYPR_DIR"
cat > "$HYPR_CONF" <<'EOF'
# clean hyprland config
bind = SUPER, Q, exec, kitty
EOF
cp "$HYPR_CONF" "$TMP_ROOT/hyprland.conf.orig"

qsua_run_install "$TMP_ROOT/install.log"

assert_file_exists "$OBRIY_CONF"
assert_file_exists "$HYPR_CONF.obriy.bak"
assert_ok "conf backup matches original" \
    cmp -s "$TMP_ROOT/hyprland.conf.orig" "$HYPR_CONF.obriy.bak"

# Drop-in source line must appear exactly once and be the very last non-empty line
assert_eq "1" "$(grep -Ec '^\s*source\s*=\s*.*obriy-binds\.conf' "$HYPR_CONF")" \
    "single source line for obriy-binds.conf"
LAST_LINE=$(awk 'NF{line=$0} END{print line}' "$HYPR_CONF")
case "$LAST_LINE" in
    *"obriy-binds.conf") ;;
    *) fail "expected last non-empty line to source obriy-binds.conf, got: $LAST_LINE" ;;
esac

# Wallpaper hygiene (prevent Hyprland's built-in blue logo/wallpaper)
assert_contains "$OBRIY_CONF" "disable_hyprland_logo = true"
assert_contains "$OBRIY_CONF" "force_default_wallpaper = 0"

# Core Obriy unbind + bind pairs (including explicit unbind of SUPER, V)
for key in C V D A S Z X L Escape F1; do
    assert_contains "$OBRIY_CONF" "unbind = SUPER, $key"
done
assert_contains "$OBRIY_CONF" "bind = SUPER, C,      exec, \$obriy_ipc clipboard toggle"
assert_contains "$OBRIY_CONF" "bind = SUPER, D,      exec, \$obriy_ipc palette toggle"
assert_contains "$OBRIY_CONF" "bind = SUPER, A,      exec, \$obriy_ipc wallpaper toggle"
assert_contains "$OBRIY_CONF" "bind = SUPER, S,      exec, \$obriy_ipc sidebar toggle"
assert_contains "$OBRIY_CONF" "bind = SUPER, Z,      exec, \$obriy_ipc dashboard toggle"
assert_contains "$OBRIY_CONF" "bind = SUPER, X,      exec, \$obriy_ipc desktopicons toggle"
assert_eq "0" "$(grep -Ec '^\s*bind[a-z]*\s*=\s*SUPER,\s*V\b' "$OBRIY_CONF")" \
    "no bind on SUPER, V"

# Workspace unbind (both 1..0 and code:10..19) + bind via physical codes code:10..19
for i in 1 2 3 4 5 6 7 8 9; do
    code=$((9 + i))
    assert_contains "$OBRIY_CONF" "unbind = SUPER, $i"
    assert_contains "$OBRIY_CONF" "unbind = SUPER, code:$code"
    assert_contains "$OBRIY_CONF" "bind = SUPER, code:$code, workspace, $i"
    assert_contains "$OBRIY_CONF" "unbind = SUPER SHIFT, $i"
    assert_contains "$OBRIY_CONF" "unbind = SUPER SHIFT, code:$code"
    assert_contains "$OBRIY_CONF" "bind = SUPER SHIFT, code:$code, movetoworkspace, $i"
done
assert_contains "$OBRIY_CONF" "unbind = SUPER, 0"
assert_contains "$OBRIY_CONF" "unbind = SUPER, code:19"
assert_contains "$OBRIY_CONF" "bind = SUPER, code:19, workspace, 10"
assert_contains "$OBRIY_CONF" "unbind = SUPER SHIFT, 0"
assert_contains "$OBRIY_CONF" "unbind = SUPER SHIFT, code:19"
assert_contains "$OBRIY_CONF" "bind = SUPER SHIFT, code:19, movetoworkspace, 10"
assert_contains "$OBRIY_CONF" "unbind = SUPER, Tab"
assert_contains "$OBRIY_CONF" "bind = SUPER, Tab,       workspace, e+1"
assert_contains "$OBRIY_CONF" "unbind = SUPER SHIFT, Tab"
assert_contains "$OBRIY_CONF" "bind = SUPER SHIFT, Tab, workspace, e-1"
assert_contains "$OBRIY_CONF" "unbind = ALT, Tab"
assert_contains "$OBRIY_CONF" "bind = ALT, Tab,         workspace, e+1"
assert_contains "$OBRIY_CONF" "unbind = ALT SHIFT, Tab"
assert_contains "$OBRIY_CONF" "bind = ALT SHIFT, Tab,   workspace, e-1"

# --- --skip-hypr-binds omits workspace binds from obriy-binds.conf ---------
SKIP_CASE="$TMP_ROOT/skip-binds"
mkdir -p "$SKIP_CASE/home" "$SKIP_CASE/config/hypr" "$SKIP_CASE/tmp"
SKIP_CONF="$SKIP_CASE/config/hypr/hyprland.conf"
SKIP_OBRIY="$SKIP_CASE/config/hypr/obriy-binds.conf"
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
assert_file_exists "$SKIP_OBRIY"
assert_not_contains "$SKIP_OBRIY" "bind = SUPER, code:10, workspace, 1"
assert_not_contains "$SKIP_CONF" "QuickShellUA workspace binds"

printf 'workspace_binds_conf: PASS\n'
