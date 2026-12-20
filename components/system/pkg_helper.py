#!/usr/bin/env python3
"""
Cross-distro package manager helper for Quickshell Settings -> Monitoring -> Packages.
Security:
- Never uses shell=True with user-supplied strings.
- Validates all package names against a strict allowlist regex and blocks leading '-'.
- Protects critical base system packages from accidental removal.
- Uses pkexec when a graphical Polkit agent is running, otherwise sudo -S via stdin pipe
  (password is never passed on the command line or stored on disk).
"""

import json
import os
import re
import shutil
import subprocess
import sys

PKG_NAME_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._+:~/@-]{0,127}$")

PROTECTED_PACKAGES = {
    "linux", "linux-lts", "linux-zen", "linux-cachyos",
    "systemd", "systemd-sysvcompat", "glibc", "libc6",
    "bash", "coreutils", "sudo", "polkit",
    "pacman", "apt", "dpkg", "dnf", "rpm", "zypper",
    "quickshell", "hyprland", "wayland", "xorg-server",
}

# Stable markers translated by PackageManagerTab via the shared I18n dictionaries.
I18N_START = "@@QSUA_I18N@@"
I18N_END = "@@"


def _i18n_line(key: str, **params) -> str:
    payload = {"key": key, "params": params} if params else {"key": key}
    return I18N_START + json.dumps(payload, ensure_ascii=False) + I18N_END


def validate_pkg_name(name: str) -> str:
    s = (name or "").strip()
    if not s or s.startswith("-") or not PKG_NAME_RE.match(s):
        raise ValueError(_i18n_line("system.packagemanagertab.log_invalid_package_name", name=name))
    return s


def _has_polkit_agent() -> bool:
    try:
        p = subprocess.run(
            ["pgrep", "-f", r"polkit.*agent|hyprpolkitagent|lxpolkit|mate-polkit"],
            capture_output=True,
            timeout=2,
            shell=False,
        )
        return p.returncode == 0
    except Exception:
        return False


def detect_env() -> dict:
    native = None
    for mgr in ("pacman", "apt-get", "dnf", "zypper"):
        if shutil.which(mgr):
            native = mgr
            break

    aur = None
    if native == "pacman":
        for helper in ("paru", "yay"):
            if shutil.which(helper):
                aur = helper
                break

    distro = "Linux"
    try:
        with open("/etc/os-release", "r", encoding="utf-8") as f:
            for line in f:
                if line.startswith("PRETTY_NAME="):
                    distro = line.split("=", 1)[1].strip().strip('"')
                    break
    except OSError:
        pass

    return {
        "native": native,
        "aur": aur,
        "flatpak": bool(shutil.which("flatpak")),
        "pkexec": bool(shutil.which("pkexec")),
        "polkitAgent": _has_polkit_agent(),
        "checkupdates": bool(shutil.which("checkupdates")),
        "distro": distro,
    }


def _run_capture(cmd: list[str], timeout: int = 30) -> tuple[int, str, str]:
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, shell=False)
        return p.returncode, p.stdout, p.stderr
    except Exception as e:
        return 1, "", str(e)


def get_updates(env: dict) -> list[dict]:
    updates: list[dict] = []
    native = env["native"]

    if native == "pacman":
        if env["checkupdates"]:
            rc, out, _ = _run_capture(["checkupdates", "--nocolor"], timeout=45)
        else:
            rc, out, _ = _run_capture(["pacman", "-Qu"], timeout=20)
        if rc == 0 and out.strip():
            for line in out.splitlines():
                m = re.match(r"^(\S+)\s+(\S+)\s+->\s+(\S+)", line.strip())
                if m:
                    updates.append({
                        "name": m.group(1),
                        "current": m.group(2),
                        "new": m.group(3),
                        "source": "native",
                    })
        if env["aur"]:
            rc, out, _ = _run_capture([env["aur"], "-Qua"], timeout=35)
            if rc == 0 and out.strip():
                for line in out.splitlines():
                    m = re.match(r"^(\S+)\s+(\S+)\s+->\s+(\S+)", line.strip())
                    if m:
                        updates.append({
                            "name": m.group(1),
                            "current": m.group(2),
                            "new": m.group(3),
                            "source": "aur",
                        })

    elif native == "apt-get":
        rc, out, _ = _run_capture(["apt", "list", "--upgradable"], timeout=30)
        if rc == 0:
            for line in out.splitlines():
                if "/" not in line or line.startswith("Listing"):
                    continue
                m = re.match(r"^([^/]+)/\S+\s+(\S+)\s+\S+\s+\[upgradable from:\s*([^\]]+)\]", line.strip())
                if m:
                    updates.append({
                        "name": m.group(1),
                        "current": m.group(3),
                        "new": m.group(2),
                        "source": "native",
                    })

    elif native == "dnf":
        rc, out, _ = _run_capture(["dnf", "check-update", "-q"], timeout=45)
        if rc in (0, 100) and out.strip():
            for line in out.splitlines():
                parts = line.split()
                if len(parts) >= 3 and "." in parts[0]:
                    updates.append({
                        "name": parts[0].rsplit(".", 1)[0],
                        "current": "__qsua_installed__",
                        "new": parts[1],
                        "source": "native",
                    })

    elif native == "zypper":
        rc, out, _ = _run_capture(["zypper", "-q", "lu"], timeout=45)
        if rc == 0:
            for line in out.splitlines():
                if "|" not in line or line.strip().startswith("S ") or line.strip().startswith("--"):
                    continue
                cols = [c.strip() for c in line.split("|")]
                if len(cols) >= 5 and cols[0] == "v":
                    updates.append({
                        "name": cols[2],
                        "current": cols[3],
                        "new": cols[4],
                        "source": "native",
                    })

    if env["flatpak"]:
        rc, out, _ = _run_capture(
            ["flatpak", "remote-ls", "--updates", "--columns=application,version"],
            timeout=30,
        )
        if rc == 0 and out.strip():
            for line in out.splitlines():
                parts = line.strip().split("\t")
                if parts and parts[0]:
                    updates.append({
                        "name": parts[0],
                        "current": "__qsua_installed__",
                        "new": parts[1] if len(parts) > 1 and parts[1] else "__qsua_update__",
                        "source": "flatpak",
                    })

    return updates


def _installed_set(env: dict) -> dict[str, str]:
    installed: dict[str, str] = {}
    native = env["native"]
    if native == "pacman":
        rc, out, _ = _run_capture(["pacman", "-Q"], timeout=15)
        if rc == 0:
            for line in out.splitlines():
                parts = line.split()
                if len(parts) >= 2:
                    installed[parts[0]] = parts[1]
    elif native == "apt-get":
        rc, out, _ = _run_capture(["dpkg-query", "-W", "-f=${Package}\t${Version}\n"], timeout=15)
        if rc == 0:
            for line in out.splitlines():
                parts = line.split("\t")
                if len(parts) >= 2:
                    installed[parts[0]] = parts[1]
    elif native in ("dnf", "zypper"):
        rc, out, _ = _run_capture(["rpm", "-qa", "--qf", "%{NAME}\t%{VERSION}-%{RELEASE}\n"], timeout=20)
        if rc == 0:
            for line in out.splitlines():
                parts = line.split("\t")
                if len(parts) >= 2:
                    installed[parts[0]] = parts[1]
    return installed


def _flatpak_installed_set(env: dict) -> dict[str, str]:
    res: dict[str, str] = {}
    if not env["flatpak"]:
        return res
    rc, out, _ = _run_capture(["flatpak", "list", "--app", "--columns=application,version"], timeout=15)
    if rc == 0:
        for line in out.splitlines():
            parts = line.split("\t")
            if parts and parts[0]:
                res[parts[0]] = parts[1] if len(parts) > 1 else ""
    return res


def _build_desktop_icon_map() -> dict[str, str]:
    icon_map: dict[str, str] = {}
    app_dirs = [
        "/usr/share/applications",
        os.path.expanduser("~/.local/share/applications"),
        "/var/lib/flatpak/exports/share/applications",
        os.path.expanduser("~/.local/share/flatpak/exports/share/applications"),
    ]
    for d in app_dirs:
        if not os.path.isdir(d):
            continue
        try:
            entries = os.listdir(d)
        except OSError:
            continue
        for fname in entries:
            if not fname.endswith(".desktop"):
                continue
            fpath = os.path.join(d, fname)
            stem = fname[:-8].lower()
            icon_val = ""
            exec_bin = ""
            wm_class = ""
            try:
                with open(fpath, "r", encoding="utf-8", errors="ignore") as f:
                    in_entry = False
                    for line in f:
                        s = line.strip()
                        if s.startswith("["):
                            in_entry = (s == "[Desktop Entry]")
                            continue
                        if not in_entry:
                            continue
                        if s.startswith("Icon=") and not icon_val:
                            icon_val = s[5:].strip()
                        elif s.startswith("Exec=") and not exec_bin:
                            raw_exec = s[5:].strip().split()
                            if raw_exec:
                                exec_bin = os.path.basename(raw_exec[0].strip('"')).lower()
                        elif s.startswith("StartupWMClass=") and not wm_class:
                            wm_class = s[15:].strip().lower()
            except OSError:
                continue
            if icon_val:
                for key in (stem, exec_bin, wm_class):
                    if key and key not in icon_map:
                        icon_map[key] = icon_val
    return icon_map


def _resolve_icon(name: str, icon_map: dict[str, str]) -> str:
    nl = (name or "").lower()
    if nl in icon_map:
        return icon_map[nl]
    for suffix in ("-bin", "-git", "-fresh", "-still", "-desktop", "-qt", "-gtk"):
        if nl.endswith(suffix):
            base = nl[:-len(suffix)]
            if base in icon_map:
                return icon_map[base]
    return ""


FEATURED_APPS = [
    {"name": "firefox", "apt": "firefox", "flatpak": "org.mozilla.firefox", "icon": "firefox", "cat": "Інтернет", "desc": "Швидкий та приватний веб-браузер з відкритим кодом"},
    {"name": "chromium", "apt": "chromium", "flatpak": "org.chromium.Chromium", "icon": "chromium", "cat": "Інтернет", "desc": "Веб-браузер на базі Chromium"},
    {"name": "thunderbird", "apt": "thunderbird", "flatpak": "org.mozilla.Thunderbird", "icon": "thunderbird", "cat": "Інтернет", "desc": "Зручний поштовий клієнт та календар"},
    {"name": "qbittorrent", "apt": "qbittorrent", "flatpak": "org.qbittorrent.qBittorrent", "icon": "qbittorrent", "cat": "Інтернет", "desc": "Зручний BitTorrent-клієнт без реклами"},
    {"name": "filezilla", "apt": "filezilla", "flatpak": "org.filezillaproject.Filezilla", "icon": "filezilla", "cat": "Інтернет", "desc": "Швидкий FTP / SFTP клієнт для роботи з файлами"},
    {"name": "telegram-desktop", "apt": "telegram-desktop", "flatpak": "org.telegram.desktop", "icon": "telegram", "cat": "Спілкування", "desc": "Швидкий месенджер для ПК"},
    {"name": "discord", "apt": "discord", "flatpak": "com.discordapp.Discord", "icon": "discord", "cat": "Спілкування", "desc": "Голосовий та текстовий чат для спільнот"},
    {"name": "vlc", "apt": "vlc", "flatpak": "org.videolan.VLC", "icon": "vlc", "cat": "Медіа", "desc": "Універсальний медіаплеєр для будь-яких форматів"},
    {"name": "mpv", "apt": "mpv", "flatpak": "io.mpv.Mpv", "icon": "mpv", "cat": "Медіа", "desc": "Легкий та потужний відеоплеєр"},
    {"name": "obs-studio", "apt": "obs-studio", "flatpak": "com.obsproject.Studio", "icon": "com.obsproject.Studio", "cat": "Медіа", "desc": "Запис екрану та стрімінг"},
    {"name": "kdenlive", "apt": "kdenlive", "flatpak": "org.kde.kdenlive", "icon": "kdenlive", "cat": "Медіа", "desc": "Зручний нелінійний відеоредактор"},
    {"name": "audacity", "apt": "audacity", "flatpak": "org.audacityteam.Audacity", "icon": "audacity", "cat": "Медіа", "desc": "Редактор аудіо та запис звуку"},
    {"name": "handbrake", "apt": "handbrake", "flatpak": "fr.handbrake.ghb", "icon": "fr.handbrake.ghb", "cat": "Медіа", "desc": "Конвертер відео у сучасні формати"},
    {"name": "gimp", "apt": "gimp", "flatpak": "org.gimp.GIMP", "icon": "gimp", "cat": "Графіка", "desc": "Потужний редактор зображень та фото"},
    {"name": "krita", "apt": "krita", "flatpak": "org.kde.krita", "icon": "krita", "cat": "Графіка", "desc": "Професійна програма для цифрового малювання"},
    {"name": "inkscape", "apt": "inkscape", "flatpak": "org.inkscape.Inkscape", "icon": "inkscape", "cat": "Графіка", "desc": "Професійний векторний графічний редактор"},
    {"name": "blender", "apt": "blender", "flatpak": "org.blender.Blender", "icon": "blender", "cat": "Графіка", "desc": "3D-моделювання, анімація та рендеринг"},
    {"name": "darktable", "apt": "darktable", "flatpak": "org.darktable.Darktable", "icon": "darktable", "cat": "Графіка", "desc": "Обробка RAW-фотографій (аналог Lightroom)"},
    {"name": "libreoffice-fresh", "apt": "libreoffice", "flatpak": "org.libreoffice.LibreOffice", "icon": "libreoffice-writer", "cat": "Офіс", "desc": "Повноцінний офісний пакет (текст, таблиці, презентації)"},
    {"name": "obsidian", "apt": "obsidian", "flatpak": "md.obsidian.Obsidian", "icon": "obsidian", "cat": "Офіс", "desc": "База знань та нотатки у форматі Markdown"},
    {"name": "neovim", "apt": "neovim", "flatpak": "io.neovim.nvim", "icon": "nvim", "cat": "Розробка", "desc": "Швидкий сучасний текстовий редактор"},
    {"name": "kitty", "apt": "kitty", "flatpak": "", "icon": "kitty", "cat": "Розробка", "desc": "Швидкий GPU-прискорений емулятор терміналу"},
    {"name": "zed", "apt": "", "flatpak": "dev.zed.Zed", "icon": "zed", "cat": "Розробка", "desc": "Надшвидкий сучасний редактор коду"},
    {"name": "bitwarden", "apt": "bitwarden", "flatpak": "com.bitwarden.desktop", "icon": "bitwarden", "cat": "Утиліти", "desc": "Безпечний менеджер паролів"},
    {"name": "keepassxc", "apt": "keepassxc", "flatpak": "org.keepassxc.KeePassXC", "icon": "keepassxc", "cat": "Утиліти", "desc": "Локальний офлайн-менеджер паролів"},
    {"name": "flameshot", "apt": "flameshot", "flatpak": "org.flameshot.Flameshot", "icon": "flameshot", "cat": "Утиліти", "desc": "Зручні скріншоти з анотаціями"},
    {"name": "remmina", "apt": "remmina", "flatpak": "org.remmina.Remmina", "icon": "org.remmina.Remmina", "cat": "Утиліти", "desc": "Клієнт віддаленого робочого столу (RDP / VNC / SSH)"},
    {"name": "btop", "apt": "btop", "flatpak": "", "icon": "utilities-system-monitor", "cat": "Система", "desc": "Стильний монітор ресурсів системи"},
    {"name": "timeshift", "apt": "timeshift", "flatpak": "", "icon": "timeshift", "cat": "Система", "desc": "Резервні копії та знімки стану системи"},
    {"name": "gparted", "apt": "gparted", "flatpak": "", "icon": "gparted", "cat": "Система", "desc": "Графічний редактор розділів дисків"},
    {"name": "steam", "apt": "steam", "flatpak": "com.valvesoftware.Steam", "icon": "steam", "cat": "Медіа", "desc": "Ігрова платформа та магазин ігор"},
    {"name": "lutris", "apt": "lutris", "flatpak": "net.lutris.Lutris", "icon": "lutris", "cat": "Медіа", "desc": "Запуск ігор з Wine, Proton та емуляторів"},
    # Популярні AUR-пакети (для Arch / Arch-based)
    {"name": "", "aur": "visual-studio-code-bin", "flatpak": "com.visualstudio.code", "icon": "visual-studio-code", "cat": "Розробка", "desc": "Популярний редактор коду від Microsoft"},
    {"name": "", "aur": "google-chrome", "flatpak": "com.google.Chrome", "icon": "google-chrome", "cat": "Інтернет", "desc": "Веб-браузер Google Chrome"},
    {"name": "", "aur": "brave-bin", "flatpak": "com.brave.Browser", "icon": "brave-desktop", "cat": "Інтернет", "desc": "Браузер Brave із вбудованим блокуванням реклами"},
    {"name": "", "aur": "spotify", "flatpak": "com.spotify.Client", "icon": "spotify-client", "cat": "Медіа", "desc": "Стрімінг музики та подкастів"},
    {"name": "", "aur": "zen-browser-bin", "flatpak": "app.zen_browser.zen", "icon": "zen-browser", "cat": "Інтернет", "desc": "Сучасний швидкий браузер на базі Firefox"},
    {"name": "", "aur": "vesktop-bin", "flatpak": "dev.vencord.Vesktop", "icon": "vesktop", "cat": "Спілкування", "desc": "Покращений клієнт Discord з підтримкою Wayland"},
    {"name": "", "aur": "anydesk-bin", "flatpak": "com.anydesk.Anydesk", "icon": "anydesk", "cat": "Утиліти", "desc": "Швидкий віддалений робочий стіл"},
    {"name": "", "aur": "onlyoffice-bin", "flatpak": "org.onlyoffice.desktopeditors", "icon": "onlyoffice-desktopeditors", "cat": "Офіс", "desc": "Офісний пакет з високою сумісністю з MS Office"},
]


def get_featured(env: dict, query: str = "", source_filter: str = "all") -> list[dict]:
    installed_native = _installed_set(env)
    installed_flatpak = _flatpak_installed_set(env)
    native = env["native"]
    ql = (query or "").strip().lower()
    sf = (source_filter or "all").strip().lower()
    out: list[dict] = []

    for app in FEATURED_APPS:
        pkg_name = (app.get("apt") if native == "apt-get" else app.get("name")) or ""
        aur_name = app.get("aur", "")
        fp_id = app.get("flatpak", "")
        is_native_inst = bool(pkg_name and pkg_name in installed_native)
        is_aur_inst = bool(aur_name and aur_name in installed_native)
        is_fp_inst = bool(fp_id and fp_id in installed_flatpak)

        if sf == "flatpak":
            if not env["flatpak"] or not fp_id:
                continue
            src = "flatpak"
            target_name = fp_id
            ver = installed_flatpak.get(fp_id, "")
            inst = is_fp_inst
        elif sf == "aur":
            if not env["aur"] or not aur_name:
                continue
            src = "aur"
            target_name = aur_name
            ver = installed_native.get(aur_name, "")
            inst = is_aur_inst
        elif sf == "native":
            if not pkg_name:
                continue
            src = "native"
            target_name = pkg_name
            ver = installed_native.get(pkg_name, "")
            inst = is_native_inst
        else:
            if pkg_name:
                src = "native"
                target_name = pkg_name
                ver = installed_native.get(pkg_name, "")
                inst = is_native_inst or is_fp_inst
            elif env["aur"] and aur_name:
                src = "aur"
                target_name = aur_name
                ver = installed_native.get(aur_name, "")
                inst = is_aur_inst or is_fp_inst
            elif env["flatpak"] and fp_id:
                src = "flatpak"
                target_name = fp_id
                ver = installed_flatpak.get(fp_id, "")
                inst = is_fp_inst
            else:
                continue

        if ql and ql not in target_name.lower() and ql not in app["desc"].lower() and ql not in app["cat"].lower():
            continue

        out.append({
            "name": target_name,
            "version": ver,
            "description": app["desc"],
            "category": app["cat"],
            "icon": app.get("icon", target_name),
            "source": src,
            "installed": inst,
        })
    return out


def search_packages(env: dict, query: str, source_filter: str = "all", mode: str = "all") -> list[dict]:
    q = (query or "").strip()
    if len(q) > 80:
        q = q[:80]
    q = "".join(ch for ch in q if ch.isprintable())
    sf = (source_filter or "all").strip().lower()
    if sf not in ("all", "native", "aur", "flatpak"):
        sf = "all"
    md = (mode or "all").strip().lower()
    if md not in ("all", "installed", "install", "featured"):
        md = "all"

    if md == "featured":
        return get_featured(env, q, sf)

    installed_native = _installed_set(env) if sf in ("all", "native", "aur") else {}
    installed_flatpak = _flatpak_installed_set(env) if sf in ("all", "flatpak") else {}
    icon_map = _build_desktop_icon_map()
    results: list[dict] = []
    seen: set[tuple[str, str]] = set()

    if md == "installed" or (md == "all" and not q):
        ql = q.lower()
        gui_items: list[dict] = []
        cli_items: list[dict] = []
        if sf in ("all", "native"):
            for name in sorted(installed_native.keys()):
                if ql and ql not in name.lower():
                    continue
                ico = _resolve_icon(name, icon_map)
                entry = {
                    "name": name,
                    "version": installed_native[name],
                    "description": "Програма" if ico else "Системний пакет",
                    "icon": ico,
                    "source": "native",
                    "installed": True,
                }
                if ico:
                    gui_items.append(entry)
                else:
                    cli_items.append(entry)
        if sf in ("all", "flatpak"):
            for name in sorted(installed_flatpak.keys()):
                if ql and ql not in name.lower():
                    continue
                ico = _resolve_icon(name, icon_map) or name
                gui_items.append({
                    "name": name,
                    "version": installed_flatpak[name],
                    "description": "Додаток Flatpak",
                    "icon": ico,
                    "source": "flatpak",
                    "installed": True,
                })
        return (gui_items + cli_items)[:100]

    if not q:
        return results

    native = env["native"]
    if native == "pacman":
        if sf in ("all", "native"):
            rc, out, _ = _run_capture(["pacman", "-Ss", q], timeout=20)
            if rc == 0:
                lines = out.splitlines()
                i = 0
                while i < len(lines) and len(results) < 35:
                    hdr = lines[i]
                    if not hdr.startswith(" ") and "/" in hdr:
                        left = hdr.split("/", 1)[1]
                        parts = left.split()
                        pkg_name = parts[0]
                        pkg_ver = parts[1] if len(parts) > 1 else ""
                        desc = lines[i + 1].strip() if i + 1 < len(lines) and lines[i + 1].startswith(" ") else ""
                        key = ("native", pkg_name)
                        if key not in seen:
                            seen.add(key)
                            results.append({
                                "name": pkg_name,
                                "version": pkg_ver,
                                "description": desc,
                                "source": "native",
                                "installed": pkg_name in installed_native,
                            })
                        i += 2
                    else:
                        i += 1
        if sf in ("all", "aur") and env["aur"] and len(results) < 55:
            rc, out, _ = _run_capture([env["aur"], "-Ssa", q], timeout=20)
            if rc == 0:
                lines = out.splitlines()
                i = 0
                while i < len(lines) and len(results) < 55:
                    hdr = lines[i]
                    if not hdr.startswith(" ") and hdr.startswith("aur/"):
                        left = hdr.split("/", 1)[1]
                        parts = left.split()
                        pkg_name = parts[0]
                        pkg_ver = parts[1] if len(parts) > 1 else ""
                        desc = lines[i + 1].strip() if i + 1 < len(lines) and lines[i + 1].startswith(" ") else ""
                        key = ("aur", pkg_name)
                        if key not in seen:
                            seen.add(key)
                            results.append({
                                "name": pkg_name,
                                "version": pkg_ver,
                                "description": desc,
                                "source": "aur",
                                "installed": pkg_name in installed_native,
                            })
                        i += 2
                    else:
                        i += 1

    elif native == "apt-get" and sf in ("all", "native"):
        rc, out, _ = _run_capture(["apt-cache", "search", q], timeout=20)
        if rc == 0:
            for line in out.splitlines()[:40]:
                if " - " in line:
                    pkg_name, desc = line.split(" - ", 1)
                    pkg_name = pkg_name.strip()
                    results.append({
                        "name": pkg_name,
                        "version": installed_native.get(pkg_name, ""),
                        "description": desc.strip(),
                        "source": "native",
                        "installed": pkg_name in installed_native,
                    })

    elif native == "dnf" and sf in ("all", "native"):
        rc, out, _ = _run_capture(["dnf", "search", "-q", q], timeout=25)
        if rc == 0:
            for line in out.splitlines()[:40]:
                if " : " in line:
                    left, desc = line.split(" : ", 1)
                    pkg_name = left.strip().rsplit(".", 1)[0]
                    key = ("native", pkg_name)
                    if key not in seen:
                        seen.add(key)
                        results.append({
                            "name": pkg_name,
                            "version": installed_native.get(pkg_name, ""),
                            "description": desc.strip(),
                            "source": "native",
                            "installed": pkg_name in installed_native,
                        })

    elif native == "zypper" and sf in ("all", "native"):
        rc, out, _ = _run_capture(["zypper", "-q", "se", q], timeout=25)
        if rc == 0:
            for line in out.splitlines():
                if "|" not in line or line.strip().startswith("S ") or line.strip().startswith("--"):
                    continue
                cols = [c.strip() for c in line.split("|")]
                if len(cols) >= 3 and cols[1] and len(results) < 40:
                    pkg_name = cols[1]
                    results.append({
                        "name": pkg_name,
                        "version": installed_native.get(pkg_name, ""),
                        "description": cols[2] if len(cols) > 2 else "",
                        "source": "native",
                        "installed": pkg_name in installed_native,
                    })

    if sf in ("all", "flatpak") and env["flatpak"]:
        rc, out, _ = _run_capture(
            ["flatpak", "search", "--columns=application,version,description", q],
            timeout=20,
        )
        if rc == 0:
            for line in out.splitlines()[:20]:
                parts = line.split("\t")
                if parts and parts[0]:
                    app_id = parts[0].strip()
                    results.append({
                        "name": app_id,
                        "version": parts[1].strip() if len(parts) > 1 else "",
                        "description": parts[2].strip() if len(parts) > 2 else "Flatpak",
                        "source": "flatpak",
                        "installed": app_id in installed_flatpak,
                    })

    for item in results:
        if "icon" not in item:
            item["icon"] = _resolve_icon(item["name"], icon_map) or item["name"]

    return results


def _stream_cmd(cmd: list[str], stdin_data: str | None = None) -> int:
    print(f"$ {' '.join(cmd)}", flush=True)
    proc = subprocess.Popen(
        cmd,
        stdin=subprocess.PIPE if stdin_data is not None else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
        shell=False,
    )
    if stdin_data is not None and proc.stdin is not None:
        try:
            proc.stdin.write(stdin_data)
            proc.stdin.flush()
            proc.stdin.close()
        except OSError:
            pass
    assert proc.stdout is not None
    for line in proc.stdout:
        print(line, end="", flush=True)
    return proc.wait()


def _run_priv(env: dict, args: list[str], password: str | None) -> int:
    if env["polkitAgent"] and env["pkexec"]:
        return _stream_cmd(["pkexec"] + args)
    if password is not None:
        return _stream_cmd(["sudo", "-S", "-p", ""] + args, stdin_data=password + "\n")
    print(_i18n_line("system.packagemanagertab.log_auth_required"), flush=True)
    return 1


def _warmup_sudo(password: str | None) -> bool:
    if password is None:
        return False
    p = subprocess.run(
        ["sudo", "-S", "-p", "", "-v"],
        input=password + "\n",
        capture_output=True,
        text=True,
        shell=False,
    )
    return p.returncode == 0


def run_action(env: dict, action: str, source: str, pkg_name: str, password: str | None) -> int:
    native = env["native"]

    if action == "upgrade-all":
        rc = 0
        if native == "pacman":
            rc = _run_priv(env, ["pacman", "-Syu", "--noconfirm"], password)
            if rc == 0 and env["aur"]:
                print("\n" + _i18n_line("system.packagemanagertab.log_aur_update_header", helper=env["aur"]), flush=True)
                _warmup_sudo(password)
                aur_cmd = [env["aur"], "-Sua", "--noconfirm"]
                if env["aur"] == "paru":
                    aur_cmd.append("--skipreview")
                _stream_cmd(aur_cmd)
        elif native == "apt-get":
            rc = _run_priv(env, ["sh", "-c", "apt-get update && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y"], password)
        elif native == "dnf":
            rc = _run_priv(env, ["dnf", "upgrade", "-y"], password)
        elif native == "zypper":
            rc = _run_priv(env, ["zypper", "--non-interactive", "update"], password)
        else:
            print(_i18n_line("system.packagemanagertab.log_no_package_manager"), flush=True)
            rc = 1

        if rc == 0 and env["flatpak"]:
            print("\n" + _i18n_line("system.packagemanagertab.log_flatpak_update_header"), flush=True)
            _stream_cmd(["flatpak", "update", "-y", "--noninteractive"])
        return rc

    pkg = validate_pkg_name(pkg_name)

    if action == "remove" and pkg.lower() in PROTECTED_PACKAGES:
        print(_i18n_line("system.packagemanagertab.log_security_protected", package=pkg), flush=True)
        return 2

    if source == "flatpak":
        if not env["flatpak"]:
            print(_i18n_line("system.packagemanagertab.log_flatpak_not_installed"), flush=True)
            return 1
        if action == "install":
            return _stream_cmd(["flatpak", "install", "-y", "--noninteractive", pkg])
        if action == "remove":
            return _stream_cmd(["flatpak", "uninstall", "-y", pkg])
        if action == "upgrade-one":
            return _stream_cmd(["flatpak", "update", "-y", "--noninteractive", pkg])
        print(_i18n_line("system.packagemanagertab.log_unknown_action", action=action), flush=True)
        return 1

    if source == "aur":
        if not env["aur"]:
            print(_i18n_line("system.packagemanagertab.log_aur_helper_not_found"), flush=True)
            return 1
        if action in ("install", "upgrade-one"):
            if password is not None and not _warmup_sudo(password):
                print(_i18n_line("system.packagemanagertab.log_wrong_sudo_password"), flush=True)
                return 1
            aur_cmd = [env["aur"], "-S", "--noconfirm"]
            if env["aur"] == "paru":
                aur_cmd.append("--skipreview")
            aur_cmd.append(pkg)
            return _stream_cmd(aur_cmd)
        if action == "remove":
            return _run_priv(env, ["pacman", "-Rs", "--noconfirm", pkg], password)
        print(_i18n_line("system.packagemanagertab.log_unknown_aur_action", action=action), flush=True)
        return 1

    # Native system package
    if native == "pacman":
        if action == "install":
            return _run_priv(env, ["pacman", "-Sy", "--noconfirm", "--needed", pkg], password)
        if action == "remove":
            return _run_priv(env, ["pacman", "-Rs", "--noconfirm", pkg], password)
        if action == "upgrade-one":
            return _run_priv(env, ["pacman", "-Sy", "--noconfirm", pkg], password)
    elif native == "apt-get":
        if action == "install":
            return _run_priv(env, ["env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "install", "-y", pkg], password)
        if action == "remove":
            return _run_priv(env, ["env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "remove", "-y", pkg], password)
        if action == "upgrade-one":
            return _run_priv(env, ["env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "install", "--only-upgrade", "-y", pkg], password)
    elif native == "dnf":
        if action == "install":
            return _run_priv(env, ["dnf", "install", "-y", pkg], password)
        if action == "remove":
            return _run_priv(env, ["dnf", "remove", "-y", pkg], password)
        if action == "upgrade-one":
            return _run_priv(env, ["dnf", "upgrade", "-y", pkg], password)
    elif native == "zypper":
        if action == "install":
            return _run_priv(env, ["zypper", "--non-interactive", "install", pkg], password)
        if action == "remove":
            return _run_priv(env, ["zypper", "--non-interactive", "remove", pkg], password)
        if action == "upgrade-one":
            return _run_priv(env, ["zypper", "--non-interactive", "update", pkg], password)

    print(_i18n_line("system.packagemanagertab.log_unsupported_action", action=action, manager=str(native or "")), flush=True)
    return 1


def main() -> int:
    args = sys.argv[1:]
    stdin_pass = False
    if "--stdin-pass" in args:
        stdin_pass = True
        args = [a for a in args if a != "--stdin-pass"]

    if not args:
        print("Usage: pkg_helper.py [--stdin-pass] <detect|updates|search|run> ...", file=sys.stderr)
        return 1

    cmd = args[0]
    env = detect_env()

    if cmd == "detect":
        print(json.dumps(env, ensure_ascii=False))
        return 0
    if cmd == "updates":
        print(json.dumps(get_updates(env), ensure_ascii=False))
        return 0
    if cmd == "search":
        q = args[1] if len(args) > 1 else ""
        sf = args[2] if len(args) > 2 else "all"
        md = args[3] if len(args) > 3 else "all"
        print(json.dumps(search_packages(env, q, sf, md), ensure_ascii=False))
        return 0
    if cmd == "run":
        action = args[1] if len(args) > 1 else ""
        source = args[2] if len(args) > 2 else "native"
        pkg = args[3] if len(args) > 3 else ""
        password = sys.stdin.readline().rstrip("\r\n") if stdin_pass else None
        try:
            return run_action(env, action, source, pkg, password)
        except ValueError as e:
            print(str(e), flush=True)
            return 2

    print(f"Unknown command: {cmd}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
