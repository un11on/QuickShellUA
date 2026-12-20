#!/usr/bin/env python3
"""XDG desktop application scanner/launcher for the Command Palette.

The helper is intentionally self-contained (Python standard library only):
  - discovers .desktop files from XDG_DATA_HOME/XDG_DATA_DIRS plus the
    standard Arch/CachyOS locations and Flatpak/Snap export directories;
  - applies XDG precedence (user files override system files, Hidden=true
    suppresses a lower-priority entry with the same desktop file ID);
  - parses the [Desktop Entry] group, localized keys, list fields and the
    Exec quoting/field-code rules;
  - filters Hidden, NoDisplay, OnlyShowIn/NotShowIn and failing TryExec;
  - caches the parsed result on disk keyed by file metadata and environment;
  - launches an entry without a shell (argv list), wrapping Terminal=true
    entries in an available terminal emulator and honouring Path=.

Usage:
  desktop_apps.py scan
  desktop_apps.py launch [--dry-run] <desktop-id>

`scan` prints a JSON object: {"version": 2, "signature": "...", "apps": [...]}.
`launch` re-reads the desktop entry before spawning it, so a removed/updated
desktop file is handled gracefully without restarting Quickshell.
"""

from __future__ import annotations

import hashlib
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
from typing import Dict, Iterable, List, Optional, Tuple

CACHE_VERSION = 2
DESKTOP_SUFFIX = ".desktop"


# ---------------------------------------------------------------------------
# XDG locations
# ---------------------------------------------------------------------------
def _add_unique(paths: List[str], path: str) -> None:
    if not path:
        return
    normalized = os.path.normpath(os.path.expanduser(path))
    if normalized not in paths:
        paths.append(normalized)


def xdg_application_dirs() -> List[str]:
    """Return application directories in desktop-entry precedence order."""
    home = os.path.expanduser("~")
    dirs: List[str] = []

    # User data first (XDG_DATA_HOME, then the standard ~/.local/share path so
    # both are honoured even if XDG_DATA_HOME points somewhere else).
    data_home = os.environ.get("XDG_DATA_HOME", "").strip()
    if data_home:
        _add_unique(dirs, os.path.join(data_home, "applications"))
    _add_unique(dirs, os.path.join(home, ".local", "share", "applications"))
    _add_unique(dirs, os.path.join(home, ".local", "share", "flatpak", "exports", "share", "applications"))

    # Configured system data directories.
    data_dirs = os.environ.get("XDG_DATA_DIRS", "").strip()
    if not data_dirs:
        data_dirs = "/usr/local/share:/usr/share"
    for entry in data_dirs.split(":"):
        entry = entry.strip()
        if entry:
            _add_unique(dirs, os.path.join(entry, "applications"))

    # Standard fallbacks for Arch/CachyOS and Flatpak/Snap installations (no-ops
    # when already supplied by XDG_DATA_DIRS; deduplicated above).
    _add_unique(dirs, "/var/lib/flatpak/exports/share/applications")
    _add_unique(dirs, "/var/lib/snapd/desktop/applications")
    _add_unique(dirs, "/usr/local/share/applications")
    _add_unique(dirs, "/usr/share/applications")
    return dirs


def _collect_desktop_files(dirs: Iterable[str]) -> List[Tuple[str, str, int]]:
    """Collect unique desktop IDs in precedence order.

    Returns tuples (desktop_id, file_path, directory_index). The first file
    found for an ID wins; a higher-priority Hidden=true file therefore hides
    the lower-priority one.
    """
    seen = set()
    result: List[Tuple[str, str, int]] = []
    for dir_index, base in enumerate(dirs):
        if not os.path.isdir(base):
            continue
        for root, subdirs, files in os.walk(base):
            subdirs.sort()
            files.sort()
            for filename in files:
                if not filename.endswith(DESKTOP_SUFFIX):
                    continue
                full_path = os.path.join(root, filename)
                relative = os.path.relpath(full_path, base)
                stem = relative[:-len(DESKTOP_SUFFIX)]
                desktop_id = stem.replace(os.sep, "-")
                if not desktop_id or desktop_id in seen:
                    continue
                seen.add(desktop_id)
                result.append((desktop_id, full_path, dir_index))
    return result


# ---------------------------------------------------------------------------
# Locale + desktop environment handling
# ---------------------------------------------------------------------------
def _locale_candidates() -> List[str]:
    """Locale candidates in the order used for localized desktop keys."""
    candidates: List[str] = []
    raw_values: List[str] = []
    for var in ("LC_ALL", "LC_MESSAGES", "LANG", "LANGUAGE"):
        value = os.environ.get(var, "")
        if not value:
            continue
        if var == "LANGUAGE":
            raw_values.extend(part for part in value.split(":") if part)
        else:
            raw_values.append(value)

    def add(candidate: str) -> None:
        candidate = candidate.strip()
        if candidate and candidate not in candidates:
            candidates.append(candidate)

    for raw in raw_values:
        # Strip encoding (.UTF-8 etc), keep modifier (@latin, @euro).
        tag = raw.split(".", 1)[0].strip()
        if not tag or tag in ("C", "POSIX"):
            continue
        modifier = ""
        if "@" in tag:
            tag, modifier = tag.split("@", 1)
            modifier = "@" + modifier
        language = tag.split("_", 1)[0]
        if not language:
            continue
        if "_" in tag:
            add(tag + modifier)
            add(tag)
        if modifier:
            add(language + modifier)
        add(language)
    return candidates


def _current_desktops() -> List[str]:
    current = os.environ.get("XDG_CURRENT_DESKTOP", "").strip()
    if not current:
        current = os.environ.get("XDG_SESSION_DESKTOP", "").strip()
    result: List[str] = []
    for part in current.split(":"):
        part = part.strip()
        if part and part not in result:
            result.append(part)
    return result


# ---------------------------------------------------------------------------
# Desktop Entry parsing
# ---------------------------------------------------------------------------
def _unescape_string(value: str) -> str:
    """Apply the Desktop Entry general string escape rules."""
    if not value or "\\" not in value:
        return value
    mapping = {"s": " ", "n": "\n", "t": "\t", "r": "\r", "\\": "\\"}
    out: List[str] = []
    i = 0
    length = len(value)
    while i < length:
        ch = value[i]
        if ch == "\\" and i + 1 < length:
            nxt = value[i + 1]
            if nxt in mapping:
                out.append(mapping[nxt])
                i += 2
                continue
            out.append(ch)
            out.append(nxt)
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _split_list(value: str) -> List[str]:
    """Split a semicolon-separated Desktop Entry list and unescape items."""
    if not value:
        return []
    items: List[str] = []
    current: List[str] = []
    i = 0
    length = len(value)
    while i < length:
        ch = value[i]
        if ch == "\\" and i + 1 < length:
            nxt = value[i + 1]
            if nxt == ";":
                current.append(";")
                i += 2
                continue
            current.append(ch)
            current.append(nxt)
            i += 2
            continue
        if ch == ";":
            item = "".join(current).strip()
            if item:
                items.append(_unescape_string(item))
            current = []
            i += 1
            continue
        current.append(ch)
        i += 1
    item = "".join(current).strip()
    if item:
        items.append(_unescape_string(item))
    return items


def parse_desktop_file(path: str) -> Optional[Dict[str, str]]:
    """Parse only the [Desktop Entry] group of a .desktop file."""
    try:
        with open(path, "r", encoding="utf-8-sig", errors="replace") as handle:
            lines = handle.read().splitlines()
    except (OSError, ValueError):
        return None

    data: Dict[str, str] = {}
    in_desktop_entry = False
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("[") and stripped.endswith("]"):
            in_desktop_entry = stripped == "[Desktop Entry]"
            continue
        if not in_desktop_entry or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if not key:
            continue
        data[key] = value.strip()
    return data or None


def _lookup_raw(data: Dict[str, str], key: str, locales: List[str]) -> str:
    for locale in locales:
        localized = data.get("%s[%s]" % (key, locale))
        if localized is not None and localized.strip() != "":
            return localized
    return data.get(key, "")


def _lookup(data: Dict[str, str], key: str, locales: List[str]) -> str:
    return _unescape_string(_lookup_raw(data, key, locales))


def _lookup_list(data: Dict[str, str], key: str, locales: List[str]) -> List[str]:
    return _split_list(_lookup_raw(data, key, locales))


def _is_true(value: Optional[str]) -> bool:
    return str(value or "").strip().lower() == "true"


def _tryexec_exists(value: str) -> bool:
    candidate = value.strip()
    if not candidate:
        return True
    if (candidate.startswith('"') and candidate.endswith('"')) or (
        candidate.startswith("'") and candidate.endswith("'")
    ):
        candidate = candidate[1:-1]
    if "/" in candidate:
        candidate = os.path.expanduser(candidate)
        return os.path.isfile(candidate) and os.access(candidate, os.X_OK)
    return shutil.which(candidate) is not None


def _parse_exec_argv(command: str) -> List[str]:
    """Tokenize an Exec value after the general string unescape rules."""
    args: List[str] = []
    current: List[str] = []
    token_started = False
    quote: Optional[str] = None
    i = 0
    length = len(command)
    while i < length:
        ch = command[i]
        if quote is not None:
            if ch == quote:
                quote = None
                i += 1
                continue
            if ch == "\\" and i + 1 < length:
                nxt = command[i + 1]
                if quote == '"' and nxt in ('"', "\\", "`", "$"):
                    current.append(nxt)
                    i += 2
                    continue
                # Preserve unknown/backslash escapes for the target program.
                current.append(ch)
                i += 1
                continue
            current.append(ch)
            i += 1
            continue
        if ch.isspace():
            if token_started:
                args.append("".join(current))
                current = []
                token_started = False
            i += 1
            continue
        if ch in ('"', "'"):
            quote = ch
            token_started = True
            i += 1
            continue
        if ch == "\\" and i + 1 < length:
            current.append(command[i + 1])
            token_started = True
            i += 2
            continue
        current.append(ch)
        token_started = True
        i += 1
    if token_started:
        args.append("".join(current))
    return args


def _expand_exec_argv(
    raw_argv: List[str],
    *,
    name: str,
    icon: str,
    desktop_path: str,
) -> List[str]:
    """Expand Desktop Entry field codes (with no file/URL arguments)."""
    removable = {"%f", "%F", "%u", "%U", "%d", "%D", "%n", "%N", "%v", "%m"}
    expanded: List[str] = []
    for token in raw_argv:
        if token == "%i":
            if icon:
                expanded.extend(["--icon", icon])
            continue
        if token in removable:
            continue
        if "%" not in token:
            expanded.append(token)
            continue
        out: List[str] = []
        i = 0
        length = len(token)
        while i < length:
            ch = token[i]
            if ch != "%" or i + 1 >= length:
                out.append(ch)
                i += 1
                continue
            code = token[i + 1]
            i += 2
            if code == "%":
                out.append("%")
            elif code in ("f", "F", "u", "U", "d", "D", "n", "N", "v", "m"):
                # No file/URL argument available when launching from palette.
                continue
            elif code == "i":
                if icon:
                    expanded.extend(["--icon", icon])
            elif code == "c":
                out.append(name)
            elif code == "k":
                out.append(desktop_path)
            else:
                # Unrecognized field codes are ignored per specification.
                continue
        value = "".join(out)
        if value != "" or token == "":
            expanded.append(value)
    return expanded


def _executable_name(argv: List[str]) -> str:
    if not argv:
        return ""
    program = argv[0]
    if os.path.basename(program) == "env":
        index = 1
        while index < len(argv):
            token = argv[index]
            if token == "--":
                index += 1
                break
            if token.startswith("-") or "=" in token:
                index += 1
                continue
            break
        if index < len(argv):
            program = argv[index]
    return os.path.basename(program)


def _entry_visible(data: Dict[str, str], desktops: List[str], locales: List[str]) -> bool:
    if _is_true(data.get("Hidden")):
        return False
    if data.get("Type", "").strip() != "Application":
        return False
    if _is_true(data.get("NoDisplay")):
        return False

    only_show_in = _lookup_list(data, "OnlyShowIn", locales)
    not_show_in = _lookup_list(data, "NotShowIn", locales)
    if desktops:
        if only_show_in and not any(desktop in only_show_in for desktop in desktops):
            return False
        if not_show_in and any(desktop in not_show_in for desktop in desktops):
            return False

    try_exec = _lookup(data, "TryExec", locales).strip()
    if try_exec and not _tryexec_exists(try_exec):
        return False
    return True


def _build_record(
    desktop_id: str,
    desktop_path: str,
    data: Dict[str, str],
    desktops: List[str],
    locales: List[str],
) -> Optional[Dict[str, object]]:
    if not _entry_visible(data, desktops, locales):
        return None

    name = _lookup(data, "Name", locales).strip()
    generic_name = _lookup(data, "GenericName", locales).strip()
    comment = _lookup(data, "Comment", locales).strip()
    if not name:
        name = generic_name or desktop_id

    name_default = _unescape_string(data.get("Name", "")).strip()
    generic_default = _unescape_string(data.get("GenericName", "")).strip()

    keywords = _lookup_list(data, "Keywords", locales)
    categories = _lookup_list(data, "Categories", locales)
    icon = _lookup(data, "Icon", locales).strip()
    terminal = _is_true(data.get("Terminal"))
    working_directory = _lookup(data, "Path", locales).strip()
    if working_directory:
        working_directory = os.path.expanduser(working_directory)
        if not os.path.isdir(working_directory):
            working_directory = ""

    exec_value = _lookup(data, "Exec", locales).strip()
    raw_argv = _parse_exec_argv(exec_value) if exec_value else []
    argv = _expand_exec_argv(raw_argv, name=name, icon=icon, desktop_path=desktop_path)
    if not argv:
        # A D-Bus activatable application may omit Exec; gtk-launch can still
        # activate it by desktop ID.
        if _is_true(data.get("DBusActivatable")) and shutil.which("gtk-launch"):
            argv = ["gtk-launch", desktop_id if desktop_id.endswith(DESKTOP_SUFFIX) else desktop_id + DESKTOP_SUFFIX]
        else:
            return None

    return {
        "id": desktop_id,
        "name": name,
        "nameDefault": name_default,
        "genericName": generic_name,
        "genericNameDefault": generic_default,
        "comment": comment,
        "keywords": keywords,
        "categories": categories,
        "icon": icon,
        "exec": exec_value,
        "execArgv": argv,
        "execName": _executable_name(argv),
        "terminal": terminal,
        "workingDirectory": working_directory,
    }


# ---------------------------------------------------------------------------
# Scan + cache
# ---------------------------------------------------------------------------
def _signature(
    dirs: List[str],
    files: List[Tuple[str, str, int]],
    desktops: List[str],
    locales: List[str],
) -> str:
    digest = hashlib.sha256()
    digest.update(("v%d\0" % CACHE_VERSION).encode("utf-8"))
    for chunk in (dirs, desktops, locales, [os.environ.get("PATH", ""), os.environ.get("TERMINAL", "")]):
        digest.update(("\0".join(chunk)).encode("utf-8", "replace"))
        digest.update(b"\0\0")
    for desktop_id, path, dir_index in files:
        try:
            stat = os.stat(path)
            meta = "%d\t%s\t%s\t%d\t%d" % (dir_index, desktop_id, path, stat.st_mtime_ns, stat.st_size)
        except OSError:
            meta = "%d\t%s\t%s\tmissing" % (dir_index, desktop_id, path)
        digest.update(meta.encode("utf-8", "replace"))
        digest.update(b"\n")
    return digest.hexdigest()


def _cache_path() -> str:
    base = os.environ.get("XDG_CACHE_HOME", "").strip()
    if not base:
        base = os.path.join(os.path.expanduser("~"), ".cache")
    return os.path.join(base, "quickshell", "palette-apps-v%d.json" % CACHE_VERSION)


def _read_cache(signature: str) -> Optional[List[Dict[str, object]]]:
    if os.environ.get("QS_PALETTE_NO_CACHE") == "1":
        return None
    try:
        with open(_cache_path(), "r", encoding="utf-8") as handle:
            payload = json.load(handle)
    except (OSError, ValueError):
        return None
    if not isinstance(payload, dict):
        return None
    if payload.get("version") != CACHE_VERSION or payload.get("signature") != signature:
        return None
    apps = payload.get("apps")
    if not isinstance(apps, list):
        return None
    return apps


def _write_cache(signature: str, apps: List[Dict[str, object]]) -> None:
    if os.environ.get("QS_PALETTE_NO_CACHE") == "1":
        return
    path = _cache_path()
    directory = os.path.dirname(path)
    temporary = None
    try:
        os.makedirs(directory, exist_ok=True)
        fd, temporary = tempfile.mkstemp(prefix=".palette-apps.", dir=directory)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(
                {"version": CACHE_VERSION, "signature": signature, "apps": apps},
                handle,
                ensure_ascii=False,
                separators=(",", ":"),
            )
        os.replace(temporary, path)
        temporary = None
    except OSError:
        if temporary:
            try:
                os.unlink(temporary)
            except OSError:
                pass


def scan() -> Dict[str, object]:
    dirs = xdg_application_dirs()
    desktops = _current_desktops()
    locales = _locale_candidates()
    files = _collect_desktop_files(dirs)
    signature = _signature(dirs, files, desktops, locales)

    cached = _read_cache(signature)
    if cached is not None:
        return {"version": CACHE_VERSION, "signature": signature, "apps": cached}

    apps: List[Dict[str, object]] = []
    for desktop_id, path, _dir_index in files:
        data = parse_desktop_file(path)
        if data is None:
            continue
        record = _build_record(desktop_id, path, data, desktops, locales)
        if record is not None:
            apps.append(record)

    _write_cache(signature, apps)
    return {"version": CACHE_VERSION, "signature": signature, "apps": apps}


# ---------------------------------------------------------------------------
# Launching
# ---------------------------------------------------------------------------
def _find_terminal() -> Optional[List[str]]:
    term_env = os.environ.get("TERMINAL", "").strip()
    if term_env:
        try:
            parts = shlex.split(term_env)
        except ValueError:
            parts = term_env.split()
        if parts and shutil.which(parts[0]):
            return parts

    for name in (
        "xdg-terminal-exec",
        "kitty",
        "ghostty",
        "alacritty",
        "foot",
        "wezterm",
        "konsole",
        "ptyxis",
        "gnome-terminal",
        "kgx",
        "xfce4-terminal",
        "terminator",
        "tilix",
        "xterm",
        "st",
    ):
        path = shutil.which(name)
        if path:
            return [path]
    return None


def _wrap_terminal(argv: List[str]) -> Optional[List[str]]:
    terminal = _find_terminal()
    if not terminal:
        return None
    base = os.path.basename(terminal[0])
    if base == "kitty":
        return terminal + argv
    if base == "alacritty":
        return terminal + ["-e"] + argv
    if base == "foot":
        return terminal + argv
    if base == "wezterm":
        return terminal + ["start", "--"] + argv
    if base == "konsole":
        return terminal + ["-e"] + argv
    if base in ("gnome-terminal", "kgx", "ptyxis"):
        return terminal + ["--"] + argv
    if base == "xfce4-terminal":
        return terminal + ["-x"] + argv
    if base == "terminator":
        return terminal + ["-x"] + argv
    if base == "tilix":
        return terminal + ["-e"] + argv
    if base in ("xterm", "st", "ghostty"):
        return terminal + ["-e"] + argv
    if base == "xdg-terminal-exec":
        return terminal + argv
    return terminal + ["-e"] + argv


def launch(desktop_id: str, dry_run: bool = False) -> int:
    dirs = xdg_application_dirs()
    files = _collect_desktop_files(dirs)
    desktop_path = None
    for candidate_id, path, _dir_index in files:
        if candidate_id == desktop_id:
            desktop_path = path
            break
    if desktop_path is None:
        print("Desktop entry not found: %s" % desktop_id, file=sys.stderr)
        return 1

    data = parse_desktop_file(desktop_path)
    if data is None:
        print("Invalid desktop entry: %s" % desktop_id, file=sys.stderr)
        return 1

    desktops = _current_desktops()
    locales = _locale_candidates()
    record = _build_record(desktop_id, desktop_path, data, desktops, locales)
    if record is None:
        print("Desktop entry is not launchable: %s" % desktop_id, file=sys.stderr)
        return 1

    argv = list(record["execArgv"])  # type: ignore[arg-type]
    if record["terminal"]:
        wrapped = _wrap_terminal(argv)
        if not wrapped:
            print("No terminal emulator found for %s" % desktop_id, file=sys.stderr)
            return 1
        argv = wrapped

    cwd = str(record.get("workingDirectory") or "") or None
    if dry_run:
        print(json.dumps({"desktopId": desktop_id, "argv": argv, "cwd": cwd}, ensure_ascii=False))
        return 0

    try:
        subprocess.Popen(
            argv,
            cwd=cwd,
            env=os.environ.copy(),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )
    except OSError as error:
        print("Failed to launch %s: %s" % (desktop_id, error), file=sys.stderr)
        return 1
    return 0


def main(argv: List[str]) -> int:
    if len(argv) < 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    command = argv[1]
    if command == "scan":
        print(json.dumps(scan(), ensure_ascii=False, separators=(",", ":")))
        return 0
    if command == "launch":
        args = argv[2:]
        dry_run = False
        if "--dry-run" in args:
            dry_run = True
            args = [arg for arg in args if arg != "--dry-run"]
        if len(args) != 1 or not args[0]:
            print("Usage: desktop_apps.py launch [--dry-run] <desktop-id>", file=sys.stderr)
            return 2
        return launch(args[0], dry_run=dry_run)
    print("Unknown command: %s" % command, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
