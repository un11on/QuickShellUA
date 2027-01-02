#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=install/tests/lib.sh
. "$TESTS_DIR/lib.sh"

qsua_test_sandbox
qsua_make_tools_bin "$TMP_ROOT/tools"
qsua_make_tools_bin "$TMP_ROOT/tools-nopy" python3
qsua_init_fake_tools "$TMP_ROOT/fake"
qsua_write_mock_release "$TMP_ROOT/release" "$REPO_VERSION"
qsua_write_mock_curl "$TMP_ROOT/fake/curl"

export PATH="$TMP_ROOT/fake:$TMP_ROOT/tools"
export MOCK_RELEASE_DIR="$TMP_ROOT/release"
export OS_RELEASE_FILE="$TMP_ROOT/os-arch"

cat > "$OS_RELEASE_FILE" <<'EOF'
NAME="Arch Linux"
PRETTY_NAME="Arch Linux"
ID=arch
ID_LIKE=arch
VERSION_ID="rolling"
EOF

TARGET="$HOME/.config/quickshell"
HYPR_DIR="$XDG_CONFIG_HOME/hypr"
HYPR_CONF="$HYPR_DIR/hyprland.conf"
HYPR_CONF_MOD="$HYPR_DIR/obriy-binds.conf"
WAVE_LINK="$HOME/.local/bin/wave"
STATE_FILE="$XDG_STATE_HOME/quickshellua/state"

mkdir -p "$HYPR_DIR"
cat > "$HYPR_CONF" <<'EOF'
# custom hyprland config
exec-once = waybar
exec-once = dunst
bind = SUPER, Q, exec, some-terminal
EOF
cp "$HYPR_CONF" "$TMP_ROOT/hyprland.conf.orig"

install_prebuilt() {
    bash "$INSTALL_SH" --no-deps --yes --no-launch \
        >"$TMP_ROOT/install.log" 2>&1
}

# -----------------------------------------------------------------------
# 1) Fresh install with mocked prebuilt qsua release
# -----------------------------------------------------------------------
install_prebuilt
assert_file_exists "$TARGET/shell.qml"
assert_file_exists "$TARGET/.quickshellua-manifest"
assert_file_exists "$STATE_FILE"
assert_file_exists "$TARGET/bin/qsua"
assert_file_exists "$WAVE_LINK"
assert_ok "wave symlink points to target qsua" \
    test "$(readlink -- "$WAVE_LINK")" = "$TARGET/bin/qsua"
assert_contains "$STATE_FILE" "version=$REPO_VERSION"
assert_contains "$STATE_FILE" "qsua_mode=release"
assert_contains "$STATE_FILE" "target=$TARGET"
assert_contains "$TARGET/.quickshellua-manifest" "  shell.qml"
assert_contains "$TARGET/.quickshellua-manifest" "# binary  "
assert_contains "$HYPR_CONF" "source = ~/.config/hypr/obriy-binds.conf"
assert_contains "$HYPR_CONF" "# [obriy-disabled] exec-once = waybar"
assert_contains "$HYPR_CONF_MOD" "exec-once = \"$TARGET/scripts/obriy-launch.sh\""
assert_file_exists "$TARGET/scripts/obriy-launch.sh"
assert_file_exists "$HYPR_CONF.obriy.bak"

# -----------------------------------------------------------------------
# 2) Update over existing install preserves runtime data byte-for-byte
# -----------------------------------------------------------------------
printf '{"Interface":{"language":"uk"},"custom":"keep-me"}\n' > "$TARGET/settings.json"
printf '{"widget":"keep-widget"}\n' > "$TARGET/widgets.json"
printf '{"openai":"secret-keep"}\n' > "$TARGET/ai_secrets.json"
printf '{"accent":"#abcdef"}\n' > "$TARGET/palette.json"
SETTINGS_SHA=$(sha256sum -- "$TARGET/settings.json" | awk '{print $1}')
WIDGETS_SHA=$(sha256sum -- "$TARGET/widgets.json" | awk '{print $1}')
SECRETS_SHA=$(sha256sum -- "$TARGET/ai_secrets.json" | awk '{print $1}')
PALETTE_SHA=$(sha256sum -- "$TARGET/palette.json" | awk '{print $1}')

install_prebuilt
assert_eq "$SETTINGS_SHA" "$(sha256sum -- "$TARGET/settings.json" | awk '{print $1}')" "settings.json preserved"
assert_eq "$WIDGETS_SHA" "$(sha256sum -- "$TARGET/widgets.json" | awk '{print $1}')" "widgets.json preserved"
assert_eq "$SECRETS_SHA" "$(sha256sum -- "$TARGET/ai_secrets.json" | awk '{print $1}')" "ai_secrets.json preserved"
assert_eq "$PALETTE_SHA" "$(sha256sum -- "$TARGET/palette.json" | awk '{print $1}')" "palette.json preserved"
assert_eq "1" "$(grep -c '^source = .*obriy-binds\.conf$' "$HYPR_CONF")" "hyprland.conf source line idempotent"

# -----------------------------------------------------------------------
# 3) Uninstall without --purge, with python3 absent from PATH
# -----------------------------------------------------------------------
env PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" \
    bash "$UNINSTALL_SH" >"$TMP_ROOT/uninstall.log" 2>&1
assert_file_missing "$TARGET/bin/qsua"
assert_file_missing "$WAVE_LINK"
assert_file_missing "$TARGET/.quickshellua-manifest"
assert_file_missing "$STATE_FILE"
assert_contains "$TARGET/settings.json" "keep-me"
assert_contains "$TARGET/widgets.json" "keep-widget"
assert_contains "$TARGET/ai_secrets.json" "secret-keep"
assert_contains "$TARGET/palette.json" "#abcdef"
assert_file_missing "$HYPR_CONF_MOD"
assert_contains "$HYPR_CONF" "exec-once = waybar"
assert_not_contains "$HYPR_CONF" "[obriy-disabled]"
assert_not_contains "$HYPR_CONF" "[disabled by Obriy]"
assert_not_contains "$HYPR_CONF" "Obriy"
assert_not_contains "$HYPR_CONF" "obriy-binds.conf"
assert_not_contains "$HYPR_CONF" "quickshellua.conf"
assert_ok "hyprland.conf restored byte-for-byte without python3" \
    cmp -s "$TMP_ROOT/hyprland.conf.orig" "$HYPR_CONF"

# -----------------------------------------------------------------------
# 4) Reinstall immediately after uninstall (runtime-only target, no --force)
# -----------------------------------------------------------------------
install_prebuilt
assert_file_exists "$TARGET/.quickshellua-manifest"
assert_file_exists "$WAVE_LINK"
assert_contains "$TARGET/settings.json" "keep-me"

# -----------------------------------------------------------------------
# 5a) --purge preserves ai_secrets.json and foreign wave symlink
# -----------------------------------------------------------------------
FOREIGN_WAVE="$TMP_ROOT/foreign-wave-target"
printf '#!/bin/sh\nexit 0\n' > "$FOREIGN_WAVE"
chmod 755 "$FOREIGN_WAVE"
rm -f -- "$WAVE_LINK"
ln -s -- "$FOREIGN_WAVE" "$WAVE_LINK"

bash "$UNINSTALL_SH" --purge --yes >"$TMP_ROOT/purge.log" 2>&1
assert_file_missing "$TARGET/bin/qsua"
assert_file_missing "$TARGET/settings.json"
assert_file_missing "$TARGET/widgets.json"
assert_file_missing "$TARGET/palette.json"
assert_file_exists "$TARGET/ai_secrets.json"
assert_contains "$TARGET/ai_secrets.json" "secret-keep"
assert_ok "foreign wave symlink preserved by --purge" \
    test "$(readlink -- "$WAVE_LINK")" = "$FOREIGN_WAVE"
assert_contains "$TMP_ROOT/purge.log" "PRESERVED for safety"

# -----------------------------------------------------------------------
# 5b) --purge --purge-secrets deletes ai_secrets.json; no native reinstall
# -----------------------------------------------------------------------
bash "$INSTALL_SH" --no-deps --no-native --yes --no-launch --no-autostart --no-conflicts \
    >"$TMP_ROOT/reinstall-no-native.log" 2>&1
assert_file_exists "$TARGET/.quickshellua-manifest"
assert_file_exists "$TARGET/ai_secrets.json"
assert_ok "foreign wave symlink survives no-native reinstall" \
    test "$(readlink -- "$WAVE_LINK")" = "$FOREIGN_WAVE"

bash "$UNINSTALL_SH" --purge --purge-secrets --yes >"$TMP_ROOT/purge-secrets.log" 2>&1
assert_file_missing "$TARGET/ai_secrets.json"
assert_file_missing "$TARGET/.quickshellua-manifest"
assert_ok "foreign wave symlink preserved by --purge-secrets" \
    test "$(readlink -- "$WAVE_LINK")" = "$FOREIGN_WAVE"

# -----------------------------------------------------------------------
# 6a) Custom XDG_CONFIG_HOME: generated hyprland.lua module + Lua fallback
# -----------------------------------------------------------------------
XDG_HOME="$TMP_ROOT/custom-xdg"
XDG_HOME_DIR="$XDG_HOME/home"
XDG_CONF_DIR="$XDG_HOME/xdg-config"
XDG_HYPR_DIR="$XDG_CONF_DIR/hypr"
mkdir -p "$XDG_HOME_DIR" "$XDG_HYPR_DIR" "$XDG_HOME/tmp"
cat > "$XDG_HYPR_DIR/hyprland.lua" <<'EOF'
-- custom lua hyprland config
hl.exec_cmd("waybar")
hl.exec_cmd("dunst")
hl.bind("SUPER + Q", hl.dsp.exec_cmd("some-terminal"))
EOF
cp "$XDG_HYPR_DIR/hyprland.lua" "$TMP_ROOT/hyprland.lua.orig"

env HOME="$XDG_HOME_DIR" \
    XDG_CONFIG_HOME="$XDG_CONF_DIR" \
    XDG_DATA_HOME="$XDG_HOME/home/.local/share" \
    XDG_STATE_HOME="$XDG_HOME/home/.local/state" \
    XDG_CACHE_HOME="$XDG_HOME/home/.cache" \
    TMPDIR="$XDG_HOME/tmp" \
    bash "$INSTALL_SH" --no-deps --no-native --yes --no-launch \
    >"$TMP_ROOT/custom-lua-install.log" 2>&1
assert_file_exists "$XDG_HYPR_DIR/quickshellua.lua"
assert_file_exists "$XDG_CONF_DIR/quickshell/shell.qml"
assert_contains "$XDG_HYPR_DIR/quickshellua.lua" 'xdg_config .. "/quickshell/shell.qml"'
assert_not_contains "$XDG_HYPR_DIR/quickshellua.lua" 'home .. "/.config/quickshell/shell.qml"'
assert_not_contains "$XDG_HYPR_DIR/quickshellua.lua" "$XDG_HOME_DIR/.config/quickshell"
assert_contains "$XDG_HYPR_DIR/hyprland.lua" 'require, "quickshellua"'
assert_contains "$XDG_HYPR_DIR/hyprland.lua" '-- [disabled by QuickShellUA] hl.exec_cmd("waybar")'

env HOME="$XDG_HOME_DIR" \
    XDG_CONFIG_HOME="$XDG_CONF_DIR" \
    XDG_DATA_HOME="$XDG_HOME/home/.local/share" \
    XDG_STATE_HOME="$XDG_HOME/home/.local/state" \
    XDG_CACHE_HOME="$XDG_HOME/home/.cache" \
    TMPDIR="$XDG_HOME/tmp" \
    PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" \
    bash "$UNINSTALL_SH" >"$TMP_ROOT/custom-lua-uninstall.log" 2>&1
assert_file_missing "$XDG_HYPR_DIR/quickshellua.lua"
assert_not_contains "$XDG_HYPR_DIR/hyprland.lua" 'require, "quickshellua"'
assert_not_contains "$XDG_HYPR_DIR/hyprland.lua" "[disabled by QuickShellUA]"
assert_contains "$XDG_HYPR_DIR/hyprland.lua" 'hl.exec_cmd("waybar")'
assert_not_contains "$XDG_HYPR_DIR/hyprland.lua" "QuickShellUA"
assert_ok "hyprland.lua restored byte-for-byte without python3" \
    cmp -s "$TMP_ROOT/hyprland.lua.orig" "$XDG_HYPR_DIR/hyprland.lua"

# -----------------------------------------------------------------------
# 6b) Custom XDG_CONFIG_HOME: generated hyprland.conf launch path
# -----------------------------------------------------------------------
XDG_CONF_CASE="$TMP_ROOT/custom-xdg-conf"
mkdir -p "$XDG_CONF_CASE/home" "$XDG_CONF_CASE/config/hypr"
cat > "$XDG_CONF_CASE/config/hypr/hyprland.conf" <<'EOF'
# custom conf with non-default XDG_CONFIG_HOME
exec-once = waybar
EOF
env HOME="$XDG_CONF_CASE/home" \
    XDG_CONFIG_HOME="$XDG_CONF_CASE/config" \
    XDG_DATA_HOME="$XDG_CONF_CASE/home/.local/share" \
    XDG_STATE_HOME="$XDG_CONF_CASE/home/.local/state" \
    XDG_CACHE_HOME="$XDG_CONF_CASE/home/.cache" \
    bash "$INSTALL_SH" --no-deps --no-native --yes --no-launch --no-conflicts \
    >"$TMP_ROOT/custom-conf-install.log" 2>&1
assert_file_exists "$XDG_CONF_CASE/config/hypr/obriy-binds.conf"
assert_contains "$XDG_CONF_CASE/config/hypr/obriy-binds.conf" \
    "exec-once = \"$XDG_CONF_CASE/config/quickshell/scripts/obriy-launch.sh\" --keep-other-shells"
assert_not_contains "$XDG_CONF_CASE/config/hypr/obriy-binds.conf" \
    "$XDG_CONF_CASE/home/.config/quickshell/shell.qml"
assert_contains "$XDG_CONF_CASE/config/hypr/hyprland.conf" \
    "source = $XDG_CONF_CASE/config/hypr/obriy-binds.conf"
env HOME="$XDG_CONF_CASE/home" \
    XDG_CONFIG_HOME="$XDG_CONF_CASE/config" \
    XDG_DATA_HOME="$XDG_CONF_CASE/home/.local/share" \
    XDG_STATE_HOME="$XDG_CONF_CASE/home/.local/state" \
    XDG_CACHE_HOME="$XDG_CONF_CASE/home/.cache" \
    PATH="$TMP_ROOT/fake:$TMP_ROOT/tools-nopy" \
    bash "$UNINSTALL_SH" >"$TMP_ROOT/custom-conf-uninstall.log" 2>&1
assert_not_contains "$XDG_CONF_CASE/config/hypr/hyprland.conf" "Obriy"
assert_not_contains "$XDG_CONF_CASE/config/hypr/hyprland.conf" "QuickShellUA"
assert_contains "$XDG_CONF_CASE/config/hypr/hyprland.conf" "exec-once = waybar"

printf 'lifecycle: PASS\n'
