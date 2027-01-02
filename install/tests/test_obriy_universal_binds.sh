#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_setup_install_fixture
export XDG_CURRENT_DESKTOP=Hyprland

run_case() {
    local root=$1 log=$2
    env HOME="$root/home" \
        XDG_CONFIG_HOME="$root/home/.config" \
        XDG_DATA_HOME="$root/home/.local/share" \
        XDG_STATE_HOME="$root/home/.local/state" \
        XDG_CACHE_HOME="$root/home/.cache" \
        TMPDIR="$root/tmp" \
        XDG_CURRENT_DESKTOP=Hyprland \
        PATH="$PATH" \
        MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
        OS_RELEASE_FILE="$OS_RELEASE_FILE" \
        bash "$INSTALL_SH" --no-deps --yes --no-launch >"$log" 2>&1
}

assert_universal_result() {
    local hypr_dir=$1
    local main_conf="$hypr_dir/hyprland.conf"
    local obriy_conf="$hypr_dir/obriy-binds.conf"

    assert_file_exists "$obriy_conf"
    assert_eq "1" "$(grep -Ec '^\s*source\s*=\s*.*obriy-binds\.conf' "$main_conf")" \
        "obriy-binds.conf sourced exactly once"
    assert_eq "0" "$(grep -Ec 'quickshellua\.conf' "$main_conf")" \
        "no legacy quickshellua.conf source remains"
    assert_eq "0" "$(grep -Ec 'QuickShellUA workspace binds' "$main_conf")" \
        "no legacy inline workspace bind block remains"

    local last_line=""
    last_line=$(awk 'NF{line=$0} END{print line}' "$main_conf")
    assert_eq "source = ~/.config/hypr/obriy-binds.conf" "$last_line" \
        "source = ~/.config/hypr/obriy-binds.conf is strictly the last line"

    assert_not_contains "$obriy_conf" "\$mainMod"
    assert_not_contains "$obriy_conf" "\$qsua_ipc"
    for key in C V D A S Z X L Escape F1 1 2 3 4 5 6 7 8 9 0 code:10 code:19 Tab; do
        assert_contains "$obriy_conf" "unbind = SUPER, $key"
    done
    assert_contains "$obriy_conf" "unbind = ALT, Tab"
    assert_contains "$obriy_conf" "unbind = ALT SHIFT, Tab"
    assert_contains "$obriy_conf" "bind = SUPER, C,      exec, \$obriy_ipc clipboard toggle"
    assert_contains "$obriy_conf" "bind = SUPER, Z,      exec, \$obriy_ipc dashboard toggle"
    assert_contains "$obriy_conf" "bind = SUPER, X,      exec, \$obriy_ipc desktopicons toggle"
    assert_contains "$obriy_conf" "bind = SUPER, code:10, workspace, 1"
    assert_contains "$obriy_conf" "bind = SUPER, code:19, workspace, 10"
    assert_contains "$obriy_conf" "bind = SUPER SHIFT, code:10, movetoworkspace, 1"
    assert_contains "$obriy_conf" "bind = SUPER SHIFT, code:19, movetoworkspace, 10"
    assert_eq "0" "$(grep -Ec '^\s*bind[a-z]*\s*=\s*SUPER,\s*V\b' "$obriy_conf")" \
        "no bind on SUPER, V"
}

# 1) CachyOS-style config with external source + $mainMod + code:10 + conflicting C/V binds
C1="$TMP_ROOT/cachyos"
mkdir -p "$C1/home/.config/hypr/config" "$C1/tmp"
cat > "$C1/home/.config/hypr/config/keybinds.conf" <<'EOF'
$mainMod = SUPER
bind = $mainMod, C, killactive,
bind = $mainMod, V, togglefloating,
bind = $mainMod, code:10, workspace, 1
EOF
cat > "$C1/home/.config/hypr/hyprland.conf" <<'EOF'
source = ~/.config/hypr/config/keybinds.conf
bind = $mainMod, Return, exec, kitty
EOF
run_case "$C1" "$TMP_ROOT/cachyos.log"
assert_universal_result "$C1/home/.config/hypr"
assert_contains "$C1/home/.config/hypr/hyprland.conf" 'source = ~/.config/hypr/config/keybinds.conf'
assert_contains "$C1/home/.config/hypr/hyprland.conf" "bind = \$mainMod, Return, exec, kitty"

# 2) Reinstall / migration over legacy QuickShellUA config + nested conf.d stale binds
C2="$TMP_ROOT/migrate"
mkdir -p "$C2/home/.config/hypr/conf.d" "$C2/tmp"
printf '# old legacy file\n' > "$C2/home/.config/hypr/quickshellua.conf"
printf '# old nested file\n' > "$C2/home/.config/hypr/conf.d/quickshellua.conf"
cat > "$C2/home/.config/hypr/conf.d/legacy-binds.conf" <<'EOF'
source = ~/.config/hypr/conf.d/quickshellua.conf
bind = SUPER, C, exec, quickshell ipc call dashboard toggle
bind = SUPER, V, exec, $qsua_ipc clipboard toggle
bind = SUPER, Return, exec, kitty
EOF
cat > "$C2/home/.config/hypr/hyprland.conf" <<'EOF'
source = ~/.config/hypr/conf.d/legacy-binds.conf
bind = SUPER, Return, exec, alacritty
# QuickShellUA (keep at the end so unbind/bind override defaults)
source = ~/.config/hypr/quickshellua.conf
# >>> QuickShellUA workspace binds >>>
bind = SUPER, 1, workspace, 1
# <<< QuickShellUA workspace binds <<<
bind = SUPER, C, exec, $qsua_ipc dashboard toggle
bind = SUPER, V, exec, $qsua_ipc clipboard toggle
EOF
run_case "$C2" "$TMP_ROOT/migrate1.log"
run_case "$C2" "$TMP_ROOT/migrate2.log"
assert_universal_result "$C2/home/.config/hypr"
assert_file_missing "$C2/home/.config/hypr/quickshellua.conf"
assert_file_missing "$C2/home/.config/hypr/conf.d/quickshellua.conf"
assert_not_contains "$C2/home/.config/hypr/hyprland.conf" "\$qsua_ipc"
assert_not_contains "$C2/home/.config/hypr/conf.d/legacy-binds.conf" "dashboard toggle"
assert_not_contains "$C2/home/.config/hypr/conf.d/legacy-binds.conf" "clipboard toggle"
assert_not_contains "$C2/home/.config/hypr/conf.d/legacy-binds.conf" "quickshellua.conf"
assert_contains "$C2/home/.config/hypr/conf.d/legacy-binds.conf" "bind = SUPER, Return, exec, kitty"
assert_contains "$C2/home/.config/hypr/hyprland.conf" 'bind = SUPER, Return, exec, alacritty'

printf 'obriy_universal_binds: PASS\n'
