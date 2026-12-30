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

CACHE_VERSION = 1

KEY_ALIASES: dict[str, str] = {
    "SUPER": "Super",
    "SUPER_L": "Super",
    "SUPER_R": "Super",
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
    {"keys": ["Super", "D"], "desc": "Command Palette / App Launcher", "cmd": "quickshell:palette-toggle", "category": "quickshell"},
    {"keys": ["Super", "S"], "desc": "Side Panel (AI, Weather, Notes, Timer, Dev/QR)", "cmd": "quickshell ipc call sidebar toggle", "category": "quickshell"},
    {"keys": ["Super", "C"], "desc": "Clipboard Manager", "cmd": "quickshell ipc call clipboard toggle", "category": "quickshell"},
    {"keys": ["Super", "A"], "desc": "Wallpaper Picker", "cmd": "quickshell:wallpaper-picker", "category": "quickshell"},
    {"keys": ["Super", "F1"], "desc": "Hotkey Cheatsheet", "cmd": "quickshell ipc call cheatsheet toggle", "category": "quickshell"},
    {"keys": ["Super", "Tab"], "desc": "Radial Pie Menu", "cmd": "quickshell ipc call pie toggle", "category": "quickshell"},
    {"keys": ["Alt", "Tab"], "desc": "Window Switcher (MRU)", "cmd": "quickshell:switcher-next", "category": "windows"},
    {"keys": ["Super", "Shift", "S"], "desc": "Screenshot Region (Shot Studio)", "cmd": "quickshell:shot-region", "category": "screenshots"},
    {"keys": ["PrtSc"], "desc": "Screenshot Region", "cmd": "quickshell:shot-region", "category": "screenshots"},
    {"keys": ["Shift", "PrtSc"], "desc": "Screenshot Full Screen", "cmd": "quickshell:shot-screen", "category": "screenshots"},
    {"keys": ["Super", "Shift", "C"], "desc": "Color Picker", "cmd": "quickshell:shot-picker", "category": "screenshots"},
    {"keys": ["Super", "Shift", "Q"], "desc": "QR Code Scanner", "cmd": "quickshell:shot-qr", "category": "screenshots"},
]


def hypr_config_dir() -> Path:
    xdg = os.environ.get("XDG_CONFIG_HOME", "").strip()
    if xdg:
        return Path(xdg) / "hypr"
    return Path.home() / ".config" / "hypr"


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

    if any(k in low for k in ("shot-", "grim", "slurp", "screenshot", "shot-picker", "shot-qr", "color-picker")):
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


def build_result() -> dict[str, Any]:
    cfg_dir = hypr_config_dir()
    lua_main = cfg_dir / "hyprland.lua"
    conf_main = cfg_dir / "hyprland.conf"

    if lua_main.is_file():
        mode = "lua"
        files = collect_lua_files(lua_main)
        main_name = lua_main.name
    elif conf_main.is_file():
        mode = "classic"
        files = collect_conf_files(conf_main)
        main_name = conf_main.name
    else:
        mode = "none"
        files = []
        main_name = ""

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

    parsed = parse_lua_binds(files) if mode == "lua" else (parse_conf_binds(files) if mode == "classic" else [])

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
