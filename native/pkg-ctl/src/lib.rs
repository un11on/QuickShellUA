use serde::Serialize;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

const PROTECTED_PACKAGES: &[&str] = &[
    "linux",
    "linux-lts",
    "linux-zen",
    "linux-cachyos",
    "systemd",
    "systemd-sysvcompat",
    "glibc",
    "libc6",
    "bash",
    "coreutils",
    "sudo",
    "polkit",
    "pacman",
    "apt",
    "dpkg",
    "dnf",
    "rpm",
    "zypper",
    "quickshell",
    "hyprland",
    "wayland",
    "xorg-server",
];

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct EnvInfo {
    native: Option<String>,
    aur: Option<String>,
    flatpak: bool,
    pkexec: bool,
    polkit_agent: bool,
    checkupdates: bool,
    distro: String,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
struct UpdateItem {
    name: String,
    current: String,
    new: String,
    source: String,
}

#[derive(Debug, Clone, Serialize)]
struct SearchItem {
    name: String,
    version: String,
    description: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    category: Option<String>,
    icon: String,
    source: String,
    installed: bool,
}

struct FeaturedApp {
    name: &'static str,
    apt: &'static str,
    aur: &'static str,
    flatpak: &'static str,
    icon: &'static str,
    cat: &'static str,
    desc: &'static str,
}

const FEATURED_APPS: &[FeaturedApp] = &[
    FeaturedApp { name: "firefox", apt: "firefox", aur: "", flatpak: "org.mozilla.firefox", icon: "firefox", cat: "Інтернет", desc: "Швидкий та приватний веб-браузер з відкритим кодом" },
    FeaturedApp { name: "chromium", apt: "chromium", aur: "", flatpak: "org.chromium.Chromium", icon: "chromium", cat: "Інтернет", desc: "Веб-браузер на базі Chromium" },
    FeaturedApp { name: "thunderbird", apt: "thunderbird", aur: "", flatpak: "org.mozilla.Thunderbird", icon: "thunderbird", cat: "Інтернет", desc: "Зручний поштовий клієнт та календар" },
    FeaturedApp { name: "qbittorrent", apt: "qbittorrent", aur: "", flatpak: "org.qbittorrent.qBittorrent", icon: "qbittorrent", cat: "Інтернет", desc: "Зручний BitTorrent-клієнт без реклами" },
    FeaturedApp { name: "filezilla", apt: "filezilla", aur: "", flatpak: "org.filezillaproject.Filezilla", icon: "filezilla", cat: "Інтернет", desc: "Швидкий FTP / SFTP клієнт для роботи з файлами" },
    FeaturedApp { name: "telegram-desktop", apt: "telegram-desktop", aur: "", flatpak: "org.telegram.desktop", icon: "telegram", cat: "Спілкування", desc: "Швидкий месенджер для ПК" },
    FeaturedApp { name: "discord", apt: "discord", aur: "", flatpak: "com.discordapp.Discord", icon: "discord", cat: "Спілкування", desc: "Голосовий та текстовий чат для спільнот" },
    FeaturedApp { name: "vlc", apt: "vlc", aur: "", flatpak: "org.videolan.VLC", icon: "vlc", cat: "Медіа", desc: "Універсальний медіаплеєр для будь-яких форматів" },
    FeaturedApp { name: "mpv", apt: "mpv", aur: "", flatpak: "io.mpv.Mpv", icon: "mpv", cat: "Медіа", desc: "Легкий та потужний відеоплеєр" },
    FeaturedApp { name: "obs-studio", apt: "obs-studio", aur: "", flatpak: "com.obsproject.Studio", icon: "com.obsproject.Studio", cat: "Медіа", desc: "Запис екрану та стрімінг" },
    FeaturedApp { name: "kdenlive", apt: "kdenlive", aur: "", flatpak: "org.kde.kdenlive", icon: "kdenlive", cat: "Медіа", desc: "Зручний нелінійний відеоредактор" },
    FeaturedApp { name: "audacity", apt: "audacity", aur: "", flatpak: "org.audacityteam.Audacity", icon: "audacity", cat: "Медіа", desc: "Редактор аудіо та запис звуку" },
    FeaturedApp { name: "handbrake", apt: "handbrake", aur: "", flatpak: "fr.handbrake.ghb", icon: "fr.handbrake.ghb", cat: "Медіа", desc: "Конвертер відео у сучасні формати" },
    FeaturedApp { name: "gimp", apt: "gimp", aur: "", flatpak: "org.gimp.GIMP", icon: "gimp", cat: "Графіка", desc: "Потужний редактор зображень та фото" },
    FeaturedApp { name: "krita", apt: "krita", aur: "", flatpak: "org.kde.krita", icon: "krita", cat: "Графіка", desc: "Професійна програма для цифрового малювання" },
    FeaturedApp { name: "inkscape", apt: "inkscape", aur: "", flatpak: "org.inkscape.Inkscape", icon: "inkscape", cat: "Графіка", desc: "Професійний векторний графічний редактор" },
    FeaturedApp { name: "blender", apt: "blender", aur: "", flatpak: "org.blender.Blender", icon: "blender", cat: "Графіка", desc: "3D-моделювання, анімація та рендеринг" },
    FeaturedApp { name: "darktable", apt: "darktable", aur: "", flatpak: "org.darktable.Darktable", icon: "darktable", cat: "Графіка", desc: "Обробка RAW-фотографій (аналог Lightroom)" },
    FeaturedApp { name: "libreoffice-fresh", apt: "libreoffice", aur: "", flatpak: "org.libreoffice.LibreOffice", icon: "libreoffice-writer", cat: "Офіс", desc: "Повноцінний офісний пакет (текст, таблиці, презентації)" },
    FeaturedApp { name: "obsidian", apt: "obsidian", aur: "", flatpak: "md.obsidian.Obsidian", icon: "obsidian", cat: "Офіс", desc: "База знань та нотатки у форматі Markdown" },
    FeaturedApp { name: "neovim", apt: "neovim", aur: "", flatpak: "io.neovim.nvim", icon: "nvim", cat: "Розробка", desc: "Швидкий сучасний текстовий редактор" },
    FeaturedApp { name: "kitty", apt: "kitty", aur: "", flatpak: "", icon: "kitty", cat: "Розробка", desc: "Швидкий GPU-прискорений емулятор терміналу" },
    FeaturedApp { name: "zed", apt: "", aur: "", flatpak: "dev.zed.Zed", icon: "zed", cat: "Розробка", desc: "Надшвидкий сучасний редактор коду" },
    FeaturedApp { name: "bitwarden", apt: "bitwarden", aur: "", flatpak: "com.bitwarden.desktop", icon: "bitwarden", cat: "Утиліти", desc: "Безпечний менеджер паролів" },
    FeaturedApp { name: "keepassxc", apt: "keepassxc", aur: "", flatpak: "org.keepassxc.KeePassXC", icon: "keepassxc", cat: "Утиліти", desc: "Локальний офлайн-менеджер паролів" },
    FeaturedApp { name: "flameshot", apt: "flameshot", aur: "", flatpak: "org.flameshot.Flameshot", icon: "flameshot", cat: "Утиліти", desc: "Зручні скріншоти з анотаціями" },
    FeaturedApp { name: "remmina", apt: "remmina", aur: "", flatpak: "org.remmina.Remmina", icon: "org.remmina.Remmina", cat: "Утиліти", desc: "Клієнт віддаленого робочого столу (RDP / VNC / SSH)" },
    FeaturedApp { name: "btop", apt: "btop", aur: "", flatpak: "", icon: "utilities-system-monitor", cat: "Система", desc: "Стильний монітор ресурсів системи" },
    FeaturedApp { name: "timeshift", apt: "timeshift", aur: "", flatpak: "", icon: "timeshift", cat: "Система", desc: "Резервні копії та знімки стану системи" },
    FeaturedApp { name: "gparted", apt: "gparted", aur: "", flatpak: "", icon: "gparted", cat: "Система", desc: "Графічний редактор розділів дисків" },
    FeaturedApp { name: "steam", apt: "steam", aur: "", flatpak: "com.valvesoftware.Steam", icon: "steam", cat: "Медіа", desc: "Ігрова платформа та магазин ігор" },
    FeaturedApp { name: "lutris", apt: "lutris", aur: "", flatpak: "net.lutris.Lutris", icon: "lutris", cat: "Медіа", desc: "Запуск ігор з Wine, Proton та емуляторів" },
    FeaturedApp { name: "", apt: "", aur: "visual-studio-code-bin", flatpak: "com.visualstudio.code", icon: "visual-studio-code", cat: "Розробка", desc: "Популярний редактор коду від Microsoft" },
    FeaturedApp { name: "", apt: "", aur: "google-chrome", flatpak: "com.google.Chrome", icon: "google-chrome", cat: "Інтернет", desc: "Веб-браузер Google Chrome" },
    FeaturedApp { name: "", apt: "", aur: "brave-bin", flatpak: "com.brave.Browser", icon: "brave-desktop", cat: "Інтернет", desc: "Браузер Brave із вбудованим блокуванням реклами" },
    FeaturedApp { name: "", apt: "", aur: "spotify", flatpak: "com.spotify.Client", icon: "spotify-client", cat: "Медіа", desc: "Стрімінг музики та подкастів" },
    FeaturedApp { name: "", apt: "", aur: "zen-browser-bin", flatpak: "app.zen_browser.zen", icon: "zen-browser", cat: "Інтернет", desc: "Сучасний швидкий браузер на базі Firefox" },
    FeaturedApp { name: "", apt: "", aur: "vesktop-bin", flatpak: "dev.vencord.Vesktop", icon: "vesktop", cat: "Спілкування", desc: "Покращений клієнт Discord з підтримкою Wayland" },
    FeaturedApp { name: "", apt: "", aur: "anydesk-bin", flatpak: "com.anydesk.Anydesk", icon: "anydesk", cat: "Утиліти", desc: "Швидкий віддалений робочий стіл" },
    FeaturedApp { name: "", apt: "", aur: "onlyoffice-bin", flatpak: "org.onlyoffice.desktopeditors", icon: "onlyoffice-desktopeditors", cat: "Офіс", desc: "Офісний пакет з високою сумісністю з MS Office" },
];

fn validate_pkg_name(name: &str) -> Result<String, String> {
    let s = name.trim();
    if s.is_empty() || s.len() > 128 || s.starts_with('-') {
        return Err(format!("Некоректна назва пакета: '{name}'"));
    }
    let mut chars = s.chars();
    let Some(first) = chars.next() else {
        return Err(format!("Некоректна назва пакета: '{name}'"));
    };
    if !first.is_ascii_alphanumeric() {
        return Err(format!("Некоректна назва пакета: '{name}'"));
    }
    for ch in chars {
        let ok = ch.is_ascii_alphanumeric()
            || matches!(ch, '.' | '_' | '+' | ':' | '~' | '/' | '@' | '-');
        if !ok {
            return Err(format!("Некоректна назва пакета: '{name}'"));
        }
    }
    Ok(s.to_string())
}

fn which_exists(bin: &str) -> bool {
    let Some(path_var) = env::var_os("PATH") else {
        return false;
    };
    for dir in env::split_paths(&path_var) {
        let candidate = dir.join(bin);
        if candidate.is_file() {
            return true;
        }
    }
    false
}

fn has_polkit_agent() -> bool {
    let Ok(entries) = fs::read_dir("/proc") else {
        return false;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(s) = name.to_str() else { continue };
        if !s.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let Ok(raw) = fs::read(entry.path().join("cmdline")) else {
            continue;
        };
        let cmdline = String::from_utf8_lossy(&raw).to_lowercase();
        if (cmdline.contains("polkit") && cmdline.contains("agent"))
            || cmdline.contains("hyprpolkitagent")
            || cmdline.contains("lxpolkit")
            || cmdline.contains("mate-polkit")
        {
            return true;
        }
    }
    false
}

fn detect_env() -> EnvInfo {
    let native = ["pacman", "apt-get", "dnf", "zypper"]
        .iter()
        .find(|m| which_exists(m))
        .map(|s| (*s).to_string());

    let aur = if native.as_deref() == Some("pacman") {
        ["paru", "yay"]
            .iter()
            .find(|h| which_exists(h))
            .map(|s| (*s).to_string())
    } else {
        None
    };

    let mut distro = "Linux".to_string();
    if let Ok(raw) = fs::read_to_string("/etc/os-release") {
        for line in raw.lines() {
            if let Some(rest) = line.strip_prefix("PRETTY_NAME=") {
                distro = rest.trim().trim_matches('"').to_string();
                break;
            }
        }
    }

    EnvInfo {
        native,
        aur,
        flatpak: which_exists("flatpak"),
        pkexec: which_exists("pkexec"),
        polkit_agent: has_polkit_agent(),
        checkupdates: which_exists("checkupdates"),
        distro,
    }
}

fn run_capture(program: &str, args: &[&str]) -> (i32, String) {
    match Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .output()
    {
        Ok(out) => (
            out.status.code().unwrap_or(1),
            String::from_utf8_lossy(&out.stdout).into_owned(),
        ),
        Err(_) => (1, String::new()),
    }
}

fn parse_pacman_updates(output: &str, source: &str) -> Vec<UpdateItem> {
    let mut out = Vec::new();
    for line in output.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() >= 4 && parts[2] == "->" {
            out.push(UpdateItem {
                name: parts[0].to_string(),
                current: parts[1].to_string(),
                new: parts[3].to_string(),
                source: source.to_string(),
            });
        }
    }
    out
}

fn get_updates(env_info: &EnvInfo) -> Vec<UpdateItem> {
    let mut updates = Vec::new();
    match env_info.native.as_deref() {
        Some("pacman") => {
            let (rc, out) = if env_info.checkupdates {
                run_capture("checkupdates", &["--nocolor"])
            } else {
                run_capture("pacman", &["-Qu"])
            };
            if rc == 0 {
                updates.extend(parse_pacman_updates(&out, "native"));
            }
            if let Some(ref aur) = env_info.aur {
                let (rc, out) = run_capture(aur, &["-Qua"]);
                if rc == 0 {
                    updates.extend(parse_pacman_updates(&out, "aur"));
                }
            }
        }
        Some("apt-get") => {
            let (rc, out) = run_capture("apt", &["list", "--upgradable"]);
            if rc == 0 {
                for line in out.lines() {
                    if !line.contains('/') || line.starts_with("Listing") {
                        continue;
                    }
                    let Some((name, rest)) = line.trim().split_once('/') else {
                        continue;
                    };
                    let parts: Vec<&str> = rest.split_whitespace().collect();
                    let new_ver = parts.get(1).copied().unwrap_or("").to_string();
                    let cur_ver = line
                        .split("[upgradable from:")
                        .nth(1)
                        .and_then(|s| s.split(']').next())
                        .unwrap_or("")
                        .trim()
                        .to_string();
                    if !name.is_empty() && !new_ver.is_empty() {
                        updates.push(UpdateItem {
                            name: name.to_string(),
                            current: cur_ver,
                            new: new_ver,
                            source: "native".to_string(),
                        });
                    }
                }
            }
        }
        Some("dnf") => {
            let (rc, out) = run_capture("dnf", &["check-update", "-q"]);
            if rc == 0 || rc == 100 {
                for line in out.lines() {
                    let parts: Vec<&str> = line.split_whitespace().collect();
                    if parts.len() >= 3 && parts[0].contains('.') {
                        let name = parts[0].rsplit_once('.').map(|(n, _)| n).unwrap_or(parts[0]);
                        updates.push(UpdateItem {
                            name: name.to_string(),
                            current: "встановлено".to_string(),
                            new: parts[1].to_string(),
                            source: "native".to_string(),
                        });
                    }
                }
            }
        }
        Some("zypper") => {
            let (rc, out) = run_capture("zypper", &["-q", "lu"]);
            if rc == 0 {
                for line in out.lines() {
                    let trimmed = line.trim();
                    if !trimmed.contains('|') || trimmed.starts_with("S ") || trimmed.starts_with("--") {
                        continue;
                    }
                    let cols: Vec<&str> = trimmed.split('|').map(|c| c.trim()).collect();
                    if cols.len() >= 5 && cols[0] == "v" {
                        updates.push(UpdateItem {
                            name: cols[2].to_string(),
                            current: cols[3].to_string(),
                            new: cols[4].to_string(),
                            source: "native".to_string(),
                        });
                    }
                }
            }
        }
        _ => {}
    }

    if env_info.flatpak {
        let (rc, out) = run_capture(
            "flatpak",
            &["remote-ls", "--updates", "--columns=application,version"],
        );
        if rc == 0 {
            for line in out.lines() {
                let mut parts = line.trim().split('\t');
                let Some(app_id) = parts.next() else { continue };
                if app_id.is_empty() {
                    continue;
                }
                let ver = parts.next().filter(|s| !s.is_empty()).unwrap_or("оновлення");
                updates.push(UpdateItem {
                    name: app_id.to_string(),
                    current: "встановлено".to_string(),
                    new: ver.to_string(),
                    source: "flatpak".to_string(),
                });
            }
        }
    }

    updates
}

fn installed_native_set(env_info: &EnvInfo) -> HashMap<String, String> {
    let mut map = HashMap::new();
    match env_info.native.as_deref() {
        Some("pacman") => {
            let (rc, out) = run_capture("pacman", &["-Q"]);
            if rc == 0 {
                for line in out.lines() {
                    let mut parts = line.split_whitespace();
                    if let (Some(n), Some(v)) = (parts.next(), parts.next()) {
                        map.insert(n.to_string(), v.to_string());
                    }
                }
            }
        }
        Some("apt-get") => {
            let (rc, out) = run_capture("dpkg-query", &["-W", "-f=${Package}\t${Version}\n"]);
            if rc == 0 {
                for line in out.lines() {
                    if let Some((n, v)) = line.split_once('\t') {
                        map.insert(n.to_string(), v.to_string());
                    }
                }
            }
        }
        Some("dnf") | Some("zypper") => {
            let (rc, out) = run_capture("rpm", &["-qa", "--qf", "%{NAME}\t%{VERSION}-%{RELEASE}\n"]);
            if rc == 0 {
                for line in out.lines() {
                    if let Some((n, v)) = line.split_once('\t') {
                        map.insert(n.to_string(), v.to_string());
                    }
                }
            }
        }
        _ => {}
    }
    map
}

fn installed_flatpak_set(env_info: &EnvInfo) -> HashMap<String, String> {
    let mut map = HashMap::new();
    if !env_info.flatpak {
        return map;
    }
    let (rc, out) = run_capture("flatpak", &["list", "--app", "--columns=application,version"]);
    if rc == 0 {
        for line in out.lines() {
            let mut parts = line.split('\t');
            if let Some(id) = parts.next().filter(|s| !s.is_empty()) {
                let ver = parts.next().unwrap_or("");
                map.insert(id.to_string(), ver.to_string());
            }
        }
    }
    map
}

fn build_desktop_icon_map() -> HashMap<String, String> {
    let mut icon_map = HashMap::new();
    let home = PathBuf::from(env::var("HOME").unwrap_or_default());
    let dirs = [
        PathBuf::from("/usr/share/applications"),
        home.join(".local/share/applications"),
        PathBuf::from("/var/lib/flatpak/exports/share/applications"),
        home.join(".local/share/flatpak/exports/share/applications"),
    ];
    for dir in &dirs {
        let Ok(rd) = fs::read_dir(dir) else { continue };
        for entry in rd.flatten() {
            let fname = entry.file_name();
            let Some(fstr) = fname.to_str() else { continue };
            let Some(stem) = fstr.strip_suffix(".desktop") else { continue };
            let stem_l = stem.to_lowercase();
            let Ok(raw) = fs::read(entry.path()) else { continue };
            let text = String::from_utf8_lossy(&raw);
            let mut in_entry = false;
            let mut icon_val = String::new();
            let mut exec_bin = String::new();
            let mut wm_class = String::new();
            for line in text.lines() {
                let s = line.trim();
                if s.starts_with('[') {
                    in_entry = s == "[Desktop Entry]";
                    continue;
                }
                if !in_entry {
                    continue;
                }
                if icon_val.is_empty() {
                    if let Some(v) = s.strip_prefix("Icon=") {
                        icon_val = v.trim().to_string();
                        continue;
                    }
                }
                if exec_bin.is_empty() {
                    if let Some(v) = s.strip_prefix("Exec=") {
                        if let Some(first) = v.split_whitespace().next() {
                            let clean = first.trim_matches('"');
                            if let Some(base) = Path::new(clean).file_name().and_then(|x| x.to_str()) {
                                exec_bin = base.to_lowercase();
                            }
                        }
                        continue;
                    }
                }
                if wm_class.is_empty() {
                    if let Some(v) = s.strip_prefix("StartupWMClass=") {
                        wm_class = v.trim().to_lowercase();
                    }
                }
            }
            if !icon_val.is_empty() {
                for key in [stem_l, exec_bin, wm_class] {
                    if !key.is_empty() {
                        icon_map.entry(key).or_insert_with(|| icon_val.clone());
                    }
                }
            }
        }
    }
    icon_map
}

fn resolve_icon(name: &str, icon_map: &HashMap<String, String>) -> String {
    let nl = name.to_lowercase();
    if let Some(v) = icon_map.get(&nl) {
        return v.clone();
    }
    for suffix in ["-bin", "-git", "-fresh", "-still", "-desktop", "-qt", "-gtk"] {
        if let Some(base) = nl.strip_suffix(suffix) {
            if let Some(v) = icon_map.get(base) {
                return v.clone();
            }
        }
    }
    String::new()
}

fn get_featured(env_info: &EnvInfo, query: &str, source_filter: &str) -> Vec<SearchItem> {
    let inst_native = installed_native_set(env_info);
    let inst_fp = installed_flatpak_set(env_info);
    let is_apt = env_info.native.as_deref() == Some("apt-get");
    let ql = query.trim().to_lowercase();
    let sf = source_filter.trim().to_lowercase();
    let mut out = Vec::new();

    for app in FEATURED_APPS {
        let pkg_name = if is_apt { app.apt } else { app.name };
        let aur_name = app.aur;
        let fp_id = app.flatpak;
        let is_nat_inst = !pkg_name.is_empty() && inst_native.contains_key(pkg_name);
        let is_aur_inst = !aur_name.is_empty() && inst_native.contains_key(aur_name);
        let is_fp_inst = !fp_id.is_empty() && inst_fp.contains_key(fp_id);

        let (src, target_name, ver, inst) = match sf.as_str() {
            "flatpak" => {
                if !env_info.flatpak || fp_id.is_empty() {
                    continue;
                }
                ("flatpak", fp_id, inst_fp.get(fp_id).cloned().unwrap_or_default(), is_fp_inst)
            }
            "aur" => {
                if env_info.aur.is_none() || aur_name.is_empty() {
                    continue;
                }
                ("aur", aur_name, inst_native.get(aur_name).cloned().unwrap_or_default(), is_aur_inst)
            }
            "native" => {
                if pkg_name.is_empty() {
                    continue;
                }
                ("native", pkg_name, inst_native.get(pkg_name).cloned().unwrap_or_default(), is_nat_inst)
            }
            _ => {
                if !pkg_name.is_empty() {
                    ("native", pkg_name, inst_native.get(pkg_name).cloned().unwrap_or_default(), is_nat_inst || is_fp_inst)
                } else if env_info.aur.is_some() && !aur_name.is_empty() {
                    ("aur", aur_name, inst_native.get(aur_name).cloned().unwrap_or_default(), is_aur_inst || is_fp_inst)
                } else if env_info.flatpak && !fp_id.is_empty() {
                    ("flatpak", fp_id, inst_fp.get(fp_id).cloned().unwrap_or_default(), is_fp_inst)
                } else {
                    continue;
                }
            }
        };

        if !ql.is_empty()
            && !target_name.to_lowercase().contains(&ql)
            && !app.desc.to_lowercase().contains(&ql)
            && !app.cat.to_lowercase().contains(&ql)
        {
            continue;
        }

        out.push(SearchItem {
            name: target_name.to_string(),
            version: ver,
            description: app.desc.to_string(),
            category: Some(app.cat.to_string()),
            icon: if app.icon.is_empty() { target_name.to_string() } else { app.icon.to_string() },
            source: src.to_string(),
            installed: inst,
        });
    }
    out
}

fn parse_pacman_search(
    output: &str,
    source: &str,
    only_aur_prefix: bool,
    limit: usize,
    installed_native: &HashMap<String, String>,
    seen: &mut HashSet<(String, String)>,
    out: &mut Vec<SearchItem>,
) {
    let lines: Vec<&str> = output.lines().collect();
    let mut i = 0;
    while i < lines.len() && out.len() < limit {
        let hdr = lines[i];
        let valid = if only_aur_prefix {
            !hdr.starts_with(' ') && hdr.starts_with("aur/")
        } else {
            !hdr.starts_with(' ') && hdr.contains('/')
        };
        if valid {
            if let Some((_, left)) = hdr.split_once('/') {
                let mut parts = left.split_whitespace();
                let pkg_name = parts.next().unwrap_or("").to_string();
                let pkg_ver = parts.next().unwrap_or("").to_string();
                let desc = if i + 1 < lines.len() && lines[i + 1].starts_with(' ') {
                    lines[i + 1].trim().to_string()
                } else {
                    String::new()
                };
                let key = (source.to_string(), pkg_name.clone());
                if !pkg_name.is_empty() && seen.insert(key) {
                    let installed = installed_native.contains_key(&pkg_name);
                    out.push(SearchItem {
                        name: pkg_name,
                        version: pkg_ver,
                        description: desc,
                        category: None,
                        icon: String::new(),
                        source: source.to_string(),
                        installed,
                    });
                }
            }
            i += 2;
        } else {
            i += 1;
        }
    }
}

fn search_packages(env_info: &EnvInfo, query: &str, source_filter: &str, mode: &str) -> Vec<SearchItem> {
    let q: String = query
        .trim()
        .chars()
        .filter(|c| !c.is_control())
        .take(80)
        .collect();
    let sf = match source_filter.trim().to_lowercase().as_str() {
        "native" => "native",
        "aur" => "aur",
        "flatpak" => "flatpak",
        _ => "all",
    };
    let md = match mode.trim().to_lowercase().as_str() {
        "installed" => "installed",
        "install" => "install",
        "featured" => "featured",
        _ => "all",
    };

    if md == "featured" {
        return get_featured(env_info, &q, sf);
    }

    let inst_native = if matches!(sf, "all" | "native" | "aur") {
        installed_native_set(env_info)
    } else {
        HashMap::new()
    };
    let inst_fp = if matches!(sf, "all" | "flatpak") {
        installed_flatpak_set(env_info)
    } else {
        HashMap::new()
    };
    let icon_map = build_desktop_icon_map();

    if md == "installed" || (md == "all" && q.is_empty()) {
        let ql = q.to_lowercase();
        let mut gui_items = Vec::new();
        let mut cli_items = Vec::new();

        if matches!(sf, "all" | "native") {
            let mut names: Vec<&String> = inst_native.keys().collect();
            names.sort();
            for name in names {
                if !ql.is_empty() && !name.to_lowercase().contains(&ql) {
                    continue;
                }
                let ico = resolve_icon(name, &icon_map);
                let is_gui = !ico.is_empty();
                let item = SearchItem {
                    name: name.clone(),
                    version: inst_native[name].clone(),
                    description: if is_gui { "Програма" } else { "Системний пакет" }.to_string(),
                    category: None,
                    icon: ico,
                    source: "native".to_string(),
                    installed: true,
                };
                if is_gui {
                    gui_items.push(item);
                } else {
                    cli_items.push(item);
                }
            }
        }
        if matches!(sf, "all" | "flatpak") {
            let mut names: Vec<&String> = inst_fp.keys().collect();
            names.sort();
            for name in names {
                if !ql.is_empty() && !name.to_lowercase().contains(&ql) {
                    continue;
                }
                let ico = {
                    let r = resolve_icon(name, &icon_map);
                    if r.is_empty() { name.clone() } else { r }
                };
                gui_items.push(SearchItem {
                    name: name.clone(),
                    version: inst_fp[name].clone(),
                    description: "Додаток Flatpak".to_string(),
                    category: None,
                    icon: ico,
                    source: "flatpak".to_string(),
                    installed: true,
                });
            }
        }
        gui_items.extend(cli_items);
        gui_items.truncate(100);
        return gui_items;
    }

    if q.is_empty() {
        return Vec::new();
    }

    let mut results = Vec::new();
    let mut seen: HashSet<(String, String)> = HashSet::new();

    match env_info.native.as_deref() {
        Some("pacman") => {
            if matches!(sf, "all" | "native") {
                let (rc, out) = run_capture("pacman", &["-Ss", &q]);
                if rc == 0 {
                    parse_pacman_search(&out, "native", false, 35, &inst_native, &mut seen, &mut results);
                }
            }
            if matches!(sf, "all" | "aur") && results.len() < 55 {
                if let Some(ref aur) = env_info.aur {
                    let (rc, out) = run_capture(aur, &["-Ssa", &q]);
                    if rc == 0 {
                        parse_pacman_search(&out, "aur", true, 55, &inst_native, &mut seen, &mut results);
                    }
                }
            }
        }
        Some("apt-get") if matches!(sf, "all" | "native") => {
            let (rc, out) = run_capture("apt-cache", &["search", &q]);
            if rc == 0 {
                for line in out.lines().take(40) {
                    if let Some((pkg_name, desc)) = line.split_once(" - ") {
                        let pn = pkg_name.trim().to_string();
                        let ver = inst_native.get(&pn).cloned().unwrap_or_default();
                        let installed = inst_native.contains_key(&pn);
                        results.push(SearchItem {
                            name: pn,
                            version: ver,
                            description: desc.trim().to_string(),
                            category: None,
                            icon: String::new(),
                            source: "native".to_string(),
                            installed,
                        });
                    }
                }
            }
        }
        Some("dnf") if matches!(sf, "all" | "native") => {
            let (rc, out) = run_capture("dnf", &["search", "-q", &q]);
            if rc == 0 {
                for line in out.lines().take(40) {
                    if let Some((left, desc)) = line.split_once(" : ") {
                        let pn = left
                            .trim()
                            .rsplit_once('.')
                            .map(|(n, _)| n)
                            .unwrap_or(left.trim())
                            .to_string();
                        if seen.insert(("native".to_string(), pn.clone())) {
                            let ver = inst_native.get(&pn).cloned().unwrap_or_default();
                            let installed = inst_native.contains_key(&pn);
                            results.push(SearchItem {
                                name: pn,
                                version: ver,
                                description: desc.trim().to_string(),
                                category: None,
                                icon: String::new(),
                                source: "native".to_string(),
                                installed,
                            });
                        }
                    }
                }
            }
        }
        Some("zypper") if matches!(sf, "all" | "native") => {
            let (rc, out) = run_capture("zypper", &["-q", "se", &q]);
            if rc == 0 {
                for line in out.lines() {
                    let t = line.trim();
                    if !t.contains('|') || t.starts_with("S ") || t.starts_with("--") {
                        continue;
                    }
                    let cols: Vec<&str> = t.split('|').map(|c| c.trim()).collect();
                    if cols.len() >= 3 && !cols[1].is_empty() && results.len() < 40 {
                        let pn = cols[1].to_string();
                        let ver = inst_native.get(&pn).cloned().unwrap_or_default();
                        let installed = inst_native.contains_key(&pn);
                        results.push(SearchItem {
                            name: pn,
                            version: ver,
                            description: cols[2].to_string(),
                            category: None,
                            icon: String::new(),
                            source: "native".to_string(),
                            installed,
                        });
                    }
                }
            }
        }
        _ => {}
    }

    if matches!(sf, "all" | "flatpak") && env_info.flatpak {
        let (rc, out) = run_capture(
            "flatpak",
            &["search", "--columns=application,version,description", &q],
        );
        if rc == 0 {
            for line in out.lines().take(20) {
                let parts: Vec<&str> = line.split('\t').collect();
                if let Some(app_id) = parts.first().map(|s| s.trim()).filter(|s| !s.is_empty()) {
                    let ver = parts.get(1).map(|s| s.trim()).unwrap_or("").to_string();
                    let desc = parts.get(2).map(|s| s.trim()).unwrap_or("Flatpak").to_string();
                    let installed = inst_fp.contains_key(app_id);
                    results.push(SearchItem {
                        name: app_id.to_string(),
                        version: ver,
                        description: desc,
                        category: None,
                        icon: String::new(),
                        source: "flatpak".to_string(),
                        installed,
                    });
                }
            }
        }
    }

    for item in &mut results {
        if item.icon.is_empty() {
            let r = resolve_icon(&item.name, &icon_map);
            item.icon = if r.is_empty() { item.name.clone() } else { r };
        }
    }

    results
}

fn stream_cmd(program: &str, args: &[&str], stdin_data: Option<&str>) -> i32 {
    println!("$ {program} {}", args.join(" "));
    let _ = io::stdout().flush();

    let mut cmd = Command::new(program);
    cmd.args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if stdin_data.is_some() {
        cmd.stdin(Stdio::piped());
    } else {
        cmd.stdin(Stdio::null());
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(e) => {
            println!("Помилка запуску {program}: {e}");
            return 1;
        }
    };

    if let (Some(data), Some(mut sin)) = (stdin_data, child.stdin.take()) {
        let _ = sin.write_all(data.as_bytes());
        let _ = sin.flush();
    }

    let stderr_handle = child.stderr.take().map(|err_pipe| {
        std::thread::spawn(move || {
            let reader = BufReader::new(err_pipe);
            for line in reader.lines().map_while(Result::ok) {
                println!("{line}");
                let _ = io::stdout().flush();
            }
        })
    });

    if let Some(out_pipe) = child.stdout.take() {
        let reader = BufReader::new(out_pipe);
        for line in reader.lines().map_while(Result::ok) {
            println!("{line}");
            let _ = io::stdout().flush();
        }
    }
    if let Some(h) = stderr_handle {
        let _ = h.join();
    }

    child.wait().ok().and_then(|s| s.code()).unwrap_or(1)
}

fn run_priv(env_info: &EnvInfo, args: &[&str], password: Option<&str>) -> i32 {
    if env_info.polkit_agent && env_info.pkexec {
        return stream_cmd("pkexec", args, None);
    }
    if let Some(pwd) = password {
        let mut full = vec!["-S", "-p", ""];
        full.extend_from_slice(args);
        let input = format!("{pwd}\n");
        return stream_cmd("sudo", &full, Some(&input));
    }
    println!("Потрібна автентифікація (немає Polkit-агента і не передано пароль).");
    1
}

fn warmup_sudo(password: Option<&str>) -> bool {
    let Some(pwd) = password else {
        return false;
    };
    let Ok(mut child) = Command::new("sudo")
        .args(["-S", "-p", "", "-v"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    else {
        return false;
    };
    if let Some(mut sin) = child.stdin.take() {
        let _ = sin.write_all(format!("{pwd}\n").as_bytes());
    }
    child.wait().map(|s| s.success()).unwrap_or(false)
}

fn run_action(
    env_info: &EnvInfo,
    action: &str,
    source: &str,
    pkg_name: &str,
    password: Option<&str>,
) -> i32 {
    let native = env_info.native.as_deref();

    if action == "upgrade-all" {
        let rc = match native {
            Some("pacman") => {
                let r = run_priv(env_info, &["pacman", "-Syu", "--noconfirm"], password);
                if r == 0 {
                    if let Some(ref aur) = env_info.aur {
                        println!("\n--- Оновлення AUR ({aur}) ---");
                        warmup_sudo(password);
                        let mut aur_args = vec!["-Sua", "--noconfirm"];
                        if aur == "paru" {
                            aur_args.push("--skipreview");
                        }
                        stream_cmd(aur, &aur_args, None);
                    }
                }
                r
            }
            Some("apt-get") => {
                let r = run_priv(env_info, &["apt-get", "update"], password);
                if r == 0 {
                    run_priv(
                        env_info,
                        &["env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "upgrade", "-y"],
                        password,
                    )
                } else {
                    r
                }
            }
            Some("dnf") => run_priv(env_info, &["dnf", "upgrade", "-y"], password),
            Some("zypper") => run_priv(env_info, &["zypper", "--non-interactive", "update"], password),
            _ => {
                println!("Системний пакетний менеджер не знайдено.");
                1
            }
        };
        if rc == 0 && env_info.flatpak {
            println!("\n--- Оновлення Flatpak ---");
            stream_cmd("flatpak", &["update", "-y", "--noninteractive"], None);
        }
        return rc;
    }

    let pkg = match validate_pkg_name(pkg_name) {
        Ok(p) => p,
        Err(e) => {
            println!("{e}");
            return 2;
        }
    };

    if action == "remove" && PROTECTED_PACKAGES.contains(&pkg.to_lowercase().as_str()) {
        println!("Помилка безпеки: пакет '{pkg}' є критичним для системи, видалення заблоковано.");
        return 2;
    }

    if source == "flatpak" {
        if !env_info.flatpak {
            println!("Flatpak не встановлено.");
            return 1;
        }
        return match action {
            "install" => stream_cmd("flatpak", &["install", "-y", "--noninteractive", &pkg], None),
            "remove" => stream_cmd("flatpak", &["uninstall", "-y", &pkg], None),
            "upgrade-one" => stream_cmd("flatpak", &["update", "-y", "--noninteractive", &pkg], None),
            _ => {
                println!("Невідома дія: {action}");
                1
            }
        };
    }

    if source == "aur" {
        let Some(ref aur) = env_info.aur else {
            println!("AUR-хелпер (paru/yay) не знайдено.");
            return 1;
        };
        return match action {
            "install" | "upgrade-one" => {
                if password.is_some() && !warmup_sudo(password) {
                    println!("Невірний пароль sudo.");
                    return 1;
                }
                let mut aur_args = vec!["-S", "--noconfirm"];
                if aur == "paru" {
                    aur_args.push("--skipreview");
                }
                aur_args.push(&pkg);
                stream_cmd(aur, &aur_args, None)
            }
            "remove" => run_priv(env_info, &["pacman", "-Rs", "--noconfirm", &pkg], password),
            _ => {
                println!("Невідома дія для AUR: {action}");
                1
            }
        };
    }

    match (native, action) {
        (Some("pacman"), "install") => run_priv(env_info, &["pacman", "-Sy", "--noconfirm", "--needed", &pkg], password),
        (Some("pacman"), "remove") => run_priv(env_info, &["pacman", "-Rs", "--noconfirm", &pkg], password),
        (Some("pacman"), "upgrade-one") => run_priv(env_info, &["pacman", "-Sy", "--noconfirm", &pkg], password),
        (Some("apt-get"), "install") => run_priv(env_info, &["env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "install", "-y", &pkg], password),
        (Some("apt-get"), "remove") => run_priv(env_info, &["env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "remove", "-y", &pkg], password),
        (Some("apt-get"), "upgrade-one") => run_priv(env_info, &["env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "install", "--only-upgrade", "-y", &pkg], password),
        (Some("dnf"), "install") => run_priv(env_info, &["dnf", "install", "-y", &pkg], password),
        (Some("dnf"), "remove") => run_priv(env_info, &["dnf", "remove", "-y", &pkg], password),
        (Some("dnf"), "upgrade-one") => run_priv(env_info, &["dnf", "upgrade", "-y", &pkg], password),
        (Some("zypper"), "install") => run_priv(env_info, &["zypper", "--non-interactive", "install", &pkg], password),
        (Some("zypper"), "remove") => run_priv(env_info, &["zypper", "--non-interactive", "remove", &pkg], password),
        (Some("zypper"), "upgrade-one") => run_priv(env_info, &["zypper", "--non-interactive", "update", &pkg], password),
        _ => {
            println!("Непідтримувана дія '{action}'.");
            1
        }
    }
}

pub fn run(args: &[String]) -> i32 {
    let mut stdin_pass = false;
    let mut pos: Vec<&str> = Vec::new();
    for a in args {
        if a == "--stdin-pass" {
            stdin_pass = true;
        } else {
            pos.push(a.as_str());
        }
    }

    let Some(&cmd) = pos.first() else {
        eprintln!("Usage: qsua pkg [--stdin-pass] <detect|updates|search|run> ...");
        return 1;
    };

    let env_info = detect_env();
    match cmd {
        "detect" => {
            if let Ok(s) = serde_json::to_string(&env_info) {
                println!("{s}");
            }
            0
        }
        "updates" => {
            let list = get_updates(&env_info);
            if let Ok(s) = serde_json::to_string(&list) {
                println!("{s}");
            }
            0
        }
        "search" => {
            let q = pos.get(1).copied().unwrap_or("");
            let sf = pos.get(2).copied().unwrap_or("all");
            let md = pos.get(3).copied().unwrap_or("all");
            let list = search_packages(&env_info, q, sf, md);
            if let Ok(s) = serde_json::to_string(&list) {
                println!("{s}");
            }
            0
        }
        "run" => {
            let action = pos.get(1).copied().unwrap_or("");
            let source = pos.get(2).copied().unwrap_or("native");
            let pkg = pos.get(3).copied().unwrap_or("");
            let password = if stdin_pass {
                let mut line = String::new();
                let _ = io::stdin().lock().read_line(&mut line);
                Some(line.trim_end_matches(['\r', '\n']).to_string())
            } else {
                None
            };
            run_action(&env_info, action, source, pkg, password.as_deref())
        }
        other => {
            eprintln!("qsua pkg: unknown command '{other}'");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_package_names() {
        assert!(validate_pkg_name("firefox").is_ok());
        assert!(validate_pkg_name("org.mozilla.firefox").is_ok());
        assert!(validate_pkg_name("libstdc++6").is_ok());
        assert!(validate_pkg_name("-bad").is_err());
        assert!(validate_pkg_name("foo;rm -rf /").is_err());
        assert!(validate_pkg_name("").is_err());
    }

    #[test]
    fn parses_pacman_updates_and_search() {
        let up = parse_pacman_updates(
            "firefox 161.0-1 -> 162.0-1\nmesa 25.1-1 -> 25.2-1\n",
            "native",
        );
        assert_eq!(up.len(), 2);
        assert_eq!(up[0].name, "firefox");
        assert_eq!(up[0].current, "161.0-1");
        assert_eq!(up[0].new, "162.0-1");

        let mut inst = HashMap::new();
        inst.insert("firefox".to_string(), "162.0-1".to_string());
        let mut seen = HashSet::new();
        let mut out = Vec::new();
        parse_pacman_search(
            "extra/firefox 162.0-1 [installed]\n    Fast web browser\nextra/chromium 135.0-1\n    Open browser\n",
            "native",
            false,
            35,
            &inst,
            &mut seen,
            &mut out,
        );
        assert_eq!(out.len(), 2);
        assert!(out[0].installed);
        assert!(!out[1].installed);
        assert_eq!(out[0].description, "Fast web browser");
    }
}
