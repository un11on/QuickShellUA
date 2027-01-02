#!/usr/bin/env python3
"""
Fast mtime-cached Hyprland keybind parser for QuickShellUA HotkeyCheatsheet.

Supports both:
  - Hyprland 0.57+ Lua configs (`hyprland.lua` + `dofile` / `require` includes)
  - Classic Hyprland 0.45-0.56 configs (`hyprland.conf` + `source = ...` includes)

Merges built-in QuickShellUA shortcuts, normalizes key badges, groups into
6 clean categories, and outputs compact JSON on stdout. Zero background work.
"""

from __future__ import annotations

import glob
import json
import os
import re
import sys
from pathlib import Path
from typing import Any

CACHE_VERSION = 2

KEY_ALIASES: dict[str, str] = {
    "SUPER": "Super",
    "SUPER_L": "Super",
    "SUPER_R": "Super",
    "MOD": "Super",
    "MOD4": "Super",
    "SHIFT": "Shift",
    "SHIFT_L": "Shift",
    "CTRL": "Ctrl",
    "CONTROL": "Ctrl",
    "CONTROL_L": "Ctrl",
    "ALT": "Alt",
    "ALT_L": "Alt",
    "MOD1": "Alt",
    "RETURN": "Enter",
    "KP_ENTER": "Enter",
    "ESCAPE": "Esc",
    "SPACE": "Space",
    "TAB": "Tab",
    "BACKSPACE": "Bksp",
    "DELETE": "Del",
    "PRINT": "PrtSc",
    "LEFT": "←",
    "RIGHT": "→",
    "UP": "↑",
    "DOWN": "↓",
    "MOUSE:272": "LMB",
    "MOUSE:273": "RMB",
    "MOUSE:274": "MMB",
    "MOUSE:275": "MB4",
    "MOUSE:276": "MB5",
    "CODE:10": "1",
    "CODE:11": "2",
    "CODE:12": "3",
    "CODE:13": "4",
    "CODE:14": "5",
    "CODE:15": "6",
    "CODE:16": "7",
    "CODE:17": "8",
    "CODE:18": "9",
    "CODE:19": "0",
    "MOUSE_UP": "Wheel ↑",
    "MOUSE_DOWN": "Wheel ↓",
    "XF86AUDIORAISEVOLUME": "Vol +",
    "XF86AUDIOLOWERVOLUME": "Vol −",
    "XF86AUDIOMUTE": "Mute",
    "XF86AUDIOMICMUTE": "Mic Mute",
    "XF86AUDIOPLAY": "Play/Pause",
    "XF86AUDIONEXT": "Next",
    "XF86AUDIOPREV": "Prev",
    "XF86MONBRIGHTNESSUP": "Bri +",
    "XF86MONBRIGHTNESSDOWN": "Bri −",
}

MOD_ORDER = {"Super": 0, "Ctrl": 1, "Alt": 2, "Shift": 3}

BUILTIN_QSUA_BINDS: list[dict[str, Any]] = [
    {"keys": ["Super", "C"], "desc": "Clipboard Manager", "cmd": "quickshell ipc call clipboard toggle", "category": "quickshell"},
    {"keys": ["Super", "D"], "desc": "App Launcher / Command Palette", "cmd": "quickshell ipc call palette toggle", "category": "quickshell"},
    {"keys": ["Super", "A"], "desc": "Wallpaper Studio", "cmd": "quickshell ipc call wallpaper toggle", "category": "quickshell"},
    {"keys": ["Super", "S"], "desc": "Side Panel (Weather, Notes, Timer, QR / Dev)", "cmd": "quickshell ipc call sidebar toggle", "category": "quickshell"},
    {"keys": ["Super", "Z"], "desc": "Control Center", "cmd": "quickshell ipc call dashboard toggle", "category": "quickshell"},
    {"keys": ["Super", "X"], "desc": "Toggle Desktop Icons", "cmd": "quickshell ipc call desktopicons toggle", "category": "quickshell"},
    {"keys": ["Super", "L"], "desc": "Lock Screen", "cmd": "quickshell ipc call lock lock", "category": "quickshell"},
    {"keys": ["Super", "Esc"], "desc": "Power Menu", "cmd": "quickshell ipc call power toggle", "category": "quickshell"},
    {"keys": ["Super", "F1"], "desc": "Hotkey Cheatsheet", "cmd": "quickshell ipc call cheatsheet toggle", "category": "quickshell"},
    {"keys": ["Super", "1..0"], "desc": "Switch Workspace 1..10", "cmd": "workspace 1..10", "category": "workspaces"},
    {"keys": ["Super", "Shift", "1..0"], "desc": "Move Window to Workspace 1..10", "cmd": "movetoworkspace 1..10", "category": "workspaces"},
    {"keys": ["Super", "Tab"], "desc": "Next Workspace", "cmd": "workspace e+1", "category": "workspaces"},
    {"keys": ["Super", "Shift", "Tab"], "desc": "Previous Workspace", "cmd": "workspace e-1", "category": "workspaces"},
    {"keys": ["Alt", "Tab"], "desc": "Next Workspace", "cmd": "workspace e+1", "category": "workspaces"},
    {"keys": ["Alt", "Shift", "Tab"], "desc": "Previous Workspace", "cmd": "workspace e-1", "category": "workspaces"},
    {"keys": ["Super", "Shift", "S"], "desc": "Screenshot Region (Shot Studio)", "cmd": "quickshell ipc call shot open region", "category": "screenshots"},
    {"keys": ["PrtSc"], "desc": "Screenshot Region", "cmd": "quickshell ipc call shot open region", "category": "screenshots"},
    {"keys": ["Shift", "PrtSc"], "desc": "Screenshot Full Screen", "cmd": "quickshell ipc call shot open screen", "category": "screenshots"},
    {"keys": ["Super", "Shift", "C"], "desc": "Color Picker", "cmd": "quickshell ipc call shot open picker", "category": "screenshots"},
    {"keys": ["Super", "Shift", "Q"], "desc": "QR Code Scanner", "cmd": "quickshell ipc call shot open qr", "category": "screenshots"},
    {"keys": ["Super", "Shift", "R"], "desc": "Toggle Screen Recording", "cmd": "quickshell ipc call record toggle", "category": "screenshots"},
]


def xdg_config_root() -> Path:
    xdg = os.environ.get("XDG_CONFIG_HOME", "").strip()
    if xdg:
        return Path(xdg)
    return Path.home() / ".config"


def hypr_config_dir() -> Path:
    return xdg_config_root() / "hypr"


def niri_config_file() -> Path:
    return xdg_config_root() / "niri" / "config.kdl"


def sway_config_file() -> Path:
    return xdg_config_root() / "sway" / "config"


def cache_file_path() -> Path:
    xdg = os.environ.get("XDG_CACHE_HOME", "").strip()
    base = Path(xdg) if xdg else (Path.home() / ".cache")
    return base / "quickshellua" / "keybinds-cache.json"


def norm_key_token(raw: str) -> str:
    tok = raw.strip()
    if not tok:
        return ""
    up = tok.upper()
    if up in KEY_ALIASES:
        return KEY_ALIASES[up]
    if len(tok) == 1:
        return tok.upper()
    if re.fullmatch(r"f\d{1,2}", tok, re.IGNORECASE):
        return tok.upper()
    return tok[0].upper() + tok[1:]


def split_combo(raw: str) -> list[str]:
    parts = [norm_key_token(p) for p in re.split(r"\s*\+\s*|\s+", raw.strip()) if p.strip()]
    parts = [p for p in parts if p]
    if len(parts) <= 1:
        return parts
    mods = [p for p in parts[:-1] if p in MOD_ORDER]
    others = [p for p in parts[:-1] if p not in MOD_ORDER]
    mods.sort(key=lambda m: MOD_ORDER[m])
    # Deduplicate modifiers preserving order
    seen: set[str] = set()
    uniq_mods: list[str] = []
    for m in mods:
        if m not in seen:
            seen.add(m)
            uniq_mods.append(m)
    return uniq_mods + others + [parts[-1]]


def classify_bind(keys: list[str], cmd: str) -> tuple[str, str]:
    low = cmd.lower()
    combo_low = " ".join(keys).lower()

    if any(k in low for k in ("shot-", "shot open", "grim", "slurp", "screenshot", "shot-picker", "shot-qr", "color-picker")):
        return "screenshots", describe_cmd(cmd)
    if any(k in low for k in ("quickshell", "qsua", "palette", "clipboard", "sidebar", "wallpaper", "magnifier", "cheatsheet", "pie", "osd", "scratchpad", "dock")):
        return "quickshell", describe_cmd(cmd)
    if any(k in low for k in ("workspace", "movetoworkspace", "togglespecial", "special:")):
        return "workspaces", describe_cmd(cmd)
    if any(k in low for k in ("wpctl", "pactl", "playerctl", "volume", "brightness", "audio", "mute", "xf86audio", "xf86mon")) or any(
        k in combo_low for k in ("vol ", "mute", "play/pause", "bri ", "next", "prev")
    ):
        return "media", describe_cmd(cmd)
    if any(k in low for k in ("window", "killactive", "close", "focus", "float", "fullscreen", "resize", "movewindow", "swap", "pin", "switcher", "pseudo", "split")):
        return "windows", describe_cmd(cmd)
    return "other", describe_cmd(cmd)


def describe_cmd(cmd: str) -> str:
    c = " ".join(cmd.strip().split())
    low = c.lower()
    mappings = [
        ("palette-toggle", "Command Palette / App Launcher"),
        ("wallpaper-picker", "Wallpaper Picker"),
        ("shot-region", "Screenshot Region"),
        ("shot-screen", "Screenshot Full Screen"),
        ("shot-picker", "Color Picker"),
        ("shot-qr", "QR Code Scanner"),
        ("switcher-next", "Next Window (Alt+Tab)"),
        ("switcher-prev", "Previous Window"),
        ("clipboard toggle", "Clipboard Manager"),
        ("sidebar toggle", "Side Panel"),
        ("cheatsheet toggle", "Hotkey Cheatsheet"),
        ("pie toggle", "Radial Pie Menu"),
        ("magnifier zoomin", "Magnifier Zoom In"),
        ("magnifier zoomout", "Magnifier Zoom Out"),
        ("magnifier reset", "Magnifier Reset"),
        ("hyprlock", "Lock Screen"),
        ("window.close", "Close Window"),
        ("killactive", "Close Window"),
        ("window.float", "Toggle Floating"),
        ("togglefloating", "Toggle Floating"),
        ("window.fullscreen", "Toggle Fullscreen"),
        ("fullscreen", "Toggle Fullscreen"),
        ("window.move", "Move Window"),
        ("window.drag", "Drag Window"),
        ("window.resize", "Resize Window"),
        ("window.pin", "Pin Window"),
        ("dsp.focus({workspace", "Switch Workspace"),
        ("dsp.focus({direction", "Focus Direction"),
        ("toggle_special", "Toggle Special Workspace"),
        ("togglespecialworkspace", "Toggle Special Workspace"),
        ("movetoworkspace", "Move Window to Workspace"),
        ("workspace ", "Switch Workspace"),
    ]
    for needle, label in mappings:
        if needle in low:
            if needle == "dsp.focus({direction":
                m = re.search(r'direction\s*=\s*["\'](\w+)["\']', low)
                if m:
                    return f"Focus {m.group(1).capitalize()}"
            return label
    # Clean exec command fallback (preserve nested quotes of the other kind)
    m_exec = re.search(r'(?:exec_cmd|exec_raw)\(\s*(?:"([^"]+)"|\'([^\']+)\')', c)
    if m_exec:
        inner = (m_exec.group(1) or m_exec.group(2) or "").strip()
        if "quickshell" in inner.lower() and "lock" in inner.lower():
            return "Lock Screen"
        return inner[:64]
    if low.startswith("exec,") or low.startswith("exec "):
        return c[5:].strip()[:64]
    return c[:64]


def collect_lua_files(entry: Path) -> list[Path]:
    visited: list[Path] = []
    seen: set[Path] = set()
    queue = [entry]
    home = str(Path.home())
    xdg_cfg = os.environ.get("XDG_CONFIG_HOME", str(Path.home() / ".config"))
    while queue:
        cur = queue.pop(0)
        try:
            real = cur.resolve()
        except OSError:
            continue
        if real in seen or not real.is_file():
            continue
        seen.add(real)
        visited.append(real)
        try:
            txt = real.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for m in re.finditer(r'dofile\s*\(\s*["\']([^"\']+\.lua)["\']\s*\)', txt):
            raw = m.group(1).replace("~", home).replace("$HOME", home).replace("$XDG_CONFIG_HOME", xdg_cfg)
            p = Path(raw) if os.path.isabs(raw) else (real.parent / raw)
            if p.is_file():
                queue.append(p)
        for m in re.finditer(r'dofile\s*\([^)]*["\'](/[^"\']+\.lua)["\']', txt):
            rel = m.group(1).lstrip("/")
            cand = Path(xdg_cfg) / rel
            if cand.is_file():
                queue.append(cand)
    return visited


def strip_lua_comments(text: str) -> str:
    out_lines = []
    for ln in text.splitlines():
        in_str = ""
        esc = False
        cut = len(ln)
        for i, ch in enumerate(ln):
            if esc:
                esc = False
                continue
            if in_str:
                if ch == "\\":
                    esc = True
                elif ch == in_str:
                    in_str = ""
            else:
                if ch in ('"', "'"):
                    in_str = ch
                elif ch == "-" and i + 1 < len(ln) and ln[i + 1] == "-":
                    cut = i
                    break
        out_lines.append(ln[:cut])
    return "\n".join(out_lines)


def parse_lua_binds(files: list[Path]) -> list[dict[str, Any]]:
    binds: list[dict[str, Any]] = []
    for fp in files:
        try:
            raw = fp.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        clean = strip_lua_comments(raw)
        # Detect `for i = 1, N do` loop ranges for compact `Super + 1..N`
        loop_max: dict[str, int] = {}
        for lm in re.finditer(r"\bfor\s+(\w+)\s*=\s*(\d+)\s*,\s*(\d+)\s+do\b", clean):
            loop_max[lm.group(1)] = int(lm.group(3))

        # Scan balanced `hl.bind*(...)` calls
        for m in re.finditer(r"\b(?:hl\.)?bind(?:_[a-z]+)?\s*\(", clean):
            start = m.end()
            depth = 1
            in_str = ""
            esc = False
            i = start
            while i < len(clean) and depth > 0:
                ch = clean[i]
                if esc:
                    esc = False
                elif in_str:
                    if ch == "\\":
                        esc = True
                    elif ch == in_str:
                        in_str = ""
                else:
                    if ch in ('"', "'"):
                        in_str = ch
                    elif ch == "(":
                        depth += 1
                    elif ch == ")":
                        depth -= 1
                i += 1
            if depth != 0:
                continue
            args_str = clean[start : i - 1].strip()
            # Split top-level first comma: key_expr , action_expr
            comma_pos = -1
            d = 0
            in_s = ""
            e2 = False
            for idx, ch in enumerate(args_str):
                if e2:
                    e2 = False
                    continue
                if in_s:
                    if ch == "\\":
                        e2 = True
                    elif ch == in_s:
                        in_s = ""
                else:
                    if ch in ('"', "'"):
                        in_s = ch
                    elif ch in "({[":
                        d += 1
                    elif ch in ")}]":
                        d -= 1
                    elif ch == "," and d == 0:
                        comma_pos = idx
                        break
            if comma_pos < 0:
                continue
            key_expr = args_str[:comma_pos].strip()
            act_expr = " ".join(args_str[comma_pos + 1 :].split())
            if not act_expr:
                continue

            # Pattern 1: plain quoted string "SUPER + D"
            km = re.fullmatch(r'["\']([^"\']+)["\']', key_expr)
            if km:
                keys = split_combo(km.group(1))
            else:
                # Pattern 2: concatenated loop key `"SUPER + " .. i`
                cm = re.fullmatch(r'["\']([^"\']+)["\']\s*\.\.\s*(\w+)', key_expr)
                if cm:
                    var = cm.group(2)
                    hi = loop_max.get(var, 9)
                    keys = split_combo(f"{cm.group(1)} 1..{hi}")
                else:
                    continue
            if not keys:
                continue
            cat, desc = classify_bind(keys, act_expr)
            binds.append({"keys": keys, "desc": desc, "cmd": act_expr[:120], "category": cat})
    return binds


def collect_conf_files(entry: Path) -> list[Path]:
    visited: list[Path] = []
    seen: set[Path] = set()
    queue = [entry]
    home = str(Path.home())
    xdg_cfg = os.environ.get("XDG_CONFIG_HOME", str(Path.home() / ".config"))
    while queue:
        cur = queue.pop(0)
        try:
            real = cur.resolve()
        except OSError:
            continue
        if real in seen or not real.is_file():
            continue
        seen.add(real)
        visited.append(real)
        try:
            txt = real.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for ln in txt.splitlines():
            s = ln.strip()
            if s.startswith("#") or not s:
                continue
            sm = re.match(r"^source\s*=\s*(.+)$", s)
            if sm:
                pat = sm.group(1).strip().replace("~", home).replace("$HOME", home).replace("$XDG_CONFIG_HOME", xdg_cfg)
                if not os.path.isabs(pat):
                    pat = str(real.parent / pat)
                for match in sorted(glob.glob(pat)):
                    queue.append(Path(match))
    return visited


def parse_conf_binds(files: list[Path]) -> list[dict[str, Any]]:
    variables: dict[str, str] = {"mainMod": "SUPER"}
    binds: list[dict[str, Any]] = []
    for fp in files:
        try:
            lines = fp.read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError:
            continue
        for raw_ln in lines:
            ln = raw_ln.split("#", 1)[0].strip()
            if not ln:
                continue
            vm = re.match(r"^\$(\w+)\s*=\s*(.+)$", ln)
            if vm:
                variables[vm.group(1)] = vm.group(2).strip()
                continue
            bm = re.match(r"^(bind[a-z]*)\s*=\s*(.+)$", ln)
            if not bm:
                continue
            kind = bm.group(1).lower()
            rhs = bm.group(2)
            for k, v in variables.items():
                rhs = rhs.replace("$" + k, v)
            parts = [p.strip() for p in rhs.split(",")]
            if len(parts) < 3:
                continue
            mods, key = parts[0], parts[1]
            if kind == "bindd" and len(parts) >= 4:
                explicit_desc = parts[2]
                cmd = ", ".join(parts[3:]).strip()
            else:
                explicit_desc = ""
                cmd = ", ".join(parts[2:]).strip()
            combo_raw = (mods + " " + key).strip() if mods else key
            keys = split_combo(combo_raw)
            if not keys:
                continue
            cat, auto_desc = classify_bind(keys, cmd)
            binds.append({
                "keys": keys,
                "desc": explicit_desc or auto_desc,
                "cmd": cmd[:120],
                "category": cat,
            })
    return binds


def parse_niri_binds(files: list[Path]) -> list[dict[str, Any]]:
    """Parse `binds { ... }` entries from Niri KDL configs."""
    binds: list[dict[str, Any]] = []
    for path in files:
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        lines = text.splitlines()
        in_binds = False
        brace_depth = 0
        i = 0
        while i < len(lines):
            raw_line = lines[i]
            # Strip // line comments outside quotes
            clean = re.sub(r'//.*$', '', raw_line).strip()
            if not clean:
                i += 1
                continue
            if not in_binds:
                if re.match(r'^binds\s*\{', clean):
                    in_binds = True
                    brace_depth = clean.count("{") - clean.count("}")
                    if brace_depth <= 0:
                        in_binds = False
                i += 1
                continue

            # Track closing of binds { ... }
            opens = clean.count("{")
            closes = clean.count("}")
            if brace_depth + opens - closes <= 0 and not re.match(r'^[A-Za-z0-9_+:-]+\b', clean):
                in_binds = False
                brace_depth = 0
                i += 1
                continue

            # Match binding line: `Mod+D hotkey-overlay-title="..." { spawn ...; }`
            m = re.match(r'^([A-Za-z0-9_+-]+)\b(.*?)\{(.*)$', clean)
            if m:
                combo_raw = m.group(1)
                attrs = m.group(2)
                body_parts = [m.group(3)]
                entry_depth = 1 + m.group(3).count("{") - m.group(3).count("}")
                while entry_depth > 0 and i + 1 < len(lines):
                    i += 1
                    nxt = re.sub(r'//.*$', '', lines[i]).strip()
                    body_parts.append(nxt)
                    entry_depth += nxt.count("{") - nxt.count("}")
                body = " ".join(body_parts)
                # Strip trailing closing brace
                body = re.sub(r'\}\s*$', '', body).strip().rstrip(";").strip()
                desc_m = re.search(r'hotkey-overlay-title\s*=\s*"([^"]*)"', attrs)
                explicit_desc = desc_m.group(1).strip() if desc_m else ""
                # Normalize `spawn "a" "b"` to readable command string
                cmd = body
                spawn_m = re.match(r'^spawn(?:-sh)?\s+(.*)$', body)
                if spawn_m:
                    tokens = re.findall(r'"([^"]*)"', spawn_m.group(1))
                    if tokens:
                        cmd = " ".join(tokens)
                keys = split_combo(combo_raw)
                if keys:
                    cat, auto_desc = classify_bind(keys, cmd)
                    binds.append({
                        "keys": keys,
                        "desc": explicit_desc or auto_desc,
                        "cmd": cmd[:120],
                        "category": cat,
                    })
            else:
                brace_depth += opens - closes
                if brace_depth <= 0:
                    in_binds = False
            i += 1
    return binds


def collect_sway_files(main_file: Path) -> list[Path]:
    """Collect sway config and all `include` files (supports globs)."""
    result: list[Path] = []
    seen: set[Path] = set()

    def walk(path: Path) -> None:
        try:
            resolved = path.resolve()
        except OSError:
            return
        if resolved in seen or not resolved.is_file():
            return
        seen.add(resolved)
        result.append(resolved)
        try:
            text = resolved.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            return
        for line in text.splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            m = re.match(r'^include\s+(.+)$', stripped)
            if not m:
                continue
            pat = m.group(1).strip().strip('"').strip("'")
            pat = os.path.expandvars(os.path.expanduser(pat))
            if not os.path.isabs(pat):
                pat = str(resolved.parent / pat)
            for matched in sorted(glob.glob(pat)):
                walk(Path(matched))

    walk(main_file)
    return result


def parse_sway_binds(files: list[Path]) -> list[dict[str, Any]]:
    """Parse `set $var ...` and `bindsym` directives from Sway configs."""
    variables: dict[str, str] = {}
    raw_lines: list[str] = []
    for path in files:
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        for line in text.splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            m_set = re.match(r'^set\s+(\$[A-Za-z0-9_]+)\s+(.+)$', stripped)
            if m_set:
                variables[m_set.group(1)] = m_set.group(2).strip()
            else:
                raw_lines.append(stripped)

    def expand_vars(s: str) -> str:
        # Sort longest variable names first to avoid prefix collisions
        for k in sorted(variables.keys(), key=len, reverse=True):
            s = s.replace(k, variables[k])
        return s

    binds: list[dict[str, Any]] = []
    for line in raw_lines:
        m = re.match(r'^bindsym\s+(.+)$', line)
        if not m:
            continue
        rest = m.group(1).strip()
        # Strip optional flags like --locked, --release, --to-code, --no-repeat, --inhibited
        while rest.startswith("--"):
            parts = rest.split(None, 1)
            if len(parts) < 2:
                rest = ""
                break
            rest = parts[1].strip()
        if not rest:
            continue
        parts = rest.split(None, 1)
        if len(parts) < 2:
            continue
        combo_raw = expand_vars(parts[0])
        cmd = expand_vars(parts[1]).strip()
        keys = split_combo(combo_raw)
        if not keys:
            continue
        cat, auto_desc = classify_bind(keys, cmd)
        binds.append({
            "keys": keys,
            "desc": auto_desc,
            "cmd": cmd[:120],
            "category": cat,
        })
    return binds


def _detect_active_config() -> tuple[str, list[Path], str]:
    override = os.environ.get("QSUA_COMPOSITOR", "").strip().lower()
    has_hypr = bool(os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "").strip())
    has_niri = bool(os.environ.get("NIRI_SOCKET", "").strip())
    has_sway = bool(os.environ.get("SWAYSOCK", "").strip())

    cfg_dir = hypr_config_dir()
    lua_main = cfg_dir / "hyprland.lua"
    conf_main = cfg_dir / "hyprland.conf"
    niri_main = niri_config_file()
    sway_main = sway_config_file()

    def try_hypr() -> tuple[str, list[Path], str] | None:
        if lua_main.is_file():
            return ("lua", collect_lua_files(lua_main), lua_main.name)
        if conf_main.is_file():
            return ("classic", collect_conf_files(conf_main), conf_main.name)
        return None

    def try_niri() -> tuple[str, list[Path], str] | None:
        if niri_main.is_file():
            return ("niri", [niri_main.resolve()], "niri/config.kdl")
        return None

    def try_sway() -> tuple[str, list[Path], str] | None:
        if sway_main.is_file():
            return ("sway", collect_sway_files(sway_main), "sway/config")
        return None

    order = []
    if override in ("niri",):
        order = [try_niri, try_hypr, try_sway]
    elif override in ("sway",):
        order = [try_sway, try_hypr, try_niri]
    elif override in ("hyprland", "hypr"):
        order = [try_hypr, try_niri, try_sway]
    elif has_niri and not has_hypr:
        order = [try_niri, try_sway, try_hypr]
    elif has_sway and not has_hypr:
        order = [try_sway, try_niri, try_hypr]
    else:
        order = [try_hypr, try_niri, try_sway]

    for fn in order:
        res = fn()
        if res is not None:
            return res
    return ("none", [], "")


def build_result() -> dict[str, Any]:
    mode, files, main_name = _detect_active_config()

    sig = []
    for f in files:
        try:
            st = f.stat()
            sig.append([str(f), st.st_mtime_ns, st.st_size])
        except OSError:
            pass

    cpath = cache_file_path()
    try:
        if cpath.is_file():
            cached = json.loads(cpath.read_text(encoding="utf-8"))
            if cached.get("version") == CACHE_VERSION and cached.get("sig") == sig and cached.get("mode") == mode:
                out = cached["data"]
                out["cached"] = True
                return out
    except (OSError, ValueError, KeyError, TypeError):
        pass

    if mode == "lua":
        parsed = parse_lua_binds(files)
    elif mode == "classic":
        parsed = parse_conf_binds(files)
    elif mode == "niri":
        parsed = parse_niri_binds(files)
    elif mode == "sway":
        parsed = parse_sway_binds(files)
    else:
        parsed = []

    # Merge parsed binds + built-in QuickShellUA binds (dedup by combo)
    merged: list[dict[str, Any]] = []
    seen_combos: set[str] = set()
    for item in parsed + BUILTIN_QSUA_BINDS:
        keys = item["keys"]
        combo = " + ".join(keys)
        ckey = combo.lower()
        if ckey in seen_combos:
            continue
        seen_combos.add(ckey)
        merged.append({
            "keys": keys,
            "combo": combo,
            "desc": item["desc"],
            "cmd": item["cmd"],
            "category": item["category"],
        })

    order = ["quickshell", "windows", "workspaces", "media", "screenshots", "other"]
    buckets: dict[str, list[dict[str, Any]]] = {cid: [] for cid in order}
    for entry in merged:
        cid = entry["category"] if entry["category"] in buckets else "other"
        buckets[cid].append({
            "keys": entry["keys"],
            "combo": entry["combo"],
            "desc": entry["desc"],
            "cmd": entry["cmd"],
        })

    categories = [{"id": cid, "items": buckets[cid]} for cid in order if buckets[cid]]
    data = {
        "ok": True,
        "mode": mode,
        "configFile": main_name,
        "cached": False,
        "total": len(merged),
        "categories": categories,
    }

    try:
        cpath.parent.mkdir(parents=True, exist_ok=True)
        tmp = cpath.with_suffix(".tmp")
        tmp.write_text(
            json.dumps({"version": CACHE_VERSION, "mode": mode, "sig": sig, "data": data}, ensure_ascii=False),
            encoding="utf-8",
        )
        os.replace(tmp, cpath)
    except OSError:
        pass

    return data


if __name__ == "__main__":
    print(json.dumps(build_result(), ensure_ascii=False))
