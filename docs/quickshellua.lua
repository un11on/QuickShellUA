-- ============================================================================
-- QuickShellUA — Native Hyprland Lua Module (Hyprland 0.57+)
-- ============================================================================
-- NOTE: install.sh automatically generates ~/.config/hypr/quickshellua.lua
-- and appends `pcall(require, "quickshellua") -- [QuickShellUA]` to the very
-- end of ~/.config/hypr/hyprland.lua.
-- This reference file mirrors the generated module for manual setups.
-- ============================================================================

local home = os.getenv("HOME") or ""
local xdg_config = os.getenv("XDG_CONFIG_HOME")
if not xdg_config or xdg_config == "" then
    xdg_config = home .. "/.config"
end
local shell_path = xdg_config .. "/quickshell/shell.qml"
local ipc = 'quickshell ipc -p "' .. shell_path .. '" call '
local env_prefix = "MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=131072"

local function qsua_bind(key, cmd, opts)
    pcall(hl.unbind, key)
    if opts then
        hl.bind(key, hl.dsp.exec_cmd(cmd), opts)
    else
        hl.bind(key, hl.dsp.exec_cmd(cmd))
    end
end

-- --- Autostart (once on Hyprland start) ---
hl.on("hyprland.start", function()
    hl.exec_cmd('pgrep -x quickshell >/dev/null || env ' .. env_prefix .. ' quickshell -p "' .. shell_path .. '"')
end)

-- --- Shell Keybinds ---
qsua_bind("SUPER + D",      ipc .. "palette toggle")
qsua_bind("SUPER + S",      ipc .. "sidebar toggle")
qsua_bind("SUPER + A",      ipc .. "wallpaper toggle")
qsua_bind("SUPER + V",      ipc .. "clipboard toggle")
qsua_bind("SUPER + C",      ipc .. "dashboard toggle")
qsua_bind("SUPER + Escape", ipc .. "power toggle")
qsua_bind("SUPER + L",      ipc .. "lock lock")
qsua_bind("SUPER + Tab",    ipc .. "workspaceoverview toggle")

-- --- Native Screenshot Studio (`qsua shot`: region, screen, color picker, QR) ---
qsua_bind("Print",           ipc .. "shot open region")
qsua_bind("SHIFT + Print",   ipc .. "shot open screen")
qsua_bind("SUPER + SHIFT + S", ipc .. "shot open region")
qsua_bind("SUPER + SHIFT + C", ipc .. "shot open picker")
qsua_bind("SUPER + SHIFT + Q", ipc .. "shot open qr")

-- --- Native OSD: Audio Output (PipeWire / WirePlumber, overdrive up to 150%) ---
qsua_bind("XF86AudioRaiseVolume", "wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+ && " .. ipc .. "osd showVolume", { repeating = true, locked = true })
qsua_bind("XF86AudioLowerVolume", "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- && " .. ipc .. "osd showVolume",        { repeating = true, locked = true })
qsua_bind("XF86AudioMute",        "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && " .. ipc .. "osd showVolume",       { locked = true })

-- --- Native OSD: Microphone Mute (XF86AudioMicMute + F20 fallback) ---
qsua_bind("XF86AudioMicMute",     "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && " .. ipc .. "osd showMic",        { locked = true })
qsua_bind("F20",                  "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && " .. ipc .. "osd showMic",        { locked = true })

-- --- Native OSD: Display Brightness (AMD / Intel / NVIDIA / ACPI via brightnessctl) ---
qsua_bind("XF86MonBrightnessUp",   "brightnessctl set 5%+ && " .. ipc .. "osd showBrightness", { repeating = true, locked = true })
qsua_bind("XF86MonBrightnessDown", "brightnessctl set 5%- && " .. ipc .. "osd showBrightness", { repeating = true, locked = true })

-- --- Native OSD: CapsLock & NumLock (release + short delay for kernel LED update) ---
qsua_bind("Caps_Lock", "sh -c 'sleep 0.06 && " .. ipc .. "osd showCapsLock'", { release = true, locked = true, non_consuming = true, ignore_mods = true })
qsua_bind("Num_Lock",  "sh -c 'sleep 0.06 && " .. ipc .. "osd showNumLock'",  { release = true, locked = true, non_consuming = true, ignore_mods = true })
