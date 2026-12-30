#!/usr/bin/env python3
"""
QuickShellUA Portable Profile Export & Import (.qsua-profile).

Security invariants:
1. NEVER reads or writes ai_secrets.json, caches, clipboard, or notifications.
2. Strict allowlist of visual/layout sections only:
   - TopBar layout & style (Panel)
   - Active desktop widgets (widgets.json, sanitized of personal paths/text/coords)
   - Custom user themes ("Мої"), active palette, gradients & winter atmosphere
   - UI font preset (Typography.fontPreset)
   - Animation preset & curve multipliers (Animations)
3. Fail-closed scrubber & assertion ensures ZERO secrets, API keys, tokens,
   passwords, or absolute user paths (/home/..., $HOME, $USER) ever enter output.
4. Strict JSON schema validation (schemaVersion == 1) on import.
"""

from __future__ import annotations

import datetime as dt
import getpass
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
SHELL_DIR = SCRIPT_DIR.parent


def _is_immutable_shell(shell_dir: Path) -> bool:
    flag = os.environ.get("QSUA_IMMUTABLE", "").strip().lower()
    if flag in ("1", "true"):
        return True
    s = str(shell_dir)
    return s.startswith("/nix/store/") or s.startswith("/usr/")


def resolve_config_dir() -> Path:
    override = os.environ.get("QSUA_CONFIG_DIR", "").strip()
    if override:
        return Path(override).expanduser()
    if not _is_immutable_shell(SHELL_DIR):
        return SHELL_DIR
    xdg_cfg = os.environ.get("XDG_CONFIG_HOME", "").strip()
    base = Path(xdg_cfg).expanduser() if xdg_cfg else (Path.home() / ".config")
    return base / "quickshellua"


def resolve_state_dir() -> Path:
    override = os.environ.get("QSUA_STATE_DIR", "").strip()
    if override:
        return Path(override).expanduser()
    if not _is_immutable_shell(SHELL_DIR):
        cfg_override = os.environ.get("QSUA_CONFIG_DIR", "").strip()
        return Path(cfg_override).expanduser() if cfg_override else SHELL_DIR
    xdg_state = os.environ.get("XDG_STATE_HOME", "").strip()
    base = Path(xdg_state).expanduser() if xdg_state else (Path.home() / ".local" / "state")
    return base / "quickshellua"


SETTINGS_PATH = resolve_config_dir() / "settings.json"
WIDGETS_PATH = resolve_state_dir() / "widgets.json"
VERSION_PATH = SHELL_DIR / "VERSION"

MAX_PROFILE_BYTES = 2 * 1024 * 1024
PROFILE_FORMAT = "quickshellua-profile"
SCHEMA_VERSION = 1

HEX_RE = re.compile(r"^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$")
SECRET_KEY_RE = re.compile(
    r"(secret|token|api[_-]?key|password|passwd|credential|auth|cookie|private|session|bearer)",
    re.IGNORECASE,
)
PATH_KEY_RE = re.compile(
    r"(path|folder|dir|directory|file|latitude|longitude)",
    re.IGNORECASE,
)
SECRET_VAL_RE = re.compile(
    r"(sk-[A-Za-z0-9]{16,}|AIza[0-9A-Za-z_-]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|glpat-[A-Za-z0-9_-]{16,}|xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|Bearer\s+[A-Za-z0-9._-]+|ai_secrets)",
    re.IGNORECASE,
)
FORBIDDEN_PATH_PREFIXES = ("/home/", "/var/home/", "/root/", "/Users/", "/run/user/", "~/")

VALID_FONT_PRESETS = {
    "clean",
    "bold_ui",
    "serif_bold",
    "expressive",
    "mono",
    "mono_bold",
    "serif_clean",
    "condensed",
    "soft_ui",
    "expressive_bold",
}

VALID_ANIM_PRESETS = {
    "snappy",
    "smooth",
    "bouncy",
    "minimal",
    "cinematic",
    "custom",
}

PANEL_SCALAR_SPECS: dict[str, tuple[type, Any]] = {
    "height": (int, (24, 96)),
    "margin": (int, (0, 64)),
    "marginTop": (int, (0, 64)),
    "marginLeft": (int, (0, 64)),
    "marginRight": (int, (0, 64)),
    "radius": (int, (0, 48)),
    "islandRadius": (int, (0, 48)),
    "background": (bool, None),
    "barStyle": (str, {"islands", "solid"}),
    "blockSpacing": (int, (0, 48)),
    "islandPadH": (int, (0, 48)),
    "islandSpacing": (int, (0, 48)),
    "maxWidth": (int, (0, 10000)),
    "density": (str, {"compact", "normal", "comfortable"}),
    "position": (str, {"top", "bottom", "left", "right"}),
    "autoHide": (bool, None),
    "autoHideDelay": (int, (0, 5000)),
    "autoHideShowDelay": (int, (0, 5000)),
    "autoHideEdgeZone": (int, (1, 64)),
    "preset": (str, None),
    "workspaceStyle": (str, {"smart", "dots", "segments", "blocks", "bars"}),
    "shadow": (bool, None),
    "blur": (bool, None),
    "autoContrast": (bool, None),
}

THEME_COLOR_KEYS = (
    "background",
    "surface",
    "accent",
    "secondaryAccent",
    "text",
    "secondaryText",
    "border",
    "success",
    "warning",
    "error",
    "gradientColor1",
    "gradientColor2",
)

THEME_SCALAR_SPECS: dict[str, tuple[type, Any]] = {
    "opacity": (float, (0.1, 1.0)),
    "gradientEnabled": (bool, None),
    "gradientDirection": (str, {"horizontal", "vertical", "diagonal"}),
    "gradientIntensity": (float, (0.0, 2.0)),
    "gradientApplyBg": (bool, None),
    "gradientApplySurf": (bool, None),
    "activeTheme": (str, None),
    "effectsEnabled": (bool, None),
    "effectsAutoMode": (bool, None),
    "effectsIntensity": (float, (0.0, 2.0)),
    "effectsSpeed": (float, (0.1, 3.0)),
    "effectsParticleCount": (int, (0, 200)),
    "effectsPerformanceMode": (bool, None),
    "desktopSnowfall": (bool, None),
    "winterGarland": (bool, None),
}

WINTER_SPECS: dict[str, tuple[type, Any]] = {
    "enabled": (bool, None),
    "preset": (str, {"gentle", "festive", "max", "custom", "polar", "aurora", "frost"}),
    "intensity": (str, {"gentle", "festive", "max"}),
    "intensityScale": (float, (0.2, 1.0)),
    "particleMode": (str, {"snow", "rain", "sakura", "fireflies"}),
    "snowfall": (bool, None),
    "snowDensity": (float, (0.1, 1.5)),
    "snowSpeed": (float, (0.25, 2.2)),
    "frostGlass": (bool, None),
    "winterBokeh": (bool, None),
    "garland": (bool, None),
    "garlandPalette": (str, {"classic", "theme", "icy"}),
    "aurora": (bool, None),
    "winterMood": (bool, None),
    "winterMoodPreset": (str, {"arctic_night", "frost_dawn", "cozy_evening"}),
    "winterBaubles": (bool, None),
    "winterFestiveDecor": (bool, None),
    "winterBarDecor": (bool, None),
}
LEGACY_IGNORED_WINTER_KEYS: set[str] = {"snowmen", "frostCaps", "icicles"}

ANIMATION_SPECS: dict[str, tuple[type, Any]] = {
    "enabled": (bool, None),
    "preset": (str, VALID_ANIM_PRESETS),
    "syncHyprland": (bool, None),
    "duration": (int, (0, 2000)),
    "springEnabled": (bool, None),
    "springStiffness": (int, (10, 1000)),
    "springDamping": (int, (1, 200)),
    "overshoot": (float, (0.5, 2.0)),
    "window": (float, (0.0, 4.0)),
    "popup": (float, (0.0, 4.0)),
    "element": (float, (0.0, 4.0)),
    "tab": (float, (0.0, 4.0)),
    "hover": (float, (0.0, 4.0)),
    "panel": (float, (0.0, 4.0)),
}

DOCK_SCALAR_SPECS: dict[str, tuple[type, Any]] = {
    "enabled": (bool, None),
    "visibilityMode": (str, {"autohide", "dodge", "always"}),
    "monitorMode": (str, {"active", "primary", "all"}),
    "style": (str, {"floating", "attached"}),
    "iconSize": (int, (32, 56)),
    "bottomMargin": (int, (0, 20)),
    "magnificationEnabled": (bool, None),
    "magnificationScale": (float, (1.0, 1.45)),
    "showRunningApps": (bool, None),
    "showLauncherButton": (bool, None),
    "showIndicators": (bool, None),
}

PIE_MENU_SCALAR_SPECS: dict[str, tuple[type, Any]] = {
    "enabled": (bool, None),
    "radius": (int, (72, 180)),
    "deadZone": (int, (12, 64)),
    "triggerOnRelease": (bool, None),
}

PIE_MENU_ALLOWED_ACTIONS = {
    "launcher",
    "record",
    "screenshot",
    "clipboard",
    "cheatsheet",
    "dashboard",
    "wallpaper",
    "sidebar",
    "power",
    "lock",
}

SCREEN_RECORD_SCALAR_SPECS: dict[str, tuple[type, Any]] = {
    "fps": (int, (30, 60)),
    "recordAudio": (bool, None),
    "recordMic": (bool, None),
    "captureMode": (str, {"screen", "region"}),
    "backend": (str, {"auto", "gpu-screen-recorder", "wf-recorder"}),
    "showKeystrokes": (bool, None),
}

PALETTE_SCALAR_SPECS: dict[str, tuple[type, Any]] = {
    "autoExtract": (bool, None),
    "harmony": (str, {"calm", "vibrant", "monochrome", "contrast"}),
    "syncKitty": (bool, None),
    "syncGtk": (bool, None),
}

DESKTOP_ICONS_SCALAR_SPECS: dict[str, tuple[type, Any]] = {
    "enabled": (bool, None),
    "iconSize": (str, {"compact", "normal", "large"}),
    "sortBy": (str, {"manual", "name", "date", "type", "size"}),
    "showHidden": (bool, None),
    "showThumbnails": (bool, None),
}


def emit_json(payload: dict[str, Any], exit_code: int = 0) -> None:
    print(json.dumps(payload, ensure_ascii=False))
    sys.exit(exit_code)


def read_app_version() -> str:
    if VERSION_PATH.is_file():
        line = VERSION_PATH.read_text(encoding="utf-8", errors="replace").splitlines()
        if line:
            return line[0].strip().lstrip("v") or "0.0.0"
    return "0.0.0"


def contains_personal_path_or_secret(val: str) -> bool:
    if not val:
        return False
    s = val.strip()
    for prefix in FORBIDDEN_PATH_PREFIXES:
        if prefix in s:
            return True
    home = str(Path.home())
    if home and home != "/" and home in s:
        return True
    user = getpass.getuser()
    if user and f"/{user}/" in s:
        return True
    if SECRET_VAL_RE.search(s):
        return True
    return False


def sanitize_scalar_by_spec(val: Any, spec: tuple[type, Any]) -> Any:
    expected_type, constraint = spec
    if expected_type is bool:
        if isinstance(val, bool):
            return val
        return None
    if expected_type is int:
        if isinstance(val, bool) or not isinstance(val, (int, float)):
            return None
        iv = int(round(val))
        if isinstance(constraint, tuple):
            lo, hi = constraint
            iv = max(lo, min(hi, iv))
        return iv
    if expected_type is float:
        if isinstance(val, bool) or not isinstance(val, (int, float)):
            return None
        fv = float(val)
        if isinstance(constraint, tuple):
            lo, hi = constraint
            fv = max(lo, min(hi, fv))
        return round(fv, 4)
    if expected_type is str:
        if not isinstance(val, str):
            return None
        sv = val.strip()[:120]
        if contains_personal_path_or_secret(sv):
            return None
        if isinstance(constraint, set) and sv not in constraint:
            return None
        return sv
    return None


def sanitize_panel_layout(layout: Any) -> dict[str, list[dict[str, Any]]]:
    clean_layout: dict[str, list[dict[str, Any]]] = {}
    if not isinstance(layout, dict):
        return clean_layout
    allowed_mod_keys = {
        "id",
        "size",
        "display",
        "showArt",
        "showArtist",
        "showTitle",
        "showControls",
        "maxTitleLength",
        "titleWidth",
        "coverSize",
    }
    for zone in ("left", "center", "right", "disabled"):
        items = layout.get(zone)
        if not isinstance(items, list):
            continue
        zone_out: list[dict[str, Any]] = []
        for mod in items[:32]:
            if not isinstance(mod, dict):
                continue
            mod_id = mod.get("id")
            if not isinstance(mod_id, str) or not re.match(r"^[a-zA-Z0-9_-]{1,40}$", mod_id):
                continue
            clean_mod: dict[str, Any] = {"id": mod_id}
            for k, v in mod.items():
                if k == "id" or k not in allowed_mod_keys:
                    continue
                if isinstance(v, bool):
                    clean_mod[k] = v
                elif isinstance(v, (int, float)) and not isinstance(v, bool):
                    clean_mod[k] = max(0, min(1000, int(round(v))))
                elif isinstance(v, str) and len(v) <= 32 and not contains_personal_path_or_secret(v):
                    clean_mod[k] = v
            zone_out.append(clean_mod)
        clean_layout[zone] = zone_out
    return clean_layout


def sanitize_dock(raw_dock: Any) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if not isinstance(raw_dock, dict):
        return out
    for k, spec in DOCK_SCALAR_SPECS.items():
        if k in raw_dock:
            sv = sanitize_scalar_by_spec(raw_dock[k], spec)
            if sv is not None:
                out[k] = sv
    raw_pins = raw_dock.get("pinnedApps")
    if isinstance(raw_pins, list):
        clean_pins: list[str] = []
        seen: set[str] = set()
        for item in raw_pins[:32]:
            if not isinstance(item, str):
                continue
            s = item.strip()
            if s.lower().endswith(".desktop"):
                s = s[:-8]
            if not s or len(s) > 128:
                continue
            if "/" in s or "\\" in s or "~" in s:
                continue
            if contains_personal_path_or_secret(s):
                continue
            low = s.lower()
            if low in seen:
                continue
            seen.add(low)
            clean_pins.append(s)
        out["pinnedApps"] = clean_pins
    return out


def sanitize_pie_menu(raw_pie: Any) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if not isinstance(raw_pie, dict):
        return out
    for k, spec in PIE_MENU_SCALAR_SPECS.items():
        if k in raw_pie:
            sv = sanitize_scalar_by_spec(raw_pie[k], spec)
            if sv is not None:
                out[k] = sv
    raw_actions = raw_pie.get("actions")
    if isinstance(raw_actions, list):
        clean_actions: list[dict[str, str]] = []
        seen_ids: set[str] = set()
        for item in raw_actions[:8]:
            if not isinstance(item, dict):
                continue
            aid = str(item.get("id") or "").strip()
            if not re.match(r"^[a-zA-Z0-9_-]{1,32}$", aid) or aid in seen_ids:
                continue
            act = str(item.get("action") or aid).strip()
            if act not in PIE_MENU_ALLOWED_ACTIONS:
                continue
            icon = str(item.get("icon") or "󰀻").strip()[:8]
            label_key = str(item.get("labelKey") or "").strip()[:64]
            if label_key and not re.match(r"^[a-zA-Z0-9_.-]+$", label_key):
                label_key = ""
            if contains_personal_path_or_secret(icon) or contains_personal_path_or_secret(label_key):
                continue
            seen_ids.add(aid)
            entry: dict[str, str] = {"id": aid, "icon": icon, "action": act}
            if label_key:
                entry["labelKey"] = label_key
            clean_actions.append(entry)
        if clean_actions:
            out["actions"] = clean_actions
    return out


def sanitize_screen_record(raw_rec: Any) -> dict[str, Any]:
    """Export/import portable screen recording preferences; NEVER export personal saveDir paths."""
    out: dict[str, Any] = {}
    if not isinstance(raw_rec, dict):
        return out
    for k, spec in SCREEN_RECORD_SCALAR_SPECS.items():
        if k in raw_rec:
            sv = sanitize_scalar_by_spec(raw_rec[k], spec)
            if sv is not None:
                if k == "fps":
                    sv = 30 if sv < 45 else 60
                out[k] = sv
    # Deliberately omit/clear saveDir so personal /home/... paths never leak across machines
    return out


def sanitize_palette_cfg(raw_pal: Any) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if not isinstance(raw_pal, dict):
        return out
    for k, spec in PALETTE_SCALAR_SPECS.items():
        if k in raw_pal:
            sv = sanitize_scalar_by_spec(raw_pal[k], spec)
            if sv is not None:
                out[k] = sv
    return out


def sanitize_desktop_icons(raw_di: Any) -> dict[str, Any]:
    """Export/import portable DesktopIcons booleans & enums only (never filenames/positions)."""
    out: dict[str, Any] = {}
    if not isinstance(raw_di, dict):
        return out
    for k, spec in DESKTOP_ICONS_SCALAR_SPECS.items():
        if k in raw_di:
            sv = sanitize_scalar_by_spec(raw_di[k], spec)
            if sv is not None:
                out[k] = sv
    return out


def sanitize_scratchpad(raw_sp: Any) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if not isinstance(raw_sp, dict):
        return out
    style = raw_sp.get("style")
    if isinstance(style, str) and style in {"icons", "compact"}:
        out["style"] = style
    if isinstance(raw_sp.get("showEmptySlots"), bool):
        out["showEmptySlots"] = raw_sp["showEmptySlots"]
    raw_slots = raw_sp.get("slots")
    if isinstance(raw_slots, list):
        clean_slots: list[dict[str, Any]] = []
        for s in raw_slots[:12]:
            if not isinstance(s, dict):
                continue
            sid = s.get("id")
            if not isinstance(sid, str) or not re.match(r"^[a-zA-Z0-9_-]{1,24}$", sid):
                continue
            label = str(s.get("label") or sid).strip()[:40]
            icon = str(s.get("icon") or "󰏤").strip()[:12]
            cmd = str(s.get("command") or "").strip()[:160]
            if contains_personal_path_or_secret(label):
                label = sid
            if contains_personal_path_or_secret(cmd):
                cmd = ""
            clean_slots.append(
                {
                    "id": sid,
                    "label": label,
                    "icon": icon,
                    "command": cmd,
                    "enabled": bool(s.get("enabled", True)),
                }
            )
        if clean_slots:
            out["slots"] = clean_slots
    return out


def sanitize_workspace_profiles(raw_profiles: Any) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    if not isinstance(raw_profiles, list):
        return out
    for p in raw_profiles[:3]:
        if not isinstance(p, dict):
            continue
        pid = str(p.get("id") or "").strip()
        if not re.match(r"^[a-zA-Z0-9_-]{1,24}$", pid):
            continue
        name = str(p.get("name") or pid).strip()[:32]
        icon = str(p.get("icon") or "󰍹").strip()[:12]
        if contains_personal_path_or_secret(name):
            name = pid
        apps_out: list[dict[str, Any]] = []
        raw_apps = p.get("apps")
        if isinstance(raw_apps, list):
            for a in raw_apps[:12]:
                if not isinstance(a, dict):
                    continue
                ws = a.get("workspace", 1)
                if isinstance(ws, bool) or not isinstance(ws, (int, float)):
                    ws = 1
                ws_int = max(1, min(10, int(round(ws))))
                cmd = str(a.get("cmd") or "").strip()[:200]
                if contains_personal_path_or_secret(cmd):
                    cmd = ""
                apps_out.append(
                    {
                        "workspace": ws_int,
                        "cmd": cmd,
                        "silent": bool(a.get("silent", True)),
                    }
                )
        out.append({"id": pid, "name": name, "icon": icon, "apps": apps_out})
    return out


def sanitize_custom_themes(custom_themes: Any) -> dict[str, dict[str, Any]]:
    out: dict[str, dict[str, Any]] = {}
    if not isinstance(custom_themes, dict):
        return out
    for name, entry in list(custom_themes.items())[:100]:
        if not isinstance(name, str) or not isinstance(entry, dict):
            continue
        clean_name = name.strip()[:64]
        if not clean_name or contains_personal_path_or_secret(clean_name):
            continue
        t_out: dict[str, Any] = {}
        for ck in THEME_COLOR_KEYS:
            cv = entry.get(ck)
            if isinstance(cv, str) and HEX_RE.match(cv.strip()):
                t_out[ck] = cv.strip()
        gc3 = entry.get("gradientColor3")
        if isinstance(gc3, str) and (gc3.strip() == "" or HEX_RE.match(gc3.strip())):
            t_out["gradientColor3"] = gc3.strip()
        if isinstance(entry.get("gradientEnabled"), bool):
            t_out["gradientEnabled"] = entry["gradientEnabled"]
        gdir = entry.get("gradientDirection")
        if isinstance(gdir, str) and gdir in {"horizontal", "vertical", "diagonal"}:
            t_out["gradientDirection"] = gdir
        gint = entry.get("gradientIntensity")
        if isinstance(gint, (int, float)) and not isinstance(gint, bool):
            t_out["gradientIntensity"] = round(max(0.0, min(2.0, float(gint))), 3)
        for bk in ("gradientApplyBg", "gradientApplySurf"):
            if isinstance(entry.get(bk), bool):
                t_out[bk] = entry[bk]
        if "background" in t_out and "accent" in t_out:
            out[clean_name] = t_out
    return out


def sanitize_widgets(raw_instances: Any) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    if not isinstance(raw_instances, list):
        return out
    for inst in raw_instances[:64]:
        if not isinstance(inst, dict):
            continue
        wtype = inst.get("type")
        wid = inst.get("id")
        if not isinstance(wtype, str) or not re.match(r"^[a-zA-Z0-9_-]{1,48}$", wtype):
            continue
        if not isinstance(wid, str) or not re.match(r"^[a-zA-Z0-9_.-]{1,80}$", wid):
            wid = f"{wtype}-{len(out) + 1}"
        item: dict[str, Any] = {
            "id": wid,
            "type": wtype,
            "enabled": bool(inst.get("enabled", True)),
        }
        for coord_key, lo, hi in (
            ("x", -10000, 20000),
            ("y", -10000, 20000),
            ("width", 40, 4000),
            ("height", 40, 4000),
        ):
            cv = inst.get(coord_key)
            if isinstance(cv, (int, float)) and not isinstance(cv, bool):
                item[coord_key] = max(lo, min(hi, int(round(cv))))
        raw_settings = inst.get("settings")
        clean_settings: dict[str, Any] = {}
        if isinstance(raw_settings, dict):
            for sk, sv in raw_settings.items():
                if not isinstance(sk, str) or len(sk) > 48:
                    continue
                # Strip any secret, path, exact GPS coordinate, or freeform personal note content
                if SECRET_KEY_RE.search(sk) or PATH_KEY_RE.search(sk):
                    continue
                if wtype in {"notes", "sticky-notes"} and sk in {"text", "content", "body", "notes"}:
                    continue
                if sk == "city":
                    # Do not leak user's home city in shared profiles
                    continue
                if isinstance(sv, bool):
                    clean_settings[sk] = sv
                elif isinstance(sv, (int, float)) and not isinstance(sv, bool):
                    clean_settings[sk] = round(float(sv), 4) if isinstance(sv, float) else int(sv)
                elif isinstance(sv, str):
                    if len(sv) <= 80 and not contains_personal_path_or_secret(sv):
                        clean_settings[sk] = sv
        item["settings"] = clean_settings
        out.append(item)
    return out


def assert_zero_leaks(document: dict[str, Any]) -> None:
    serialized = json.dumps(document, ensure_ascii=False)
    for prefix in FORBIDDEN_PATH_PREFIXES:
        if prefix in serialized:
            raise ValueError(f"Security check failed: forbidden path prefix '{prefix}' detected")
    home = str(Path.home())
    if home and home != "/" and home in serialized:
        raise ValueError("Security check failed: user home path detected")
    if SECRET_VAL_RE.search(serialized):
        raise ValueError("Security check failed: secret/token pattern detected")


def build_export_document() -> dict[str, Any]:
    settings_data: dict[str, Any] = {}
    if SETTINGS_PATH.is_file():
        settings_data = json.loads(SETTINGS_PATH.read_text(encoding="utf-8"))
        if not isinstance(settings_data, dict):
            settings_data = {}

    widgets_data: dict[str, Any] = {}
    if WIDGETS_PATH.is_file():
        try:
            widgets_data = json.loads(WIDGETS_PATH.read_text(encoding="utf-8"))
        except Exception:
            widgets_data = {}

    # 1. Panel
    raw_panel = settings_data.get("Panel") if isinstance(settings_data.get("Panel"), dict) else {}
    panel_out: dict[str, Any] = {}
    for k, spec in PANEL_SCALAR_SPECS.items():
        if k in raw_panel:
            sv = sanitize_scalar_by_spec(raw_panel[k], spec)
            if sv is not None:
                panel_out[k] = sv
    if "layout" in raw_panel:
        panel_out["layout"] = sanitize_panel_layout(raw_panel["layout"])
    raw_sp = settings_data.get("Scratchpad") if isinstance(settings_data.get("Scratchpad"), dict) else {}
    sp_out = sanitize_scratchpad(raw_sp)
    if sp_out:
        panel_out["scratchpad"] = sp_out
    raw_wp = settings_data.get("workspaceProfiles")
    wp_out = sanitize_workspace_profiles(raw_wp)
    if wp_out:
        panel_out["workspaceProfiles"] = wp_out

    # 2. Theme + customThemes + winterAtmosphere
    raw_theme = settings_data.get("Theme") if isinstance(settings_data.get("Theme"), dict) else {}
    theme_out: dict[str, Any] = {}
    for ck in THEME_COLOR_KEYS:
        cv = raw_theme.get(ck)
        if isinstance(cv, str) and HEX_RE.match(cv.strip()):
            theme_out[ck] = cv.strip()
    gc3 = raw_theme.get("gradientColor3")
    if isinstance(gc3, str) and (gc3.strip() == "" or HEX_RE.match(gc3.strip())):
        theme_out["gradientColor3"] = gc3.strip()
    for k, spec in THEME_SCALAR_SPECS.items():
        if k in raw_theme:
            sv = sanitize_scalar_by_spec(raw_theme[k], spec)
            if sv is not None:
                theme_out[k] = sv
    theme_out["customThemes"] = sanitize_custom_themes(raw_theme.get("customThemes"))

    raw_winter = (
        settings_data.get("winterAtmosphere")
        if isinstance(settings_data.get("winterAtmosphere"), dict)
        else {}
    )
    winter_out: dict[str, Any] = {}
    for k, spec in WINTER_SPECS.items():
        if k in raw_winter:
            sv = sanitize_scalar_by_spec(raw_winter[k], spec)
            if sv is not None:
                winter_out[k] = sv

    # 3. Typography
    raw_typo = (
        settings_data.get("Typography")
        if isinstance(settings_data.get("Typography"), dict)
        else {}
    )
    font_preset = raw_typo.get("fontPreset", "clean")
    if not isinstance(font_preset, str) or font_preset not in VALID_FONT_PRESETS:
        font_preset = "clean"

    # 4. Animations
    raw_anim = (
        settings_data.get("Animations")
        if isinstance(settings_data.get("Animations"), dict)
        else {}
    )
    anim_out: dict[str, Any] = {}
    for k, spec in ANIMATION_SPECS.items():
        if k in raw_anim:
            sv = sanitize_scalar_by_spec(raw_anim[k], spec)
            if sv is not None:
                anim_out[k] = sv

    # 5. Dock
    raw_dock = (
        settings_data.get("Dock")
        if isinstance(settings_data.get("Dock"), dict)
        else {}
    )
    dock_out = sanitize_dock(raw_dock)

    # 5b. Radial Pie Menu
    raw_pie = (
        settings_data.get("PieMenu")
        if isinstance(settings_data.get("PieMenu"), dict)
        else {}
    )
    pie_out = sanitize_pie_menu(raw_pie)

    # 5c. Screen Recording (portable options only; personal saveDir omitted)
    raw_rec = (
        settings_data.get("ScreenRecord")
        if isinstance(settings_data.get("ScreenRecord"), dict)
        else {}
    )
    rec_out = sanitize_screen_record(raw_rec)

    # 5d. Wallpaper Palette Engine preferences
    raw_pal_cfg = (
        settings_data.get("Palette")
        if isinstance(settings_data.get("Palette"), dict)
        else {}
    )
    pal_cfg_out = sanitize_palette_cfg(raw_pal_cfg)

    # 5e. Desktop Icons preferences (portable UI options only; never filenames/positions)
    raw_di_cfg = (
        settings_data.get("DesktopIcons")
        if isinstance(settings_data.get("DesktopIcons"), dict)
        else {}
    )
    di_cfg_out = sanitize_desktop_icons(raw_di_cfg)

    # 6. Desktop widgets
    raw_instances = widgets_data.get("instances") if isinstance(widgets_data, dict) else []
    widgets_out = sanitize_widgets(raw_instances)

    doc = {
        "format": PROFILE_FORMAT,
        "schemaVersion": SCHEMA_VERSION,
        "appVersion": read_app_version(),
        "exportedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "panel": panel_out,
        "dock": dock_out,
        "pieMenu": pie_out,
        "screenRecord": rec_out,
        "paletteConfig": pal_cfg_out,
        "desktopIcons": di_cfg_out,
        "theme": theme_out,
        "winterAtmosphere": winter_out,
        "typography": {"fontPreset": font_preset},
        "animations": anim_out,
        "widgets": widgets_out,
    }
    assert_zero_leaks(doc)
    return doc


def validate_and_extract_profile(path: Path) -> dict[str, Any]:
    if not path.is_file():
        raise ValueError("Файл профілю не знайдено")
    size = path.stat().st_size
    if size <= 0 or size > MAX_PROFILE_BYTES:
        raise ValueError("Неприпустимий розмір файлу профілю")
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise ValueError(f"Помилка читання JSON: {exc}") from exc

    if not isinstance(raw, dict):
        raise ValueError("Корінь профілю має бути JSON-об'єктом")
    if raw.get("format") != PROFILE_FORMAT:
        raise ValueError("Невірний формат файлу (очікується quickshellua-profile)")
    if raw.get("schemaVersion") != SCHEMA_VERSION:
        raise ValueError(f"Непідтримувана версія схеми: {raw.get('schemaVersion')}")

    allowed_top_keys = {
        "format",
        "schemaVersion",
        "appVersion",
        "exportedAt",
        "panel",
        "dock",
        "pieMenu",
        "screenRecord",
        "paletteConfig",
        "desktopIcons",
        "theme",
        "winterAtmosphere",
        "typography",
        "animations",
        "widgets",
    }
    unknown_keys = set(raw.keys()) - allowed_top_keys
    if unknown_keys:
        raise ValueError(f"Невідомі секції у профілі: {', '.join(sorted(unknown_keys))}")

    for dict_sec in ("panel", "dock", "pieMenu", "screenRecord", "paletteConfig", "desktopIcons", "theme", "typography", "animations"):
        if dict_sec in raw and not isinstance(raw[dict_sec], dict):
            raise ValueError(f"Секція '{dict_sec}' має бути об'єктом")
    if "winterAtmosphere" in raw and not isinstance(raw["winterAtmosphere"], dict):
        raise ValueError("Секція 'winterAtmosphere' має бути об'єктом")
    if "widgets" in raw and not isinstance(raw["widgets"], list):
        raise ValueError("Секція 'widgets' має бути списком")

    # Reject any profile containing personal paths or secret tokens
    assert_zero_leaks(raw)

    # Validate & normalize each section
    raw_panel = raw.get("panel") or {}
    clean_panel: dict[str, Any] = {}
    clean_scratchpad: dict[str, Any] = {}
    clean_workspace_profiles: list[dict[str, Any]] = []
    for k, v in raw_panel.items():
        if k == "layout":
            if not isinstance(v, dict):
                raise ValueError("panel.layout має бути об'єктом")
            clean_panel["layout"] = sanitize_panel_layout(v)
        elif k == "scratchpad":
            if not isinstance(v, dict):
                raise ValueError("panel.scratchpad має бути об'єктом")
            clean_scratchpad = sanitize_scratchpad(v)
        elif k == "workspaceProfiles":
            if not isinstance(v, list):
                raise ValueError("panel.workspaceProfiles має бути списком")
            clean_workspace_profiles = sanitize_workspace_profiles(v)
        elif k in PANEL_SCALAR_SPECS:
            sv = sanitize_scalar_by_spec(v, PANEL_SCALAR_SPECS[k])
            if sv is None:
                raise ValueError(f"Некоректне значення panel.{k}")
            clean_panel[k] = sv
        else:
            raise ValueError(f"Невідоме поле panel.{k}")
    # Never force-enable blur on profile import unless explicitly left untouched
    clean_panel["blur"] = False

    raw_theme = raw.get("theme") or {}
    clean_theme: dict[str, Any] = {}
    for k, v in raw_theme.items():
        if k in THEME_COLOR_KEYS:
            if not isinstance(v, str) or not HEX_RE.match(v.strip()):
                raise ValueError(f"Некоректний HEX-колір theme.{k}")
            clean_theme[k] = v.strip()
        elif k == "gradientColor3":
            if not isinstance(v, str) or (v.strip() != "" and not HEX_RE.match(v.strip())):
                raise ValueError("Некоректний HEX-колір theme.gradientColor3")
            clean_theme[k] = v.strip()
        elif k == "customThemes":
            if not isinstance(v, dict):
                raise ValueError("theme.customThemes має бути об'єктом")
            clean_theme["customThemes"] = sanitize_custom_themes(v)
        elif k in THEME_SCALAR_SPECS:
            sv = sanitize_scalar_by_spec(v, THEME_SCALAR_SPECS[k])
            if sv is None:
                raise ValueError(f"Некоректне значення theme.{k}")
            clean_theme[k] = sv
        else:
            raise ValueError(f"Невідоме поле theme.{k}")

    raw_winter = raw.get("winterAtmosphere") or {}
    clean_winter: dict[str, Any] = {}
    for k, v in raw_winter.items():
        if k in WINTER_SPECS:
            sv = sanitize_scalar_by_spec(v, WINTER_SPECS[k])
            if sv is None:
                raise ValueError(f"Некоректне значення winterAtmosphere.{k}")
            clean_winter[k] = sv
        elif k in LEGACY_IGNORED_WINTER_KEYS:
            # Backward compatibility for profiles exported before icicles/snowmen removal
            continue
        else:
            raise ValueError(f"Невідоме поле winterAtmosphere.{k}")

    raw_typo = raw.get("typography") or {}
    clean_typo: dict[str, Any] = {}
    if "fontPreset" in raw_typo:
        fp = raw_typo["fontPreset"]
        if not isinstance(fp, str) or fp not in VALID_FONT_PRESETS:
            raise ValueError("Непідтримуваний пресет шрифту typography.fontPreset")
        clean_typo["fontPreset"] = fp

    raw_anim = raw.get("animations") or {}
    clean_anim: dict[str, Any] = {}
    for k, v in raw_anim.items():
        if k in ANIMATION_SPECS:
            sv = sanitize_scalar_by_spec(v, ANIMATION_SPECS[k])
            if sv is None:
                raise ValueError(f"Некоректне значення animations.{k}")
            clean_anim[k] = sv
        else:
            raise ValueError(f"Невідоме поле animations.{k}")

    raw_dock = raw.get("dock") or {}
    clean_dock: dict[str, Any] = {}
    for k, v in raw_dock.items():
        if k == "pinnedApps":
            if not isinstance(v, list):
                raise ValueError("dock.pinnedApps має бути списком")
            clean_pins: list[str] = []
            seen_pins: set[str] = set()
            for item in v[:32]:
                if not isinstance(item, str):
                    raise ValueError("dock.pinnedApps містить некоректний запис")
                s = item.strip()
                if s.lower().endswith(".desktop"):
                    s = s[:-8]
                if not s or len(s) > 128 or "/" in s or "\\" in s or "~" in s or contains_personal_path_or_secret(s):
                    raise ValueError(f"Неприпустимий ідентифікатор у dock.pinnedApps: {item}")
                low = s.lower()
                if low not in seen_pins:
                    seen_pins.add(low)
                    clean_pins.append(s)
            clean_dock["pinnedApps"] = clean_pins
        elif k in DOCK_SCALAR_SPECS:
            sv = sanitize_scalar_by_spec(v, DOCK_SCALAR_SPECS[k])
            if sv is None:
                raise ValueError(f"Некоректне значення dock.{k}")
            clean_dock[k] = sv
        else:
            raise ValueError(f"Невідоме поле dock.{k}")

    raw_pie = raw.get("pieMenu") or {}
    clean_pie = sanitize_pie_menu(raw_pie) if isinstance(raw_pie, dict) and raw_pie else {}

    raw_rec = raw.get("screenRecord") or {}
    clean_rec = sanitize_screen_record(raw_rec) if isinstance(raw_rec, dict) and raw_rec else {}

    raw_pal_cfg = raw.get("paletteConfig") or {}
    clean_pal_cfg = sanitize_palette_cfg(raw_pal_cfg) if isinstance(raw_pal_cfg, dict) and raw_pal_cfg else {}

    raw_di_cfg = raw.get("desktopIcons") or {}
    clean_di_cfg = sanitize_desktop_icons(raw_di_cfg) if isinstance(raw_di_cfg, dict) and raw_di_cfg else {}

    raw_widgets = raw.get("widgets") if "widgets" in raw else None
    clean_widgets = sanitize_widgets(raw_widgets) if raw_widgets is not None else None

    return {
        "panel": clean_panel,
        "dock": clean_dock,
        "pieMenu": clean_pie,
        "screenRecord": clean_rec,
        "paletteConfig": clean_pal_cfg,
        "desktopIcons": clean_di_cfg,
        "scratchpad": clean_scratchpad,
        "workspaceProfiles": clean_workspace_profiles,
        "theme": clean_theme,
        "winterAtmosphere": clean_winter,
        "typography": clean_typo,
        "animations": clean_anim,
        "widgets": clean_widgets,
    }


def atomic_write_json(target: Path, data: dict[str, Any]) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{target.name}.", dir=str(target.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=4)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp_name, target)
    except Exception:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
        raise


def get_default_export_dir() -> Path:
    try:
        res = subprocess.run(
            ["xdg-user-dir", "DOWNLOAD"],
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
        candidate = res.stdout.strip()
        if candidate and Path(candidate).is_dir():
            return Path(candidate)
    except Exception:
        pass
    for name in ("Downloads", "Завантаження", "Завантажене"):
        p = Path.home() / name
        if p.is_dir():
            return p
    return Path.home()


def pick_file_dialog(save_mode: bool) -> tuple[str | None, bool]:
    """Returns (selected_path, was_cancelled)."""
    default_dir = get_default_export_dir()
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M")
    default_file = default_dir / f"quickshellua-{stamp}.qsua-profile"

    has_display = bool(os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY"))
    if has_display and shutil.which("zenity"):
        cmd = ["zenity", "--file-selection", "--title=QuickShellUA Profile (.qsua-profile)"]
        if save_mode:
            cmd += ["--save", "--confirm-overwrite", f"--filename={default_file}"]
        else:
            cmd += [f"--filename={default_dir}/"]
        cmd += ["--file-filter=QuickShellUA Profile (*.qsua-profile) | *.qsua-profile"]
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if res.returncode != 0:
            return None, True
        chosen = res.stdout.strip()
        if not chosen:
            return None, True
        if save_mode and not chosen.endswith(".qsua-profile"):
            chosen += ".qsua-profile"
        return chosen, False

    if has_display and shutil.which("kdialog"):
        if save_mode:
            cmd = ["kdialog", "--getsavefilename", str(default_file), "*.qsua-profile"]
        else:
            cmd = ["kdialog", "--getopenfilename", str(default_dir), "*.qsua-profile"]
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if res.returncode != 0:
            return None, True
        chosen = res.stdout.strip()
        if not chosen:
            return None, True
        if save_mode and not chosen.endswith(".qsua-profile"):
            chosen += ".qsua-profile"
        return chosen, False

    if save_mode:
        return str(default_file), False
    return None, False


def cmd_export(out_path_str: str) -> None:
    out_path = Path(out_path_str).expanduser()
    if out_path.suffix != ".qsua-profile":
        out_path = Path(str(out_path) + ".qsua-profile")
    doc = build_export_document()
    atomic_write_json(out_path, doc)
    emit_json(
        {
            "ok": True,
            "action": "export",
            "fileName": out_path.name,
            "path": str(out_path),
            "widgetsCount": len(doc.get("widgets", [])),
            "customThemesCount": len(doc.get("theme", {}).get("customThemes", {})),
        }
    )


def cmd_validate(in_path_str: str) -> None:
    in_path = Path(in_path_str).expanduser()
    extracted = validate_and_extract_profile(in_path)
    emit_json(
        {
            "ok": True,
            "action": "validate",
            "fileName": in_path.name,
            "widgetsCount": len(extracted["widgets"] or []),
            "customThemesCount": len(extracted["theme"].get("customThemes", {})),
        }
    )


def cmd_import(in_path_str: str) -> None:
    in_path = Path(in_path_str).expanduser()
    extracted = validate_and_extract_profile(in_path)

    current_settings: dict[str, Any] = {}
    if SETTINGS_PATH.is_file():
        try:
            loaded = json.loads(SETTINGS_PATH.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                current_settings = loaded
        except Exception:
            current_settings = {}

    # Merge strictly into allowed visual sections only; ai_secrets.json is NEVER touched
    for sec_key, extracted_key in (
        ("Panel", "panel"),
        ("Dock", "dock"),
        ("PieMenu", "pieMenu"),
        ("ScreenRecord", "screenRecord"),
        ("Palette", "paletteConfig"),
        ("DesktopIcons", "desktopIcons"),
        ("Scratchpad", "scratchpad"),
        ("Typography", "typography"),
        ("Animations", "animations"),
        ("winterAtmosphere", "winterAtmosphere"),
    ):
        patch = extracted.get(extracted_key) or {}
        if patch:
            dst = current_settings.get(sec_key)
            if not isinstance(dst, dict):
                dst = {}
            dst.update(patch)
            if sec_key == "Dock" and "pinnedApps" in patch:
                dst["pinnedInitialized"] = True
            current_settings[sec_key] = dst

    wp_patch = extracted.get("workspaceProfiles")
    if isinstance(wp_patch, list) and len(wp_patch) > 0:
        current_settings["workspaceProfiles"] = wp_patch

    theme_patch = extracted.get("theme") or {}
    if theme_patch:
        dst_theme = current_settings.get("Theme")
        if not isinstance(dst_theme, dict):
            dst_theme = {}
        incoming_custom = theme_patch.get("customThemes")
        existing_custom = dst_theme.get("customThemes")
        merged_custom: dict[str, Any] = (
            dict(existing_custom) if isinstance(existing_custom, dict) else {}
        )
        if isinstance(incoming_custom, dict):
            merged_custom.update(incoming_custom)
        for k, v in theme_patch.items():
            if k != "customThemes":
                dst_theme[k] = v
        dst_theme["customThemes"] = merged_custom
        current_settings["Theme"] = dst_theme

    atomic_write_json(SETTINGS_PATH, current_settings)

    widgets_count = 0
    if extracted["widgets"] is not None:
        widgets_count = len(extracted["widgets"])
        if WIDGETS_PATH.is_file():
            shutil.copyfile(WIDGETS_PATH, str(WIDGETS_PATH) + ".bak")
        atomic_write_json(
            WIDGETS_PATH,
            {"schemaVersion": 1, "instances": extracted["widgets"]},
        )

    emit_json(
        {
            "ok": True,
            "action": "import",
            "fileName": in_path.name,
            "widgetsCount": widgets_count,
            "customThemesCount": len(theme_patch.get("customThemes", {})),
            "activeTheme": theme_patch.get("activeTheme", ""),
        }
    )


def main() -> None:
    if len(sys.argv) < 2:
        emit_json({"ok": False, "error": "Missing command"}, 1)

    cmd = sys.argv[1]
    try:
        if cmd == "export":
            if len(sys.argv) < 3:
                emit_json({"ok": False, "error": "Missing export path"}, 1)
            cmd_export(sys.argv[2])
        elif cmd == "import":
            if len(sys.argv) < 3:
                emit_json({"ok": False, "error": "Missing import path"}, 1)
            cmd_import(sys.argv[2])
        elif cmd == "validate":
            if len(sys.argv) < 3:
                emit_json({"ok": False, "error": "Missing profile path"}, 1)
            cmd_validate(sys.argv[2])
        elif cmd == "pick-export":
            chosen, cancelled = pick_file_dialog(save_mode=True)
            if cancelled or not chosen:
                emit_json({"ok": False, "cancelled": True})
            cmd_export(chosen)
        elif cmd == "pick-import":
            chosen, cancelled = pick_file_dialog(save_mode=False)
            if cancelled:
                emit_json({"ok": False, "cancelled": True})
            if not chosen:
                emit_json({"ok": False, "error": "Не знайдено діалог вибору файлу (zenity/kdialog)"}, 1)
            cmd_import(chosen)
        else:
            emit_json({"ok": False, "error": f"Unknown command: {cmd}"}, 1)
    except ValueError as exc:
        emit_json({"ok": False, "error": str(exc)}, 1)
    except Exception as exc:
        emit_json({"ok": False, "error": f"Internal error: {exc}"}, 1)


if __name__ == "__main__":
    main()
