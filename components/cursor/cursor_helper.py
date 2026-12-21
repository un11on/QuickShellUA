#!/usr/bin/env python3
"""QuickShellUA cursor helper (stdlib only).

Subcommands:
  scan                 discover installed cursor themes and create previews
  apply THEME SIZE     apply theme/size via hyprctl + GTK settings with backups
  install PATH         install a theme from a local archive or folder
  pick archive|folder  choose a local path with kdialog/zenity when available
  download-collection  download missing themes from the built-in collection
  check-sources        check availability of collection source URLs

The helper never executes anything from a downloaded archive. Only whitelisted
theme data (index.theme, cursor files, manifest, preview images) is extracted.
"""
import argparse
import datetime
import json
import os
import posixpath
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
import zlib
from pathlib import Path

HOME = Path.home()
DEST_ROOT = HOME / ".local" / "share" / "icons"
THEME_ROOTS = [
    DEST_ROOT,
    HOME / ".icons",
    Path("/usr/share/icons"),
]
CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME", str(HOME / ".cache")))
PREVIEW_DIR = CACHE_ROOT / "quickshell" / "cursor-previews"
STATE_ROOT = Path(os.environ.get("XDG_STATE_HOME", str(HOME / ".local" / "state")))
BACKUP_DIR = STATE_ROOT / "quickshell" / "cursor-backups"
ALLOWED_SIZES = (24, 32, 40, 48, 64)
DEFAULT_THEME = "Adwaita"
DEFAULT_SIZE = 24
MAX_ARCHIVE_MEMBERS = 30000
MAX_SINGLE_FILE_BYTES = 25 * 1024 * 1024
MAX_TOTAL_BYTES = 150 * 1024 * 1024
MAX_DOWNLOAD_BYTES = 80 * 1024 * 1024

ALLOWED_ROOT_FILES = {
    "index.theme", "cursor.theme", "manifest.hl",
    "preview.png", "preview.jpg", "preview.jpeg", "preview.svg",
    "preview-dark.png", "preview-light.png",
}
ALLOWED_DIRS = {"cursors", "cursors_scalable", "hyprcursors"}
XCURSOR_NAMES = ("left_ptr", "default", "arrow", "pointer", "X_cursor", "x-cursor",
                 "left_ptr_watch", "watch", "hand2", "hand1")
HYPR_NAMES = ("left_ptr.hlc", "default.hlc", "arrow.hlc", "pointer.hlc",
              "x-cursor.hlc", "X_cursor.hlc", "hand2.hlc", "left_ptr_watch.hlc")
SCRIPT_EXTENSIONS = (".sh", ".bash", ".zsh", ".fish", ".py", ".pl", ".rb", ".js",
                     ".lua", ".run", ".bin", ".bat", ".cmd", ".ps1", ".exe")

# Built-in collection. All sources are official author repositories/releases.
COLLECTION = [
    {
        "key": "bibata-modern-classic",
        "name": "Bibata Modern Classic",
        "install_name": "Bibata-Modern-Classic",
        "installed_names": ["Bibata-Modern-Classic"],
        "parts": [{
            "url": "https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Modern-Classic.tar.xz",
            "subpath": "",
        }],
    },
    {
        "key": "bibata-modern-ice",
        "name": "Bibata Modern Ice",
        "install_name": "Bibata-Modern-Ice",
        "installed_names": ["Bibata-Modern-Ice"],
        "parts": [{
            "url": "https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Modern-Ice.tar.xz",
            "subpath": "",
        }],
    },
    {
        "key": "bibata-original-classic",
        "name": "Bibata Original Classic",
        "install_name": "Bibata-Original-Classic",
        "installed_names": ["Bibata-Original-Classic"],
        "parts": [{
            "url": "https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Original-Classic.tar.xz",
            "subpath": "",
        }],
    },
    {
        "key": "breeze",
        "name": "Breeze",
        "install_name": "Breeze",
        "installed_names": ["breeze_cursors", "Breeze", "Breeze Dark"],
        "parts": [{
            "url": "https://download.kde.org/stable/plasma/5.16.2/breeze-5.16.2.tar.xz",
            "subpath": "cursors/Breeze/Breeze",
        }],
    },
    {
        "key": "breeze-snow",
        "name": "Breeze Snow",
        "install_name": "Breeze_Snow",
        "installed_names": ["Breeze_Snow", "Breeze Snow", "breeze-snow-cursor"],
        "parts": [{
            "url": "https://download.kde.org/stable/plasma/5.16.2/breeze-5.16.2.tar.xz",
            "subpath": "cursors/Breeze_Snow/Breeze_Snow",
        }],
    },
    {
        "key": "adwaita",
        "name": "Adwaita",
        "install_name": "Adwaita",
        "installed_names": ["Adwaita"],
        "parts": [{
            "url": "https://download.gnome.org/sources/adwaita-icon-theme/49/adwaita-icon-theme-49.0.tar.xz",
            "subpath": "Adwaita",
            # GNOME's source archive keeps index.theme at the archive root while
            # the cursor files live under Adwaita/cursors/.
            "root_metadata": ["index.theme"],
        }],
    },
    {
        "key": "capitaine-cursors",
        "name": "Capitaine Cursors",
        "install_name": "capitaine-cursors",
        "installed_names": ["capitaine-cursors", "Capitaine Cursors"],
        "parts": [{
            "url": "https://codeload.github.com/keeferrourke/capitaine-cursors/tar.gz/refs/heads/resize-24",
            "subpath": "dist",
        }],
    },
    {
        "key": "nordzy",
        "name": "Nordzy",
        "install_name": "Nordzy-cursors",
        "installed_names": ["Nordzy-cursors", "Nordzy"],
        "parts": [
            {
                "url": "https://github.com/guillaumeboehm/Nordzy-cursors/releases/download/v2.4.0/Nordzy-cursors.tar.gz",
                "subpath": "",
            },
            {
                "url": "https://github.com/guillaumeboehm/Nordzy-cursors/releases/download/v2.4.0/Nordzy-hyprcursors.tar.gz",
                "subpath": "",
            },
        ],
    },
    {
        "key": "vimix-cursors",
        "name": "Vimix Cursors",
        "install_name": "Vimix-cursors",
        "installed_names": ["Vimix-cursors", "Vimix Cursors"],
        "parts": [{
            "url": "https://codeload.github.com/vinceliuice/Vimix-cursors/tar.gz/refs/tags/2020-02-24",
            "subpath": "dist",
        }],
    },
    {
        "key": "dracula-cursors",
        "name": "Dracula Cursors",
        "install_name": "Dracula-cursors",
        "installed_names": ["Dracula-cursors"],
        "parts": [{
            "url": "https://codeload.github.com/dracula/gtk/tar.gz/refs/heads/master",
            "subpath": "kde/cursors/Dracula-cursors",
        }],
    },
]


def _run(argv, timeout=15):
    return subprocess.run(argv, capture_output=True, text=True, timeout=timeout)


def _safe_theme_name(name):
    value = str(name or "").strip()
    value = re.sub(r"[\x00-\x1f\x7f/\\]+", "-", value)
    value = value.strip(". ")
    if value in ("", ".", ".."):
        return ""
    return value[:120]


def _timestamp():
    return datetime.datetime.now().strftime("%Y%m%d-%H%M%S")


def _read_index_name(path):
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""
    if "[Icon Theme]" not in text:
        return ""
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("Name="):
            value = s[5:].strip().strip('"')
            if value:
                return value
    return ""


def _parse_manifest(path):
    info = {"name": "", "cursors_directory": "hyprcursors", "valid": False}
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return info
    if not text.strip() or len(text) > 65536:
        return info
    info["valid"] = True
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#") or "=" not in s:
            continue
        key, value = s.split("=", 1)
        key = key.strip()
        value = value.strip().strip('"')
        if key == "name" and value:
            info["name"] = value
        elif key == "cursors_directory" and re.match(r"^[A-Za-z0-9._-]+$", value):
            info["cursors_directory"] = value
    return info


def _is_xcursor_file(path):
    try:
        with open(path, "rb") as handle:
            return handle.read(4) == b"Xcur"
    except OSError:
        return False


def _png_chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def _encode_png(width, height, rgba):
    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw.extend(rgba[y * stride:(y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", ihdr)
            + _png_chunk(b"IDAT", zlib.compress(bytes(raw), 9))
            + _png_chunk(b"IEND", b""))


def _write_atomic(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=path.name + ".", dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            try:
                os.unlink(tmp)
            except OSError:
                pass


def _extract_xcursor_preview(path, out_png):
    try:
        if os.path.getsize(path) > 5 * 1024 * 1024:
            return False
        data = Path(path).read_bytes()
    except OSError:
        return False
    if len(data) < 16 or data[:4] != b"Xcur":
        return False
    try:
        header_size, _version, ntoc = struct.unpack_from("<III", data, 4)
    except struct.error:
        return False
    if header_size < 16:
        return False
    best = None
    best_key = None
    for i in range(min(ntoc, 2048)):
        off = 16 + i * 12
        if off + 12 > len(data):
            break
        typ, subtype, pos = struct.unpack_from("<III", data, off)
        if typ != 0xFFFD0002 or pos + 36 > len(data):
            continue
        try:
            _hdr, ctype, _csub, _cver, w, h, _xh, _yh, _delay = struct.unpack_from("<IIIIIIIII", data, pos)
        except struct.error:
            continue
        if ctype != 0xFFFD0002 or w < 1 or h < 1 or w > 512 or h > 512:
            continue
        if pos + 36 + w * h * 4 > len(data):
            continue
        key = (0 if subtype == 48 else 1, abs(int(subtype) - 48), -w * h)
        if best_key is None or key < best_key:
            best_key = key
            best = (w, h, pos + 36)
    if best is None:
        return False
    w, h, pix_off = best
    pixels = list(struct.unpack_from("<%dI" % (w * h), data, pix_off))
    premultiplied = True
    for px in pixels:
        a = (px >> 24) & 0xFF
        if a and max((px >> 16) & 0xFF, (px >> 8) & 0xFF, px & 0xFF) > a:
            premultiplied = False
            break
    rgba = bytearray(w * h * 4)
    j = 0
    for px in pixels:
        a = (px >> 24) & 0xFF
        r = (px >> 16) & 0xFF
        g = (px >> 8) & 0xFF
        b = px & 0xFF
        if premultiplied and a:
            r = min(255, int(round(r * 255 / a)))
            g = min(255, int(round(g * 255 / a)))
            b = min(255, int(round(b * 255 / a)))
        elif a == 0:
            r = g = b = 0
        rgba[j:j + 4] = bytes((r, g, b, a))
        j += 4
    try:
        _write_atomic(out_png, _encode_png(w, h, rgba))
        return True
    except OSError:
        return False


def _extract_hlc_preview(path, base):
    try:
        if os.path.getsize(path) > 8 * 1024 * 1024:
            return None
        with zipfile.ZipFile(path, "r") as zf:
            names = [n for n in zf.namelist() if not n.endswith("/")]
            scored = []
            for n in names:
                low = n.lower()
                if not low.endswith((".svg", ".png")):
                    continue
                score = 0
                for rank, key in enumerate(XCURSOR_NAMES):
                    if key.lower() in low:
                        score = min(score, -(100 - rank)) if score else -(100 - rank)
                        break
                if "left_ptr" in low:
                    score = -200
                scored.append((score, n))
            for _score, name in sorted(scored):
                data = zf.read(name)
                if len(data) > 5 * 1024 * 1024:
                    continue
                if name.lower().endswith(".svg"):
                    if b"<svg" not in data[:4096].lower() and b"<?xml" not in data[:512]:
                        continue
                    out = PREVIEW_DIR / (base + ".hl.svg")
                else:
                    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
                        continue
                    out = PREVIEW_DIR / (base + ".hl.png")
                _write_atomic(out, data)
                return out
    except (OSError, zipfile.BadZipFile, KeyError):
        return None
    return None


def _preview_for(theme_dir, theme_id, hypr_dir, formats):
    try:
        for name in ("preview.png", "preview.jpg", "preview.jpeg", "preview.svg",
                     "preview-dark.png", "preview-light.png"):
            candidate = theme_dir / name
            if candidate.is_file() and candidate.stat().st_size <= 5 * 1024 * 1024:
                return candidate.as_uri()
        PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
        base = re.sub(r"[^A-Za-z0-9_.-]+", "_", theme_id)[:100] or "theme"
        if "hyprcursor" in formats and hypr_dir and hypr_dir.is_dir():
            for ext in ("svg", "png"):
                cached = PREVIEW_DIR / (base + ".hl." + ext)
                if cached.is_file() and cached.stat().st_size > 0:
                    return cached.as_uri()
            candidates = []
            for name in HYPR_NAMES:
                p = hypr_dir / name
                if p.is_file():
                    candidates.append(p)
            if not candidates:
                try:
                    candidates = sorted(hypr_dir.glob("*.hlc"))[:24]
                except OSError:
                    candidates = []
            for candidate in candidates:
                result = _extract_hlc_preview(candidate, base)
                if result:
                    return result.as_uri()
        if "xcursor" in formats:
            cached = PREVIEW_DIR / (base + ".xcursor.png")
            if cached.is_file() and cached.stat().st_size > 0:
                return cached.as_uri()
            xdir = theme_dir / "cursors"
            for name in XCURSOR_NAMES:
                candidate = xdir / name
                if candidate.is_file() and _extract_xcursor_preview(candidate, cached):
                    return cached.as_uri()
            try:
                for candidate in sorted(xdir.iterdir())[:80]:
                    if candidate.is_file() and _extract_xcursor_preview(candidate, cached):
                        return cached.as_uri()
            except OSError:
                pass
    except Exception:
        return ""
    return ""


def _scan_theme(theme_dir, source):
    if not theme_dir.is_dir():
        return None
    manifest_path = theme_dir / "manifest.hl"
    manifest = _parse_manifest(manifest_path) if manifest_path.is_file() else {"valid": False}
    hypr_dir = None
    hypr_count = 0
    hypr_ok = False
    if manifest.get("valid"):
        cdir = theme_dir / manifest.get("cursors_directory", "hyprcursors")
        if cdir.is_dir():
            hypr_dir = cdir
            try:
                hypr_count = sum(1 for p in cdir.iterdir() if p.is_file() and p.suffix.lower() == ".hlc")
            except OSError:
                hypr_count = 0
            hypr_ok = hypr_count > 0

    xdir = theme_dir / "cursors"
    xcursor_count = 0
    xcursor_ok = False
    if xdir.is_dir():
        try:
            entries = list(xdir.iterdir())
        except OSError:
            entries = []
        valid = 0
        for entry in entries:
            try:
                if not entry.is_file():
                    continue
            except OSError:
                continue
            xcursor_count += 1
            if valid < 4 and _is_xcursor_file(entry):
                valid += 1
        xcursor_ok = valid > 0

    formats = []
    if hypr_ok:
        formats.append("hyprcursor")
    if xcursor_ok:
        formats.append("xcursor")
    if not formats:
        return None

    name = _read_index_name(theme_dir / "index.theme")
    if not name and manifest.get("name"):
        name = manifest["name"]
    # KDE's 5.16 Breeze_Snow index.theme still says "Breeze Light"; keep the
    # collection name recognizable in the theme list.
    if theme_dir.name == "Breeze_Snow" and name.lower() == "breeze light":
        name = "Breeze Snow"
    name = re.sub(r"\s+", " ", name).strip()[:120] or theme_dir.name
    preview = _preview_for(theme_dir, theme_dir.name, hypr_dir, formats) if "hyprcursor" in formats or "xcursor" in formats else ""
    return {
        "id": theme_dir.name,
        "name": name,
        "path": str(theme_dir),
        "source": source,
        "formats": formats,
        "xcursor_count": xcursor_count if xcursor_ok else 0,
        "hyprcursor_count": hypr_count if hypr_ok else 0,
        "previewUrl": preview,
    }


def discover_themes():
    themes = []
    seen = set()
    for index, root in enumerate(THEME_ROOTS):
        if not root.is_dir():
            continue
        try:
            entries = sorted(root.iterdir(), key=lambda p: p.name.lower())
        except OSError:
            continue
        for entry in entries:
            if entry.name in seen:
                continue
            if not entry.is_dir():
                continue
            source = "system" if root == Path("/usr/share/icons") else "user"
            info = _scan_theme(entry, source)
            if info:
                seen.add(entry.name)
                themes.append(info)
    themes.sort(key=lambda t: (0 if t["source"] == "user" else 1, t["name"].lower(), t["id"].lower()))
    return themes


def cmd_scan(_args):
    try:
        themes = discover_themes()
        print(json.dumps({"ok": True, "themes": themes, "count": len(themes)}, ensure_ascii=False))
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc), "themes": []}, ensure_ascii=False))
        return 1
    return 0


# ---------------------------------------------------------------------------
# Apply
# ---------------------------------------------------------------------------

def _lua_quote(value):
    return '"' + str(value).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "") + '"'


def _hyprctl_error(text):
    low = str(text or "").lower()
    return any(token in low for token in ("error", "not found", "couldn't", "failed", "invalid"))


def _ensure_parent(path):
    path.parent.mkdir(parents=True, exist_ok=True)


def _backup_path(prefix, original):
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    ext = Path(original).suffix or ".bak"
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    return BACKUP_DIR / ("%s-%s%s" % (prefix, stamp, ext))


def _update_gtk_settings(path, theme, size):
    """Returns list of backup paths. Writes only when values change."""
    original = None
    if path.exists():
        try:
            original = path.read_text(encoding="utf-8", errors="replace")
        except OSError as exc:
            raise RuntimeError("cannot read %s: %s" % (path, exc))
    lines = original.splitlines() if original is not None else []
    start = None
    for i, line in enumerate(lines):
        if line.strip() == "[Settings]":
            start = i
            break
    if start is None:
        if lines and lines[-1].strip() != "":
            lines.append("")
        lines.append("[Settings]")
        start = len(lines) - 1
    end = len(lines)
    for i in range(start + 1, len(lines)):
        if lines[i].lstrip().startswith("[") and lines[i].strip().endswith("]"):
            end = i
            break
    desired = {
        "gtk-cursor-theme-name": str(theme),
        "gtk-cursor-theme-size": str(size),
    }
    found = set()
    for i in range(start + 1, end):
        for key in desired:
            if re.match(r"^\s*%s\s*=" % re.escape(key), lines[i]):
                lines[i] = "%s=%s" % (key, desired[key])
                found.add(key)
                break
    insert_at = end
    for key in ("gtk-cursor-theme-name", "gtk-cursor-theme-size"):
        if key not in found:
            lines.insert(insert_at, "%s=%s" % (key, desired[key]))
            insert_at += 1
    new_text = "\n".join(lines).rstrip() + "\n"
    if original is not None and new_text == original:
        return []
    backups = []
    if original is not None:
        backup = _backup_path(path.parent.name + "-" + path.name, path)
        shutil.copy2(path, backup)
        backups.append(str(backup))
    _ensure_parent(path)
    fd, tmp = tempfile.mkstemp(prefix=path.name + ".", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(new_text)
        if path.exists():
            shutil.copymode(path, tmp)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            try:
                os.unlink(tmp)
            except OSError:
                pass
    return backups


def _gsettings_current(schema, key):
    try:
        res = _run(["gsettings", "get", schema, key], timeout=8)
    except (OSError, subprocess.TimeoutExpired):
        return None, "gsettings unavailable"
    if res.returncode != 0:
        return None, (res.stderr or res.stdout).strip() or "gsettings get failed"
    return res.stdout.strip(), ""


def _unquote_gvariant(value):
    text = str(value or "").strip()
    if text.startswith("@s "):
        text = text[3:].strip()
    if len(text) >= 2 and text[0] in ("'", '"') and text[-1] == text[0]:
        text = text[1:-1].replace("\\'", "'").replace('\\"', '"').replace("\\\\", "\\")
    return text


def _gvariant_string(value):
    text = str(value)
    return "'" + text.replace("\\", "\\\\").replace("'", "\\'") + "'"


def _update_gsettings(theme, size):
    warnings = []
    backups = []
    schema = "org.gnome.desktop.interface"
    raw_theme, err_theme = _gsettings_current(schema, "cursor-theme")
    raw_size, err_size = _gsettings_current(schema, "cursor-size")
    if err_theme or err_size:
        warnings.append(err_theme or err_size)
        return backups, warnings
    cur_theme = _unquote_gvariant(raw_theme)
    try:
        cur_size = int(str(raw_size).strip())
    except ValueError:
        cur_size = -1
    changes = []
    if cur_theme != str(theme):
        changes.append(("cursor-theme", _gvariant_string(theme)))
    if cur_size != int(size):
        changes.append(("cursor-size", str(int(size))))
    if not changes:
        return backups, warnings
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    backup = BACKUP_DIR / ("gsettings-%s-%s.json" % (schema.replace(".", "-"), datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")))
    try:
        backup.write_text(json.dumps({
            "schema": schema,
            "keys": {"cursor-theme": cur_theme, "cursor-size": cur_size},
        }, ensure_ascii=False, indent=2), encoding="utf-8")
        backups.append(str(backup))
    except OSError as exc:
        warnings.append("cannot back up gsettings: %s" % exc)
        return backups, warnings
    for key, value in changes:
        try:
            res = _run(["gsettings", "set", schema, key, value], timeout=8)
        except (OSError, subprocess.TimeoutExpired) as exc:
            warnings.append("gsettings set %s failed: %s" % (key, exc))
            continue
        if res.returncode != 0:
            warnings.append("gsettings set %s failed: %s" % (key, (res.stderr or res.stdout).strip()))
    return backups, warnings


def _theme_is_valid(theme):
    """True when THEME is an installed cursor theme (or the default fallback)."""
    for root in THEME_ROOTS:
        candidate = root / theme
        if not candidate.is_dir():
            continue
        if theme == "default":
            return True
        source = "system" if root == Path("/usr/share/icons") else "user"
        if _scan_theme_meta(candidate, source) is not None:
            return True
    return False


def cmd_apply(args):
    theme = str(args.theme or "").strip()
    try:
        size = int(args.size)
    except (TypeError, ValueError):
        size = -1
    if (not theme or theme in (".", "..") or "/" in theme or "\\" in theme
            or any(ord(ch) < 32 or ord(ch) == 127 for ch in theme) or len(theme) > 120):
        print(json.dumps({"ok": False, "error": "Некоректна назва теми"}, ensure_ascii=False))
        return 1
    if size not in ALLOWED_SIZES:
        print(json.dumps({"ok": False, "error": "Непідтримуваний розмір курсора"}, ensure_ascii=False))
        return 1
    if not _theme_is_valid(theme):
        print(json.dumps({"ok": False, "error": "Тему курсора не знайдено або вона пошкоджена"}, ensure_ascii=False))
        return 1

    warnings = []
    backups = []
    try:
        res = _run(["hyprctl", "setcursor", theme, str(size)], timeout=15)
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(json.dumps({"ok": False, "error": "hyprctl недоступний: %s" % exc}, ensure_ascii=False))
        return 1
    out = (res.stdout or "") + (res.stderr or "")
    if res.returncode != 0 or _hyprctl_error(out):
        print(json.dumps({"ok": False, "error": out.strip() or "hyprctl setcursor failed"}, ensure_ascii=False))
        return 1

    # XCURSOR_THEME / XCURSOR_SIZE for new processes, via Hyprland's Lua API.
    try:
        lua = ('hl.env("XCURSOR_THEME", %s); hl.env("XCURSOR_SIZE", "%d"); '
               'hl.env("HYPRCURSOR_THEME", %s); hl.env("HYPRCURSOR_SIZE", "%d")') % (
                   _lua_quote(theme), size, _lua_quote(theme), size)
        env_res = _run(["hyprctl", "eval", lua], timeout=10)
        if env_res.returncode != 0 or _hyprctl_error((env_res.stdout or "") + (env_res.stderr or "")):
            warnings.append("XCURSOR_THEME/XCURSOR_SIZE: Hyprland не прийняв runtime-зміну env")
    except (OSError, subprocess.TimeoutExpired) as exc:
        warnings.append("XCURSOR_THEME/XCURSOR_SIZE: %s" % exc)

    for version in ("gtk-3.0", "gtk-4.0"):
        path = HOME / ".config" / version / "settings.ini"
        try:
            backups.extend(_update_gtk_settings(path, theme, size))
        except Exception as exc:
            warnings.append("%s: %s" % (version, exc))

    gtk_backups, gtk_warnings = _update_gsettings(theme, size)
    backups.extend(gtk_backups)
    warnings.extend(gtk_warnings)

    print(json.dumps({
        "ok": True,
        "theme": theme,
        "size": size,
        "warnings": warnings,
        "backups": backups,
    }, ensure_ascii=False))
    return 0


# ---------------------------------------------------------------------------
# Archive / folder validation and installation
# ---------------------------------------------------------------------------

def _norm_rel(name):
    if not name:
        return None
    value = str(name).replace("\\", "/")
    if value.startswith("/"):
        return None
    parts = []
    for part in value.split("/"):
        if part in ("", "."):
            continue
        if part == "..":
            return None
        if "\x00" in part:
            return None
        parts.append(part)
    if not parts:
        return None
    return "/".join(parts)


def _allowed_relative(rel, extra_dirs):
    parts = rel.split("/")
    if len(parts) == 1:
        if parts[0] in ALLOWED_ROOT_FILES:
            return True
        return bool(re.match(r"^preview[-A-Za-z0-9_]*\.(png|jpe?g|svg)$", parts[0], re.I))
    return parts[0] in extra_dirs


class ArchiveSource:
    """Safe read-only view over a zip/tar archive (no extraction on open)."""

    def __init__(self, path):
        self.path = Path(path)
        self.kind = None
        self.zip = None
        self.tar = None
        self.entries = []
        self._open()

    def _open(self):
        # Detect format by content, not by file extension: downloads are stored
        # with a neutral cache suffix and some source URLs have no extension.
        try:
            if zipfile.is_zipfile(self.path):
                self.kind = "zip"
                self.zip = zipfile.ZipFile(self.path, "r")
                for info in self.zip.infolist():
                    if info.is_dir():
                        continue
                    rel = _norm_rel(info.filename)
                    if rel is None:
                        continue
                    self.entries.append({"rel": rel, "kind": "file", "size": int(info.file_size or 0), "entry": info})
                return
        except OSError as exc:
            raise RuntimeError("не вдалося відкрити архів: %s" % exc)
        try:
            self.tar = tarfile.open(self.path, "r:*")
        except (tarfile.TarError, OSError, EOFError) as exc:
            raise RuntimeError("непідтримуваний формат архіву (підтримуються zip, tar, tar.gz, tar.xz, tar.bz2): %s" % exc)
        self.kind = "tar"
        for member in self.tar.getmembers():
            rel = _norm_rel(member.name)
            if rel is None:
                continue
            if member.isfile():
                kind = "file"
            elif member.issym():
                kind = "symlink"
            elif member.islnk():
                kind = "hardlink"
            else:
                continue
            self.entries.append({
                "rel": rel, "kind": kind, "size": int(member.size or 0),
                "entry": member, "link": str(member.linkname or ""),
            })

    def close(self):
        try:
            if self.zip:
                self.zip.close()
        except Exception:
            pass
        try:
            if self.tar:
                self.tar.close()
        except Exception:
            pass

    def read_entry(self, entry, max_bytes=MAX_SINGLE_FILE_BYTES):
        if self.kind == "zip":
            with self.zip.open(entry["entry"], "r") as handle:
                data = handle.read(max_bytes + 1)
            if len(data) > max_bytes:
                raise RuntimeError("файл завеликий")
            return data
        handle = self.tar.extractfile(entry["entry"])
        if handle is None:
            raise RuntimeError("не вдалося прочитати файл з архіву")
        with handle:
            data = handle.read(max_bytes + 1)
        if len(data) > max_bytes:
            raise RuntimeError("файл завеликий")
        return data


def _strip_single_root(entries):
    first = set()
    for entry in entries:
        first.add(entry["rel"].split("/")[0])
    if len(first) == 1:
        root = next(iter(first))
        prefix = root + "/"
        if all(e["rel"].startswith(prefix) for e in entries):
            for entry in entries:
                entry["rel"] = entry["rel"][len(prefix):]
                if entry["kind"] == "hardlink" and entry.get("link", "").startswith(prefix):
                    entry["link"] = entry["link"][len(prefix):]
    return entries


def _subpath_view(entries, subpath):
    if not subpath:
        return entries
    sp = _norm_rel(subpath)
    if not sp:
        raise RuntimeError("некоректний шлях теми в архіві")
    prefix = sp + "/"
    out = []
    for entry in entries:
        if entry["rel"].startswith(prefix):
            copy = dict(entry)
            copy["rel"] = entry["rel"][len(prefix):]
            if copy.get("kind") == "hardlink" and copy.get("link", "").startswith(prefix):
                copy["link"] = copy["link"][len(prefix):]
            out.append(copy)
    return out


def _detect_theme_root(entries):
    candidates = set()
    for entry in entries:
        rel = entry["rel"]
        if rel in ("index.theme", "manifest.hl"):
            parent = ""
            if parent not in candidates and _looks_like_theme(entries, parent):
                candidates.add(parent)
                continue
        if rel.endswith("/index.theme") or rel.endswith("/manifest.hl"):
            parent = posixpath.dirname(rel)
            if parent not in candidates and _looks_like_theme(entries, parent):
                candidates.add(parent)
    if not candidates:
        return ""
    return sorted(candidates, key=lambda p: (0 if p == "" else p.count("/") + 1, p))[0]


def _looks_like_theme(entries, parent):
    prefix = (parent + "/") if parent else ""
    has_meta = False
    has_cursors = False
    for entry in entries:
        rel = entry["rel"]
        if not rel.startswith(prefix):
            continue
        rest = rel[len(prefix):]
        if rest in ("index.theme", "manifest.hl"):
            has_meta = True
        if rest.startswith(("cursors/", "hyprcursors/")):
            has_cursors = True
    return has_meta and has_cursors


def _validate_staged_theme(staged):
    staged = Path(staged)
    manifest = _parse_manifest(staged / "manifest.hl") if (staged / "manifest.hl").is_file() else {"valid": False}
    hypr_dir = staged / manifest.get("cursors_directory", "hyprcursors")
    hypr_count = 0
    if manifest.get("valid") and hypr_dir.is_dir():
        hypr_count = sum(1 for p in hypr_dir.iterdir() if p.is_file() and p.suffix.lower() == ".hlc")
    xdir = staged / "cursors"
    xcursor_count = 0
    xcursor_valid = 0
    if xdir.is_dir():
        for p in xdir.iterdir():
            if p.is_file():
                xcursor_count += 1
                if xcursor_valid < 4 and _is_xcursor_file(p):
                    xcursor_valid += 1
    index_path = staged / "index.theme"
    index_ok = False
    name = ""
    if index_path.is_file():
        text = index_path.read_text(encoding="utf-8", errors="replace")
        index_ok = "[Icon Theme]" in text and len(text.strip()) > 0
        name = _read_index_name(index_path)
    if not name and manifest.get("name"):
        name = manifest["name"]
    hypr_ok = manifest.get("valid") and hypr_count > 0
    xcursor_ok = xcursor_valid > 0
    if not (hypr_ok or xcursor_ok):
        raise RuntimeError("у темі немає коректних файлів курсорів (cursors/ або hyprcursors/)")
    if not index_ok and not (manifest.get("valid") and manifest.get("name")):
        raise RuntimeError("у темі немає коректного index.theme або manifest.hl")
    return {
        "name": name or "Theme",
        "formats": (["hyprcursor"] if hypr_ok else []) + (["xcursor"] if xcursor_ok else []),
        "xcursor_count": xcursor_count,
        "hyprcursor_count": hypr_count,
    }


def _safe_target(root, rel):
    target = (root / rel).resolve()
    root_resolved = root.resolve()
    if root_resolved != target and root_resolved not in target.parents:
        raise RuntimeError("небезпечний шлях у архіві")
    return target


def _is_script_data(rel, data):
    """Skip scripts/executables even if they are placed inside a cursor dir."""
    if str(rel).lower().endswith(SCRIPT_EXTENSIONS):
        return True
    return bytes(data[:2]) == b"#!"


def _stage_entries(source, entries, staging, extra_dirs):
    """Write whitelisted theme files from entries into staging."""
    staging = Path(staging)
    staging.mkdir(parents=True, exist_ok=True)
    selected = []
    links = []
    total = 0
    count = 0
    for entry in entries:
        rel = entry["rel"]
        if entry["kind"] in ("symlink", "hardlink"):
            if _allowed_relative(rel, extra_dirs):
                links.append(entry)
            continue
        if entry["kind"] != "file":
            continue
        if not _allowed_relative(rel, extra_dirs):
            continue
        if entry["size"] > MAX_SINGLE_FILE_BYTES:
            raise RuntimeError("файл у тематичному архіві завеликий: %s" % rel)
        total += entry["size"]
        count += 1
        if count > MAX_ARCHIVE_MEMBERS or total > MAX_TOTAL_BYTES:
            raise RuntimeError("архів перевищує ліміти розпакування")
        selected.append(entry)
    if not selected and not links:
        raise RuntimeError("в архіві не знайдено файлів теми")
    if len(links) > 5000:
        links = links[:5000]
    written = set()
    actual_total = 0
    for entry in selected:
        rel = entry["rel"]
        target = _safe_target(staging, rel)
        data = source.read_entry(entry)
        if _is_script_data(rel, data):
            continue
        actual_total += len(data)
        if actual_total > MAX_TOTAL_BYTES:
            raise RuntimeError("архів перевищує ліміт розпакування")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        written.add(rel)
    # Materialize safe internal symlinks/hardlinks by copying the target file.
    # Repeat passes so a link to another link resolves once its target exists.
    pending = list(links)
    while pending:
        next_pending = []
        progressed = False
        for link in pending:
            rel = link["rel"]
            if rel in written:
                continue
            raw_target = str(link.get("link") or "").replace("\\", "/")
            if not raw_target or raw_target.startswith("/"):
                continue
            tries = [posixpath.normpath(posixpath.join(posixpath.dirname(rel), raw_target))]
            if link["kind"] == "hardlink":
                tries.insert(0, posixpath.normpath(raw_target))
            resolved = None
            for candidate in tries:
                if candidate.startswith("../") or candidate == ".." or candidate.startswith("/"):
                    continue
                if candidate in written:
                    resolved = candidate
                    break
            if resolved is None or not _allowed_relative(rel, extra_dirs):
                next_pending.append(link)
                continue
            src = staging / resolved
            dst = _safe_target(staging, rel)
            if not src.is_file():
                next_pending.append(link)
                continue
            try:
                data = src.read_bytes()
            except OSError:
                next_pending.append(link)
                continue
            if _is_script_data(rel, data):
                progressed = True
                continue
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(data)
            written.add(rel)
            progressed = True
        if not progressed:
            break
        pending = next_pending


def _manifest_dirs_for_entries(entries_view, source):
    extra = set(ALLOWED_DIRS)
    for entry in entries_view:
        if entry["rel"] == "manifest.hl" and entry["kind"] == "file":
            try:
                data = source.read_entry(entry, 65536)
                for line in data.decode("utf-8", "replace").splitlines():
                    if "=" in line:
                        key, value = line.split("=", 1)
                        if key.strip() == "cursors_directory":
                            value = value.strip().strip('"')
                            if re.match(r"^[A-Za-z0-9._-]+$", value):
                                extra.add(value)
            except Exception:
                pass
            break
    return extra


def _stage_archive_into(archive_path, subpath, staging, original_name="", root_metadata=None):
    source = ArchiveSource(archive_path)
    try:
        all_entries = _strip_single_root(source.entries)
        view = _subpath_view(all_entries, subpath) if subpath else all_entries
        if not subpath:
            detected = _detect_theme_root(view)
            if detected:
                view = _subpath_view(view, detected)
            original_name = original_name or detected
        if not view:
            raise RuntimeError("у архіві не знайдено тему")
        extra = _manifest_dirs_for_entries(view, source)
        _stage_entries(source, view, staging, extra)
        if root_metadata:
            # Whitelisted metadata files stored outside the selected subpath
            # (e.g. Adwaita's index.theme at the archive root).
            wanted = {name for name in root_metadata if name in ALLOWED_ROOT_FILES}
            meta_entries = []
            for entry in all_entries:
                if (entry["kind"] == "file" and entry["rel"] in wanted
                        and not (Path(staging) / entry["rel"]).exists()):
                    meta_entries.append(dict(entry))
            if meta_entries:
                _stage_entries(source, meta_entries, staging, set(ALLOWED_DIRS))
        return original_name
    finally:
        source.close()


def _copy_local_theme_dir(src_dir, staging):
    src_dir = Path(src_dir)
    if not src_dir.is_dir():
        raise RuntimeError("папка теми не знайдена")
    src_root = src_dir.resolve()
    extra = set(ALLOWED_DIRS)
    manifest = src_dir / "manifest.hl"
    if manifest.is_file():
        info = _parse_manifest(manifest)
        if info.get("valid"):
            extra.add(info.get("cursors_directory", "hyprcursors"))
    total = 0
    count = 0
    for current, dirs, files in os.walk(src_dir, followlinks=False):
        current_path = Path(current)
        # Do not descend outside whitelisted top-level data directories.
        rel_dir = current_path.relative_to(src_dir)
        if rel_dir != Path("."):
            top = rel_dir.parts[0]
            if top not in extra:
                dirs[:] = []
                continue
        for filename in files:
            if count >= MAX_ARCHIVE_MEMBERS:
                raise RuntimeError("забагато файлів у папці теми")
            src_file = current_path / filename
            rel_path = src_file.relative_to(src_dir).as_posix()
            if not _allowed_relative(rel_path, extra):
                continue
            try:
                resolved = src_file.resolve()
                if resolved != src_root and src_root not in resolved.parents:
                    continue
                if not resolved.is_file() or resolved.stat().st_size > MAX_SINGLE_FILE_BYTES:
                    continue
                data = resolved.read_bytes()
            except OSError:
                continue
            if _is_script_data(rel_path, data):
                continue
            total += len(data)
            count += 1
            if total > MAX_TOTAL_BYTES:
                raise RuntimeError("папка теми перевищує ліміт розміру")
            target = _safe_target(staging, rel_path)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)


def _install_staged(staging, install_name, collection=False):
    install_name = _safe_theme_name(install_name)
    if not install_name:
        raise RuntimeError("не вдалося визначити назву теми")
    DEST_ROOT.mkdir(parents=True, exist_ok=True)
    # Never overwrite/shadow an existing theme with the same directory name.
    for root in THEME_ROOTS:
        target = root / install_name
        if target.exists():
            raise RuntimeError("тема «%s» вже встановлена" % install_name)
    final = DEST_ROOT / install_name
    if final.exists():
        raise RuntimeError("тема «%s» вже встановлена" % install_name)
    try:
        # mkdtemp uses 0700; installed theme directories should be 0755.
        os.chmod(staging, 0o755)
    except OSError:
        pass
    os.replace(str(staging), str(final))
    return final


def _derive_install_name(staged, info, original_name=""):
    candidate = _safe_theme_name(info.get("name") or "")
    if candidate:
        return re.sub(r"\s+", "-", candidate)
    if original_name:
        base = posixpath.basename(original_name.rstrip("/"))
        if base and base not in ("dist", "theme", "cursors", "src", "Adwaita"):
            safe = _safe_theme_name(base)
            if safe:
                return re.sub(r"\s+", "-", safe)
    return "Custom-Cursor"


def _theme_display_name(staged):
    index_path = staged / "index.theme"
    if index_path.is_file():
        name = _read_index_name(index_path)
        if name:
            return name
    manifest = _parse_manifest(staged / "manifest.hl") if (staged / "manifest.hl").is_file() else {}
    return manifest.get("name", "")


def _stage_temp_dir():
    DEST_ROOT.mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix=".qsua-cursor-stage-", dir=str(DEST_ROOT)))


def cmd_install(args):
    path = Path(os.path.expanduser(args.path)).resolve()
    if not path.exists():
        print(json.dumps({"ok": False, "error": "шлях не існує"}, ensure_ascii=False))
        return 1
    staging = None
    try:
        staging = _stage_temp_dir()
        original_name = ""
        if path.is_dir():
            _copy_local_theme_dir(path, staging)
            original_name = path.name
        else:
            original_name = _stage_archive_into(path, "", staging, original_name=path.stem)
        info = _validate_staged_theme(staging)
        install_name = _derive_install_name(staging, info, original_name)
        final = _install_staged(staging, install_name)
        staging = None
        print(json.dumps({
            "ok": True,
            "installed": [{
                "id": final.name,
                "name": _theme_display_name(final) or info["name"],
                "path": str(final),
                "formats": info["formats"],
            }],
        }, ensure_ascii=False))
        return 0
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        return 1
    finally:
        if staging is not None and staging.exists():
            shutil.rmtree(staging, ignore_errors=True)


def _pick_path(kind):
    if shutil.which("kdialog"):
        if kind == "folder":
            cmd = ["kdialog", "--getexistingdirectory", str(HOME)]
        else:
            cmd = ["kdialog", "--getopenfilename", str(HOME),
                   "Cursor themes (*.zip *.tar *.tar.gz *.tgz *.tar.xz *.tar.bz2)"]
    elif shutil.which("zenity"):
        if kind == "folder":
            cmd = ["zenity", "--file-selection", "--directory", "--title=Виберіть папку теми"]
        else:
            cmd = ["zenity", "--file-selection", "--title=Виберіть архів теми",
                   "--file-filter=Cursor themes | *.zip *.tar *.tar.gz *.tgz *.tar.xz *.tar.bz2"]
    else:
        return None, "kdialog/zenity не знайдено — вкажіть шлях вручну"
    try:
        res = _run(cmd, timeout=300)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return None, str(exc)
    if res.returncode != 0:
        return None, ""
    value = (res.stdout or "").strip().splitlines()
    return (value[0].strip() if value else ""), ""


def cmd_pick(args):
    path, error = _pick_path(args.kind)
    if path:
        print(json.dumps({"ok": True, "path": path}, ensure_ascii=False))
        return 0
    print(json.dumps({"ok": False, "cancelled": not error, "error": error}, ensure_ascii=False))
    return 0 if not error else 1


# ---------------------------------------------------------------------------
# Collection download
# ---------------------------------------------------------------------------

def _collection_installed(item):
    names = {str(n).lower() for n in item.get("installed_names", [])}
    names.add(item["install_name"].lower())
    roots = THEME_ROOTS
    for root in roots:
        if (root / item["install_name"]).exists():
            return True
    for theme in discover_themes_no_preview():
        if theme["id"].lower() in names or theme["name"].lower() in names:
            return True
    return False


def discover_themes_no_preview():
    themes = []
    seen = set()
    for root in THEME_ROOTS:
        if not root.is_dir():
            continue
        try:
            entries = sorted(root.iterdir(), key=lambda p: p.name.lower())
        except OSError:
            continue
        for entry in entries:
            if entry.name in seen or not entry.is_dir():
                continue
            source = "system" if root == Path("/usr/share/icons") else "user"
            info = _scan_theme_meta(entry, source)
            if info:
                seen.add(entry.name)
                themes.append(info)
    return themes


def _scan_theme_meta(theme_dir, source):
    manifest_path = theme_dir / "manifest.hl"
    manifest = _parse_manifest(manifest_path) if manifest_path.is_file() else {"valid": False}
    hypr_ok = False
    if manifest.get("valid"):
        cdir = theme_dir / manifest.get("cursors_directory", "hyprcursors")
        if cdir.is_dir():
            try:
                hypr_ok = any(p.is_file() and p.suffix.lower() == ".hlc" for p in cdir.iterdir())
            except OSError:
                hypr_ok = False
    xdir = theme_dir / "cursors"
    xcursor_ok = False
    if xdir.is_dir():
        try:
            for p in list(xdir.iterdir())[:200]:
                if p.is_file() and _is_xcursor_file(p):
                    xcursor_ok = True
                    break
        except OSError:
            pass
    if not (hypr_ok or xcursor_ok):
        return None
    name = _read_index_name(theme_dir / "index.theme") or manifest.get("name") or theme_dir.name
    if theme_dir.name == "Breeze_Snow" and name.lower() == "breeze light":
        name = "Breeze Snow"
    return {"id": theme_dir.name, "name": name, "source": source, "formats": []}


def _emit(event):
    print(json.dumps(event, ensure_ascii=False), flush=True)


def _url_available(url):
    headers = {"User-Agent": "QuickShellUA-cursor-installer/1.0"}
    for method in ("HEAD", "GET"):
        try:
            req = urllib.request.Request(url, method=method, headers=headers)
            if method == "GET":
                req.add_header("Range", "bytes=0-0")
            with urllib.request.urlopen(req, timeout=25) as response:
                code = getattr(response, "status", response.getcode())
                if 200 <= code < 400:
                    return True, ""
                return False, "HTTP %s" % code
        except urllib.error.HTTPError as exc:
            if method == "HEAD" and exc.code in (403, 405, 501):
                continue
            return False, "HTTP %s" % exc.code
        except Exception as exc:
            if method == "HEAD":
                continue
            return False, str(exc)
    return False, "недоступне джерело"


def _download_to_temp(url, cache_dir, progress_cb):
    import hashlib
    key = hashlib.sha256(url.encode("utf-8")).hexdigest()[:24]
    target = Path(cache_dir) / (key + ".archive")
    if target.is_file() and target.stat().st_size > 0:
        return target
    headers = {"User-Agent": "QuickShellUA-cursor-installer/1.0"}
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=60) as response:
            total = int(response.headers.get("Content-Length") or 0)
            if total > MAX_DOWNLOAD_BYTES:
                raise RuntimeError("архів завеликий (%.1f MB)" % (total / 1048576.0))
            done = 0
            last_emit = 0.0
            with open(target, "wb") as handle:
                while True:
                    chunk = response.read(65536)
                    if not chunk:
                        break
                    done += len(chunk)
                    if done > MAX_DOWNLOAD_BYTES:
                        raise RuntimeError("архів перевищує ліміт розміру")
                    handle.write(chunk)
                    now = time.monotonic()
                    if now - last_emit >= 0.25:
                        last_emit = now
                        fraction = (done / total) if total > 0 else 0.0
                        progress_cb(fraction, done, total)
            progress_cb(1.0 if total > 0 else 0.5, done, total)
        return target
    except Exception:
        try:
            if target.exists():
                target.unlink()
        except OSError:
            pass
        raise


def cmd_download_collection(_args):
    total_items = len(COLLECTION)
    summary = {"done": 0, "skipped": 0, "failed": 0}
    download_dir = Path(tempfile.mkdtemp(prefix="qsua-cursor-downloads-"))
    _emit({"event": "start", "total": total_items})
    installed_cache = None
    try:
        installed_cache = {t["id"].lower() for t in discover_themes_no_preview()}
        installed_names = set(installed_cache)
        for t in discover_themes_no_preview():
            installed_names.add(t["name"].lower())
    except Exception:
        installed_names = set()

    def _is_installed(item):
        names = {str(n).lower() for n in item.get("installed_names", [])}
        names.add(item["install_name"].lower())
        if installed_names & names:
            return True
        return any((root / item["install_name"]).exists() for root in THEME_ROOTS)

    try:
        for index, item in enumerate(COLLECTION):
            key = item["key"]
            total = total_items
            base_overall = float(index) / total

            def item_event(status, progress=0.0, message="", overall=None):
                _emit({
                    "event": "theme",
                    "key": key,
                    "name": item["name"],
                    "status": status,
                    "progress": max(0.0, min(1.0, float(progress))),
                    "overall": max(0.0, min(1.0, base_overall + (1.0 / total) * max(0.0, min(1.0, float(progress))))) if overall is None else overall,
                    "message": message,
                })

            if _is_installed(item):
                summary["skipped"] += 1
                item_event("skipped", 1.0, "already installed")
                continue

            staging = None
            try:
                item_event("checking", 0.02)
                parts = item.get("parts", [])
                if not parts:
                    raise RuntimeError("немає джерела завантаження")
                for part in parts:
                    ok, error = _url_available(part["url"])
                    if not ok:
                        raise RuntimeError("джерело недоступне: %s" % error)

                staging = _stage_temp_dir()
                part_count = len(parts)
                for pindex, part in enumerate(parts):
                    def part_progress(fraction, _done=0, _total=0, pindex=pindex):
                        item_progress = (pindex + max(0.0, min(1.0, fraction))) / part_count
                        item_event("downloading", item_progress, "", base_overall + (1.0 / total) * item_progress * 0.95)

                    item_event("downloading", pindex / part_count, "", base_overall + (1.0 / total) * (pindex / part_count) * 0.95)
                    archive = _download_to_temp(part["url"], download_dir, part_progress)
                    item_event("verifying", (pindex + 0.9) / part_count, "", base_overall + (1.0 / total) * ((pindex + 0.9) / part_count) * 0.95)
                    _stage_archive_into(archive, part.get("subpath", ""), staging,
                                        original_name=item["name"],
                                        root_metadata=part.get("root_metadata"))

                item_event("installing", 0.96, "", base_overall + (1.0 / total) * 0.96)
                info = _validate_staged_theme(staging)
                final = _install_staged(staging, item["install_name"], collection=True)
                staging = None
                # Refresh installed names so a later theme in the list sees it.
                installed_names.add(final.name.lower())
                installed_names.add((_theme_display_name(final) or info["name"]).lower())
                summary["done"] += 1
                item_event("done", 1.0, "", 1.0 if index == total - 1 else base_overall + (1.0 / total))
            except Exception as exc:
                summary["failed"] += 1
                item_event("failed", 1.0, str(exc), base_overall + (1.0 / total))
            finally:
                if staging is not None and staging.exists():
                    shutil.rmtree(staging, ignore_errors=True)
    finally:
        shutil.rmtree(download_dir, ignore_errors=True)
    _emit({
        "event": "done",
        "total": total_items,
        "done": summary["done"],
        "skipped": summary["skipped"],
        "failed": summary["failed"],
        "overall": 1.0,
    })
    return 0


def cmd_check_sources(_args):
    result = []
    seen = {}
    for item in COLLECTION:
        for part in item.get("parts", []):
            url = part["url"]
            if url not in seen:
                ok, error = _url_available(url)
                seen[url] = {"ok": ok, "error": error}
            result.append({"key": item["key"], "url": url, "ok": seen[url]["ok"], "error": seen[url]["error"]})
    print(json.dumps({"ok": all(x["ok"] for x in result), "sources": result}, ensure_ascii=False))
    return 0 if all(x["ok"] for x in result) else 1


def main():
    parser = argparse.ArgumentParser(description="QuickShellUA cursor helper")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("scan")
    p.set_defaults(func=cmd_scan)
    p = sub.add_parser("apply")
    p.add_argument("theme")
    p.add_argument("size")
    p.set_defaults(func=cmd_apply)
    p = sub.add_parser("install")
    p.add_argument("path")
    p.set_defaults(func=cmd_install)
    p = sub.add_parser("pick")
    p.add_argument("kind", choices=["archive", "folder"])
    p.set_defaults(func=cmd_pick)
    p = sub.add_parser("download-collection")
    p.set_defaults(func=cmd_download_collection)
    p = sub.add_parser("check-sources")
    p.set_defaults(func=cmd_check_sources)
    args = parser.parse_args()
    sys.exit(args.func(args) or 0)


if __name__ == "__main__":
    main()
