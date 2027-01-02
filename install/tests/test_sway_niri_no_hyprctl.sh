#!/usr/bin/env bash
# Sandboxed tests for Sway and Niri installation WITHOUT hyprctl in PATH:
#   1) Pure Sway setup (no hyprctl): preflight passes, competing bar {} and exec
#      lines disabled reversibly, D-Bus notification activation masked, full
#      90-obriy.conf keybinds generated with -p, idempotent across reruns, and
#      restored byte-for-byte on uninstall.sh.
#   2) Pure Niri setup (no hyprctl, no swaymsg): preflight passes, marked
#      // >>> Obriy >>> block with spawn-at-startup and binds {} generated
#      idempotently, restored on uninstall --purge (with .obriy.bak removed).
#   3) Hybrid multi-WM home (~/.config/hypr/hyprland.conf + sway + niri):
#      Sway and Niri are configured independently (never skipped by hyprland.conf).
#   4) Zero compositors in PATH: preflight fails cleanly.
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_setup_install_fixture

# Remove hyprctl completely from sandbox PATH!
rm -f -- "$TMP_ROOT/fake/hyprctl"
if command -v hyprctl >/dev/null 2>&1; then
    qsua_fail "hyprctl must not be in sandbox PATH for this test"
fi

# Mock system D-Bus notification daemon service files
SYS_DBUS="$TMP_ROOT/sys-dbus-services"
mkdir -p "$SYS_DBUS"
cat > "$SYS_DBUS/org.knopwob.dunst.service" <<'EOF'
[D-BUS Service]
Name=org.freedesktop.Notifications
Exec=/usr/bin/dunst
EOF
cat > "$SYS_DBUS/fr.emersion.mako.service" <<'EOF'
[D-BUS Service]
Name=org.freedesktop.Notifications
Exec=/usr/bin/mako
EOF

run_env_install() {
    local root=$1 desktop=$2 log=$3
    shift 3
    env HOME="$root/home" \
        XDG_CONFIG_HOME="$root/home/.config" \
        XDG_DATA_HOME="$root/home/.local/share" \
        XDG_STATE_HOME="$root/home/.local/state" \
        XDG_CACHE_HOME="$root/home/.cache" \
        TMPDIR="$root/tmp" \
        XDG_CURRENT_DESKTOP="$desktop" \
        OBRIY_SYSTEM_DBUS_SERVICES_DIR="$SYS_DBUS" \
        PATH="$PATH" \
        MOCK_RELEASE_DIR="$MOCK_RELEASE_DIR" \
        OS_RELEASE_FILE="$OS_RELEASE_FILE" \
        bash "$INSTALL_SH" --no-deps --yes --no-launch "$@" >"$log" 2>&1
}

run_env_uninstall() {
    local root=$1 log=$2
    shift 2
    env HOME="$root/home" \
        XDG_CONFIG_HOME="$root/home/.config" \
        XDG_DATA_HOME="$root/home/.local/share" \
        XDG_STATE_HOME="$root/home/.local/state" \
        XDG_CACHE_HOME="$root/home/.cache" \
        TMPDIR="$root/tmp" \
        PATH="$PATH" \
        bash "$UNINSTALL_SH" "$@" >"$log" 2>&1
}

# ---------------------------------------------------------------------------
# 1) Pure Sway environment (swaymsg present, NO hyprctl, NO niri)
# ---------------------------------------------------------------------------
cat > "$TMP_ROOT/fake/swaymsg" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 755 "$TMP_ROOT/fake/swaymsg"

SWAY_CASE="$TMP_ROOT/pure-sway"
mkdir -p "$SWAY_CASE/home/.config/sway" "$SWAY_CASE/home/.local/share/dbus-1/services" "$SWAY_CASE/tmp"
# Pre-existing custom user D-Bus service (without # [obriy-disabled]) must never be touched
cat > "$SWAY_CASE/home/.local/share/dbus-1/services/org.example.Custom.service" <<'EOF'
[D-BUS Service]
Name=org.example.Custom
Exec=/usr/bin/true
EOF

SWAY_CONF="$SWAY_CASE/home/.config/sway/config"
SWAY_DROPIN="$SWAY_CASE/home/.config/sway/config.d/90-obriy.conf"
cat > "$SWAY_CONF" <<'EOF'
set $mod Mod4
bindsym $mod+Return exec foot
exec waybar
exec mako
bar {
    position top
    status_command i3status
}
EOF
cp "$SWAY_CONF" "$TMP_ROOT/sway.orig"

run_env_install "$SWAY_CASE" "sway" "$TMP_ROOT/sway1.log"
SWAY_SHA1=$(sha256sum -- "$SWAY_CONF" | awk '{print $1}')
run_env_install "$SWAY_CASE" "sway" "$TMP_ROOT/sway2.log"
SWAY_SHA2=$(sha256sum -- "$SWAY_CONF" | awk '{print $1}')
assert_eq "$SWAY_SHA1" "$SWAY_SHA2" "sway config identical across reruns"

assert_file_exists "$SWAY_DROPIN"
assert_contains "$SWAY_DROPIN" "set \$obriy_ipc quickshell ipc -p \"$SWAY_CASE/home/.config/quickshell/shell.qml\" call"
assert_contains "$SWAY_DROPIN" "exec \"$SWAY_CASE/home/.config/quickshell/scripts/obriy-launch.sh\""
assert_contains "$SWAY_DROPIN" "bindsym --to-code Mod4+c exec \$obriy_ipc clipboard toggle"
assert_contains "$SWAY_DROPIN" "bindsym --to-code Mod4+z exec \$obriy_ipc dashboard toggle"
assert_contains "$SWAY_DROPIN" "bindsym --to-code Mod4+1 workspace number 1"
assert_contains "$SWAY_DROPIN" "bindsym --to-code Mod4+0 workspace number 10"
assert_contains "$SWAY_DROPIN" "bindsym Mod4+Tab workspace next"
assert_contains "$SWAY_DROPIN" "bindsym Mod1+Tab workspace next"

assert_contains "$SWAY_CONF" "# [obriy-disabled] exec waybar"
assert_contains "$SWAY_CONF" "# [obriy-disabled] exec mako"
assert_contains "$SWAY_CONF" "# [obriy-disabled] bar {"
assert_eq "1" "$(grep -Ec '^\s*include\s+.*90-obriy\.conf' "$SWAY_CONF")" "single sway include line"

# Verify D-Bus overrides created for dunst and mako
DUNST_OVR="$SWAY_CASE/home/.local/share/dbus-1/services/org.knopwob.dunst.service"
MAKO_OVR="$SWAY_CASE/home/.local/share/dbus-1/services/fr.emersion.mako.service"
assert_file_exists "$DUNST_OVR"
assert_file_exists "$MAKO_OVR"
assert_contains "$DUNST_OVR" "# [obriy-disabled]"
assert_contains "$DUNST_OVR" "Exec=/bin/true"

# Uninstall restores sway config byte-for-byte, removes Obriy D-Bus masks, keeps user D-Bus file & reports .obriy.bak
run_env_uninstall "$SWAY_CASE" "$TMP_ROOT/sway-uninstall.log"
assert_file_missing "$SWAY_DROPIN"
assert_file_missing "$DUNST_OVR"
assert_file_missing "$MAKO_OVR"
assert_file_exists "$SWAY_CASE/home/.local/share/dbus-1/services/org.example.Custom.service"
assert_ok "sway config restored byte-for-byte on uninstall" cmp -s "$TMP_ROOT/sway.orig" "$SWAY_CONF"
assert_file_exists "$SWAY_CONF.obriy.bak"
assert_contains "$TMP_ROOT/sway-uninstall.log" "$SWAY_CONF.obriy.bak"

# ---------------------------------------------------------------------------
# 2) Pure Niri environment (niri present, NO hyprctl, NO swaymsg)
# ---------------------------------------------------------------------------
rm -f -- "$TMP_ROOT/fake/swaymsg"
cat > "$TMP_ROOT/fake/niri" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 755 "$TMP_ROOT/fake/niri"

NIRI_CASE="$TMP_ROOT/pure-niri"
mkdir -p "$NIRI_CASE/home/.config/niri" "$NIRI_CASE/tmp"
NIRI_CONF="$NIRI_CASE/home/.config/niri/config.kdl"
cat > "$NIRI_CONF" <<'EOF'
spawn-at-startup "waybar"
spawn-at-startup "swaync"
binds {
    Mod+T { spawn "foot"; }
}
EOF
cp "$NIRI_CONF" "$TMP_ROOT/niri.orig"

run_env_install "$NIRI_CASE" "niri" "$TMP_ROOT/niri1.log"
NIRI_SHA1=$(sha256sum -- "$NIRI_CONF" | awk '{print $1}')
run_env_install "$NIRI_CASE" "niri" "$TMP_ROOT/niri2.log"
NIRI_SHA2=$(sha256sum -- "$NIRI_CONF" | awk '{print $1}')
assert_eq "$NIRI_SHA1" "$NIRI_SHA2" "niri config.kdl identical across reruns"

assert_eq "1" "$(grep -Fc '// >>> Obriy >>>' "$NIRI_CONF")" "single Obriy Niri block start"
assert_eq "1" "$(grep -Fc '// <<< Obriy <<<' "$NIRI_CONF")" "single Obriy Niri block end"
assert_contains "$NIRI_CONF" "// [obriy-disabled] spawn-at-startup \"waybar\""
assert_contains "$NIRI_CONF" "// [obriy-disabled] spawn-at-startup \"swaync\""
assert_contains "$NIRI_CONF" "spawn-at-startup \"$NIRI_CASE/home/.config/quickshell/scripts/obriy-launch.sh\""
assert_contains "$NIRI_CONF" "spawn \"quickshell\" \"ipc\" \"-p\" \"$NIRI_CASE/home/.config/quickshell/shell.qml\" \"call\" \"clipboard\" \"toggle\";"
assert_contains "$NIRI_CONF" "spawn \"quickshell\" \"ipc\" \"-p\" \"$NIRI_CASE/home/.config/quickshell/shell.qml\" \"call\" \"dashboard\" \"toggle\";"
assert_contains "$NIRI_CONF" "Mod+1 { focus-workspace 1; }"
assert_contains "$NIRI_CONF" "Mod+0 { focus-workspace 10; }"
assert_contains "$NIRI_CONF" "Mod+Tab { focus-workspace-down; }"
assert_contains "$NIRI_CONF" "Alt+Tab { focus-workspace-down; }"

# Uninstall with --purge restores config.kdl AND deletes .obriy.bak
run_env_uninstall "$NIRI_CASE" "$TMP_ROOT/niri-purge.log" --purge --yes
assert_ok "niri config.kdl restored byte-for-byte on uninstall" cmp -s "$TMP_ROOT/niri.orig" "$NIRI_CONF"
assert_file_missing "$NIRI_CONF.obriy.bak"

# ---------------------------------------------------------------------------
# 3) Hybrid multi-WM home (~/.config/hypr/hyprland.conf + sway + niri)
# ---------------------------------------------------------------------------
cat > "$TMP_ROOT/fake/swaymsg" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 755 "$TMP_ROOT/fake/swaymsg"

HYBRID_CASE="$TMP_ROOT/hybrid"
mkdir -p "$HYBRID_CASE/home/.config/hypr" "$HYBRID_CASE/home/.config/sway" "$HYBRID_CASE/home/.config/niri" "$HYBRID_CASE/tmp"
printf 'bind = SUPER, Q, exec, kitty\n' > "$HYBRID_CASE/home/.config/hypr/hyprland.conf"
printf 'bindsym Mod4+Return exec foot\n' > "$HYBRID_CASE/home/.config/sway/config"
printf 'binds {\n    Mod+T { spawn "foot"; }\n}\n' > "$HYBRID_CASE/home/.config/niri/config.kdl"

run_env_install "$HYBRID_CASE" "niri" "$TMP_ROOT/hybrid.log"
assert_file_exists "$HYBRID_CASE/home/.config/hypr/obriy-binds.conf"
assert_file_exists "$HYBRID_CASE/home/.config/sway/config.d/90-obriy.conf"
assert_contains "$HYBRID_CASE/home/.config/niri/config.kdl" "// >>> Obriy >>>"

# ---------------------------------------------------------------------------
# 4) Zero compositors in PATH -> preflight fails cleanly
# ---------------------------------------------------------------------------
rm -f -- "$TMP_ROOT/fake/swaymsg" "$TMP_ROOT/fake/niri"
NOCOMP_CASE="$TMP_ROOT/nocomp"
mkdir -p "$NOCOMP_CASE/home" "$NOCOMP_CASE/tmp"
if run_env_install "$NOCOMP_CASE" "" "$TMP_ROOT/nocomp.log"; then
    qsua_fail "install.sh unexpectedly succeeded with zero compositors installed"
fi
assert_contains "$TMP_ROOT/nocomp.log" "wayland compositor (hyprctl, swaymsg, or niri)"

printf 'sway_niri_no_hyprctl: PASS\n'
