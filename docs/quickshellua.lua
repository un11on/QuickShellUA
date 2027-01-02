-- ============================================================================
-- QuickShellUA v2.3.0 — Native Hyprland 0.57.2+ Lua Module
-- ============================================================================
-- NOTE: install.sh automatically generates ~/.config/hypr/quickshellua.lua
-- and appends `pcall(require, "quickshellua") -- [QuickShellUA]` to the very
-- end of ~/.config/hypr/hyprland.lua.
-- Uses native `hl.dsp.global("quickshell:<name>")` (zero subprocess spawns)
-- and per-surface `hl.layer_rule` with `snake_case` fields.
-- ============================================================================

local home = os.getenv("HOME") or ""
local xdg_config = os.getenv("XDG_CONFIG_HOME")
if not xdg_config or xdg_config == "" then
    xdg_config = home .. "/.config"
end
local shell_path = xdg_config .. "/quickshell/shell.qml"
local launcher_path = xdg_config .. "/quickshell/scripts/obriy-launch.sh"
local plugins_path = xdg_config .. "/quickshell/plugins"
local ipc = 'quickshell ipc -p "' .. shell_path .. '" call '
local env_prefix = 'QT_QPA_PLATFORM=wayland MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=131072 QML_IMPORT_PATH="' .. plugins_path .. '"'

local function qsua_bind_exec(key, cmd, opts)
    pcall(hl.unbind, key)
    if opts then
        hl.bind(key, hl.dsp.exec_cmd(cmd), opts)
    else
        hl.bind(key, hl.dsp.exec_cmd(cmd))
    end
end

local function qsua_bind_global(key, shortcut_name, fallback_cmd, opts)
    pcall(hl.unbind, key)
    if hl.dsp and hl.dsp.global then
        if opts then
            hl.bind(key, hl.dsp.global("quickshell:" .. shortcut_name), opts)
        else
            hl.bind(key, hl.dsp.global("quickshell:" .. shortcut_name))
        end
    else
        qsua_bind_exec(key, fallback_cmd, opts)
    end
end

-- --- Hyprland Wallpaper Hygiene (hide built-in blue Hyprland logo/wallpaper) ---
if hl.config then
    pcall(hl.config, {
        misc = {
            disable_hyprland_logo = true,
            force_default_wallpaper = 0,
        },
    })
end

-- --- Autostart (single compositor-driven launch via obriy-launch.sh: flock + WAYLAND_DISPLAY wait + conflict cleanup) ---
hl.on("hyprland.start", function()
    hl.exec_cmd('if [ -x "' .. launcher_path .. '" ]; then exec "' .. launcher_path .. '"; else exec env ' .. env_prefix .. ' quickshell -p "' .. shell_path .. '"; fi')
end)

-- --- Shell Keybinds (Obriy canonical layout; Zero-CLI GlobalShortcuts with IPC fallback) ---
pcall(hl.unbind, "SUPER + V")
qsua_bind_exec("SUPER + C",           ipc .. "clipboard toggle")
qsua_bind_global("SUPER + D",         "palette-toggle",    ipc .. "palette toggle")
qsua_bind_global("SUPER + A",         "wallpaper-picker",  ipc .. "wallpaper toggle")
qsua_bind_exec("SUPER + S",           ipc .. "sidebar toggle")
qsua_bind_global("SUPER + Z",         "dashboard-toggle",  ipc .. "dashboard toggle")
qsua_bind_exec("SUPER + X",           ipc .. "desktopicons toggle")
qsua_bind_exec("SUPER + Escape",      ipc .. "power toggle")
qsua_bind_exec("SUPER + L",           ipc .. "lock lock")
qsua_bind_global("SUPER + F1",        "cheatsheet-toggle", ipc .. "cheatsheet toggle")
qsua_bind_exec("SUPER + SHIFT + R",   ipc .. "record toggle")

-- --- Workspace Switching (Super+Tab / Alt+Tab) ---
pcall(hl.unbind, "SUPER + TAB")
pcall(hl.unbind, "SUPER + SHIFT + TAB")
pcall(hl.unbind, "ALT + TAB")
pcall(hl.unbind, "ALT + SHIFT + TAB")
hl.bind("SUPER + TAB",         hl.dsp.focus({ workspace = "e+1" }))
hl.bind("SUPER + SHIFT + TAB", hl.dsp.focus({ workspace = "e-1" }))
hl.bind("ALT + TAB",           hl.dsp.focus({ workspace = "e+1" }))
hl.bind("ALT + SHIFT + TAB",   hl.dsp.focus({ workspace = "e-1" }))

-- --- Workspace Keybinds (Super + 1..9/0, Super + Shift + 1..9/0) ---
-- install.sh appends an equivalent marked block to hyprland.lua automatically.
-- Uncomment this block for manual setups where install.sh did not add it:
-- for i = 1, 9 do
--     pcall(hl.unbind, "SUPER + " .. i)
--     pcall(hl.unbind, "SUPER + SHIFT + " .. i)
--     hl.bind("SUPER + " .. i, hl.dsp.focus({ workspace = i }))
--     hl.bind("SUPER + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
-- end
-- pcall(hl.unbind, "SUPER + 0")
-- pcall(hl.unbind, "SUPER + SHIFT + 0")
-- hl.bind("SUPER + 0", hl.dsp.focus({ workspace = 10 }))
-- hl.bind("SUPER + SHIFT + 0", hl.dsp.window.move({ workspace = 10 }))

-- --- Native Screenshot Studio (`qsua shot`: region, screen, color picker, QR) ---
qsua_bind_global("Print",             "shot-region", ipc .. "shot open region")
qsua_bind_global("SHIFT + Print",     "shot-screen", ipc .. "shot open screen")
qsua_bind_global("SUPER + SHIFT + S", "shot-region", ipc .. "shot open region")
qsua_bind_global("SUPER + SHIFT + C", "shot-picker", ipc .. "shot open picker")
qsua_bind_global("SUPER + SHIFT + Q", "shot-qr",     ipc .. "shot open qr")

-- --- Native OSD: Audio & Brightness (Zero-CLI GlobalShortcuts) ---
qsua_bind_global("XF86AudioRaiseVolume",  "volume-up",       ipc .. "osd showVolume",     { repeating = true, locked = true })
qsua_bind_global("XF86AudioLowerVolume",  "volume-down",     ipc .. "osd showVolume",     { repeating = true, locked = true })
qsua_bind_global("XF86AudioMute",         "volume-mute",     ipc .. "osd showVolume",     { locked = true })
qsua_bind_global("XF86AudioMicMute",      "mic-mute",        ipc .. "osd showMic",        { locked = true })
qsua_bind_global("F20",                   "mic-mute",        ipc .. "osd showMic",        { locked = true })
qsua_bind_global("XF86MonBrightnessUp",   "brightness-up",   ipc .. "osd showBrightness", { repeating = true, locked = true })
qsua_bind_global("XF86MonBrightnessDown", "brightness-down", ipc .. "osd showBrightness", { repeating = true, locked = true })

-- --- Native Layer Rules (Hyprland 0.57.2+ snake_case fields) ---
if hl.layer_rule then
    hl.layer_rule({
        name = "qsua-bar-glass",
        match = { namespace = "^quickshell-bar$" },
        blur = true,
        blur_popups = true,
        ignore_alpha = 0.1,
        xray = false,
    })

    hl.layer_rule({
        name = "qsua-palette-glass",
        match = { namespace = "^quickshell-palette$" },
        blur = true,
        blur_popups = true,
        ignore_alpha = 0.1,
        dim_around = false,
        animation = "popin 92%",
    })

    hl.layer_rule({
        name = "qsua-controlcenter-glass",
        match = { namespace = "^quickshell-controlcenter$" },
        blur = true,
        blur_popups = true,
        ignore_alpha = 0.1,
        dim_around = false,
        animation = "popin 92%",
    })

    hl.layer_rule({
        name = "qsua-clipboard-glass",
        match = { namespace = "^qsua-clipboard$" },
        blur = true,
        blur_popups = true,
        ignore_alpha = 0.1,
        dim_around = false,
        animation = "popin 92%",
    })

    hl.layer_rule({
        name = "qsua-switcher-glass",
        match = { namespace = "^qsua-switcher$" },
        blur = false,
        blur_popups = false,
        dim_around = false,
        animation = "popin 92%",
    })

    hl.layer_rule({
        name = "qsua-bt-pair-glass",
        match = { namespace = "^qsua-bt-pair$" },
        blur = true,
        blur_popups = true,
        ignore_alpha = 0.1,
        animation = "popin 92%",
    })

    hl.layer_rule({
        name = "qsua-sidebar-glass",
        match = { namespace = "^quickshell-sidebar$" },
        blur = true,
        blur_popups = true,
        ignore_alpha = 0.1,
        animation = "slide right",
    })

    hl.layer_rule({
        name = "qsua-notifications-glass",
        match = { namespace = "^quickshell-notifications$" },
        blur = true,
        ignore_alpha = 0.1,
        animation = "slide right",
    })

    hl.layer_rule({
        name = "qsua-osd-overlay",
        match = { namespace = "^quickshell-osd$" },
        blur = true,
        ignore_alpha = 0.1,
        no_anim = true,
        above_lock = 1,
    })

    hl.layer_rule({
        name = "qsua-workspaceoverview-glass",
        match = { namespace = "^qsua-workspaceoverview$" },
        blur = false,
        blur_popups = false,
        dim_around = false,
        animation = "popin 95%",
    })

    hl.layer_rule({
        name = "qsua-shot-anim",
        match = { namespace = "^qsua-shot$" },
        no_anim = true,
    })

    hl.layer_rule({
        name = "qsua-shot-toast",
        match = { namespace = "^qsua-shot-toast$" },
        no_anim = true,
    })

    hl.layer_rule({
        name = "qsua-shot-pin",
        match = { namespace = "^qsua-shot-pin" },
        no_anim = true,
        blur = false,
        blur_popups = false,
        dim_around = false,
    })

    -- Dynamic privacy rules toggled live by QuickShellUA Video Showcase Mode (OBS)
    _G.qsua_privacy_rules = {
        hl.layer_rule({
            name = "qsua-notifications-noshare",
            match = { namespace = "^quickshell-notifications$" },
            no_screen_share = true,
        }),
        hl.layer_rule({
            name = "qsua-workspaceoverview-noshare",
            match = { namespace = "^qsua-workspaceoverview$" },
            no_screen_share = true,
        }),
        hl.layer_rule({
            name = "qsua-switcher-noshare",
            match = { namespace = "^qsua-switcher$" },
            no_screen_share = true,
        }),
        hl.layer_rule({
            name = "qsua-shot-noshare",
            match = { namespace = "^qsua-shot$" },
            no_screen_share = true,
        }),
    }

    function _G.qsua_set_video_showcase(enabled)
        for _, rule in ipairs(_G.qsua_privacy_rules or {}) do
            if rule and rule.set_enabled then
                rule:set_enabled(not enabled)
            end
        end
    end

    hl.layer_rule({
        name = "qsua-wallpaperpicker-glass",
        match = { namespace = "^quickshell-wallpaperpicker$" },
        blur = false,
        blur_popups = false,
        dim_around = false,
        animation = "popin 95%",
    })

    hl.layer_rule({
        name = "qsua-piemenu-overlay",
        match = { namespace = "^qsua-piemenu$" },
        blur = false,
        blur_popups = false,
        dim_around = false,
        no_anim = true,
    })

    hl.layer_rule({
        name = "qsua-cheatsheet-glass",
        match = { namespace = "^qsua-cheatsheet$" },
        blur = true,
        blur_popups = true,
        ignore_alpha = 0.1,
        dim_around = false,
        animation = "popin 94%",
    })
end

-- Optional: apply QuickShellUA synced animations if enabled in Settings -> Animations
do
    local cfg = os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")
    pcall(dofile, cfg .. "/hypr/quickshellua-animations.lua")
end
