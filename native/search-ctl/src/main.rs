use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{self, Command};
use std::time::{SystemTime, UNIX_EPOCH};

const CACHE_VERSION: u32 = 3;

#[derive(Serialize, Deserialize, Clone)]
struct AppRecord {
    id: String,
    name: String,
    #[serde(rename = "nameDefault")]
    name_default: String,
    #[serde(rename = "genericName")]
    generic_name: String,
    #[serde(rename = "genericNameDefault")]
    generic_name_default: String,
    comment: String,
    keywords: Vec<String>,
    categories: Vec<String>,
    icon: String,
    exec: String,
    #[serde(rename = "execName")]
    exec_name: String,
    terminal: bool,
    #[serde(rename = "workingDirectory")]
    working_directory: String,
    #[serde(default)]
    frecency: f64,
}

#[derive(Serialize, Deserialize)]
struct AppsCache {
    version: u32,
    signature: String,
    apps: Vec<AppRecord>,
}

#[derive(Serialize, Deserialize, Default)]
struct FrecencyEntry {
    count: u64,
    #[serde(rename = "lastUsed")]
    last_used: u64,
}

#[derive(Serialize)]
struct ClipboardItem {
    id: String,
    raw: String,
    preview: String,
    #[serde(rename = "isImage")]
    is_image: bool,
    #[serde(rename = "imageExt")]
    image_ext: String,
    #[serde(rename = "imageMeta")]
    image_meta: String,
    kind: String,
}

#[derive(Serialize)]
struct ClipboardOutput {
    total: usize,
    items: Vec<ClipboardItem>,
}

fn home_dir() -> PathBuf {
    env::var("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("/tmp"))
}

fn cache_file_path() -> PathBuf {
    let base = env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"));
    base.join("quickshell-search").join("apps.json")
}

fn frecency_file_path() -> PathBuf {
    let base = env::var("XDG_STATE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/state"));
    base.join("quickshell").join("frecency.json")
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn load_frecency() -> HashMap<String, FrecencyEntry> {
    let path = frecency_file_path();
    fs::read_to_string(&path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

fn save_frecency(map: &HashMap<String, FrecencyEntry>) -> Result<(), String> {
    let path = frecency_file_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir failed: {e}"))?;
    }
    let json = serde_json::to_string_pretty(map).map_err(|e| format!("json failed: {e}"))?;
    let tmp = path.with_extension(format!("tmp.{}", process::id()));
    fs::write(&tmp, json).map_err(|e| format!("write failed: {e}"))?;
    fs::rename(&tmp, &path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("rename failed: {e}")
    })
}

fn frecency_score(entry: &FrecencyEntry, now: u64) -> f64 {
    let age_days = now.saturating_sub(entry.last_used) as f64 / 86400.0;
    let recency = if age_days < 0.25 {
        4.0
    } else if age_days < 1.0 {
        2.5
    } else if age_days < 7.0 {
        1.5
    } else if age_days < 30.0 {
        0.8
    } else {
        0.3
    };
    (entry.count as f64).ln_1p() * 10.0 * recency
}

fn xdg_application_dirs() -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    let mut seen = HashSet::new();

    let mut push_dir = |p: PathBuf| {
        if p.is_dir() {
            let key = fs::canonicalize(&p).unwrap_or_else(|_| p.clone());
            if seen.insert(key) {
                dirs.push(p);
            }
        }
    };

    let data_home = env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"));
    push_dir(data_home.join("applications"));
    push_dir(data_home.join("flatpak/exports/share/applications"));

    let data_dirs = env::var("XDG_DATA_DIRS")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "/usr/local/share:/usr/share".to_string());
    for part in data_dirs.split(':') {
        if !part.trim().is_empty() {
            push_dir(PathBuf::from(part).join("applications"));
        }
    }
    push_dir(PathBuf::from("/var/lib/flatpak/exports/share/applications"));
    dirs
}

fn current_locales() -> Vec<String> {
    let raw = env::var("LC_MESSAGES")
        .ok()
        .filter(|s| !s.is_empty())
        .or_else(|| env::var("LANG").ok().filter(|s| !s.is_empty()))
        .unwrap_or_else(|| "en".to_string());
    let clean = raw.split('.').next().unwrap_or(&raw);
    let clean = clean.split('@').next().unwrap_or(clean);
    let mut out = Vec::new();
    if !clean.is_empty() && clean != "C" && clean != "POSIX" {
        out.push(clean.to_string());
        if let Some((lang, _)) = clean.split_once('_') {
            if !lang.is_empty() {
                out.push(lang.to_string());
            }
        }
    }
    out
}

fn current_desktops() -> HashSet<String> {
    env::var("XDG_CURRENT_DESKTOP")
        .unwrap_or_default()
        .split(':')
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| !s.is_empty())
        .collect()
}

fn compute_dirs_signature(dirs: &[PathBuf], locales: &[String]) -> String {
    let mut parts = Vec::with_capacity(dirs.len() + 2);
    parts.push(format!("v{CACHE_VERSION}"));
    parts.push(locales.join(","));
    for d in dirs {
        let mtime = fs::metadata(d)
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|x| x.as_nanos())
            .unwrap_or(0);
        parts.push(format!("{}={}", d.to_string_lossy(), mtime));
    }
    parts.join("|")
}

fn parse_desktop_file(
    path: &Path,
    desktop_id: &str,
    locales: &[String],
    desktops: &HashSet<String>,
) -> Option<AppRecord> {
    let content = fs::read_to_string(path).ok()?;
    let mut in_entry = false;
    let mut kv: HashMap<String, String> = HashMap::new();

    for raw_line in content.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            in_entry = line == "[Desktop Entry]";
            continue;
        }
        if !in_entry {
            continue;
        }
        if let Some((k, v)) = line.split_once('=') {
            kv.entry(k.trim().to_string()).or_insert_with(|| v.trim().to_string());
        }
    }

    if kv.get("Type").map(|s| s.as_str()) != Some("Application") {
        return None;
    }
    if kv.get("NoDisplay").map(|s| s.eq_ignore_ascii_case("true")).unwrap_or(false)
        || kv.get("Hidden").map(|s| s.eq_ignore_ascii_case("true")).unwrap_or(false)
    {
        return None;
    }

    if let Some(only) = kv.get("OnlyShowIn") {
        if !desktops.is_empty() {
            let allowed = only
                .split(';')
                .map(|s| s.trim().to_ascii_lowercase())
                .any(|s| !s.is_empty() && desktops.contains(&s));
            if !allowed {
                return None;
            }
        }
    }
    if let Some(not_in) = kv.get("NotShowIn") {
        if !desktops.is_empty() {
            let blocked = not_in
                .split(';')
                .map(|s| s.trim().to_ascii_lowercase())
                .any(|s| !s.is_empty() && desktops.contains(&s));
            if blocked {
                return None;
            }
        }
    }

    let exec_val = kv.get("Exec").cloned().unwrap_or_default();
    if exec_val.is_empty() {
        return None;
    }

    let lookup_loc = |base: &str| -> String {
        for loc in locales {
            let lk = format!("{base}[{loc}]");
            if let Some(v) = kv.get(&lk) {
                if !v.is_empty() {
                    return v.clone();
                }
            }
        }
        kv.get(base).cloned().unwrap_or_default()
    };

    let name_default = kv.get("Name").cloned().unwrap_or_default();
    let name = lookup_loc("Name");
    if name.is_empty() {
        return None;
    }
    let generic_default = kv.get("GenericName").cloned().unwrap_or_default();
    let generic_name = lookup_loc("GenericName");
    let comment = lookup_loc("Comment");
    let keywords: Vec<String> = lookup_loc("Keywords")
        .split(';')
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    let categories: Vec<String> = kv
        .get("Categories")
        .map(|s| {
            s.split(';')
                .map(|x| x.trim().to_string())
                .filter(|x| !x.is_empty())
                .collect()
        })
        .unwrap_or_default();
    let icon = kv.get("Icon").cloned().unwrap_or_default();
    let terminal = kv
        .get("Terminal")
        .map(|s| s.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    let working_directory = kv.get("Path").cloned().unwrap_or_default();

    let exec_name = extract_exec_name(&exec_val);

    Some(AppRecord {
        id: desktop_id.to_string(),
        name,
        name_default,
        generic_name,
        generic_name_default: generic_default,
        comment,
        keywords,
        categories,
        icon,
        exec: exec_val,
        exec_name,
        terminal,
        working_directory,
        frecency: 0.0,
    })
}

fn extract_exec_name(exec: &str) -> String {
    for tok in exec.split_whitespace() {
        if tok == "env" || tok.contains('=') {
            continue;
        }
        let clean = tok.trim_matches('"').trim_matches('\'');
        if let Some(base) = Path::new(clean).file_name().and_then(|n| n.to_str()) {
            return base.to_string();
        }
        return clean.to_string();
    }
    String::new()
}

fn load_or_scan_apps() -> AppsCache {
    let dirs = xdg_application_dirs();
    let locales = current_locales();
    let signature = compute_dirs_signature(&dirs, &locales);
    let cache_path = cache_file_path();

    if let Ok(raw) = fs::read_to_string(&cache_path) {
        if let Ok(cached) = serde_json::from_str::<AppsCache>(&raw) {
            if cached.version == CACHE_VERSION && cached.signature == signature {
                return cached;
            }
        }
    }

    let desktops = current_desktops();
    let mut seen_ids = HashSet::new();
    let mut apps = Vec::new();

    for dir in &dirs {
        let rd = match fs::read_dir(dir) {
            Ok(r) => r,
            Err(_) => continue,
        };
        for entry in rd.flatten() {
            let p = entry.path();
            if p.extension().and_then(|e| e.to_str()) != Some("desktop") {
                continue;
            }
            let desktop_id = match p.file_name().and_then(|n| n.to_str()) {
                Some(n) => n.strip_suffix(".desktop").unwrap_or(n).to_string(),
                None => continue,
            };
            if !seen_ids.insert(desktop_id.clone()) {
                continue;
            }
            if let Some(rec) = parse_desktop_file(&p, &desktop_id, &locales, &desktops) {
                apps.push(rec);
            }
        }
    }

    apps.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));

    let cache = AppsCache {
        version: CACHE_VERSION,
        signature,
        apps,
    };

    if let Some(parent) = cache_path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    if let Ok(json) = serde_json::to_string(&cache) {
        let tmp = cache_path.with_extension(format!("tmp.{}", process::id()));
        if fs::write(&tmp, json).is_ok() {
            let _ = fs::rename(&tmp, &cache_path);
        }
    }
    cache
}

// Fast Unicode-aware (Latin + Cyrillic) fuzzy scorer: exact > prefix > word-boundary > substring > acronym > subsequence
fn fuzzy_score(query: &str, title: &str, haystack: &str) -> Option<f64> {
    let q = query.trim().to_lowercase();
    if q.is_empty() {
        return Some(0.0);
    }
    let t = title.to_lowercase();
    if t == q {
        return Some(1000.0);
    }
    if t.starts_with(&q) {
        return Some(850.0 - (t.len().saturating_sub(q.len()) as f64) * 0.5);
    }
    if let Some(pos) = t.find(&q) {
        let boundary = pos == 0
            || t[..pos]
                .chars()
                .last()
                .map(|c| !c.is_alphanumeric())
                .unwrap_or(true);
        return Some(if boundary { 720.0 } else { 620.0 } - pos as f64);
    }

    let h = haystack.to_lowercase();
    if let Some(pos) = h.find(&q) {
        return Some(450.0 - (pos as f64 * 0.25).min(150.0));
    }

    // Acronym match on title words (e.g. "vsc" -> "Visual Studio Code")
    let initials: String = t
        .split(|c: char| !c.is_alphanumeric())
        .filter_map(|w| w.chars().next())
        .collect();
    if initials.starts_with(&q) {
        return Some(520.0);
    }

    // Ordered character subsequence on title, then haystack
    if let Some(s) = subseq_score(&q, &t) {
        return Some(320.0 + s);
    }
    if let Some(s) = subseq_score(&q, &h) {
        return Some(160.0 + s);
    }
    None
}

fn subseq_score(query: &str, text: &str) -> Option<f64> {
    let q_chars: Vec<char> = query.chars().collect();
    let mut qi = 0usize;
    let mut consecutive = 0usize;
    let mut bonus = 0.0f64;
    for ch in text.chars() {
        if qi < q_chars.len() && ch == q_chars[qi] {
            qi += 1;
            consecutive += 1;
            bonus += (consecutive as f64) * 4.0;
        } else {
            consecutive = 0;
        }
    }
    if qi == q_chars.len() {
        Some(bonus.min(120.0))
    } else {
        None
    }
}

fn cmd_apps(args: &[String]) -> i32 {
    let mut query = String::new();
    let mut limit: usize = 0;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--query" => {
                i += 1;
                if i < args.len() {
                    query = args[i].clone();
                }
            }
            "--limit" => {
                i += 1;
                if i < args.len() {
                    limit = args[i].parse().unwrap_or(0);
                }
            }
            _ => {}
        }
        i += 1;
    }

    let mut cache = load_or_scan_apps();
    let frec = load_frecency();
    let now = now_secs();

    for app in &mut cache.apps {
        if let Some(fe) = frec.get(&app.id) {
            app.frecency = (frecency_score(fe, now) * 100.0).round() / 100.0;
        }
    }

    if !query.trim().is_empty() {
        let mut scored: Vec<(f64, AppRecord)> = cache
            .apps
            .into_iter()
            .filter_map(|app| {
                let hay = format!(
                    "{} {} {} {} {} {} {} {}",
                    app.name,
                    app.name_default,
                    app.generic_name,
                    app.comment,
                    app.keywords.join(" "),
                    app.categories.join(" "),
                    app.id,
                    app.exec_name
                );
                let s = fuzzy_score(&query, &app.name, &hay)?;
                Some((s + app.frecency * 2.5, app))
            })
            .collect();
        scored.sort_by(|a, b| {
            b.0.partial_cmp(&a.0)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| a.1.name.to_lowercase().cmp(&b.1.name.to_lowercase()))
        });
        cache.apps = scored.into_iter().map(|(_, a)| a).collect();
    } else {
        // Put frequently launched apps first while preserving alphabetical order for unused ones
        cache.apps.sort_by(|a, b| {
            b.frecency
                .partial_cmp(&a.frecency)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
        });
    }

    if limit > 0 && cache.apps.len() > limit {
        cache.apps.truncate(limit);
    }

    match serde_json::to_string(&cache) {
        Ok(json) => {
            println!("{json}");
            0
        }
        Err(e) => {
            eprintln!("search-ctl apps: json error: {e}");
            1
        }
    }
}

fn cmd_record(args: &[String]) -> i32 {
    if args.is_empty() || args[0].trim().is_empty() {
        eprintln!("Usage: search-ctl record <desktop_id>");
        return 2;
    }
    let raw = args[0].trim();
    let id = raw.strip_suffix(".desktop").unwrap_or(raw).to_string();
    let mut map = load_frecency();
    let entry = map.entry(id).or_default();
    entry.count = entry.count.saturating_add(1);
    entry.last_used = now_secs();
    if let Err(e) = save_frecency(&map) {
        eprintln!("search-ctl record: {e}");
        return 1;
    }
    0
}

fn parse_cliphist_line(line: &str) -> Option<ClipboardItem> {
    let (id, rest) = line.split_once('\t')?;
    let id = id.trim();
    if id.is_empty() {
        return None;
    }
    let trimmed = rest.trim();

    // Detect `[[ binary data 123 KiB png 1920x1080 ]]`
    if trimmed.starts_with("[[ binary data ") && trimmed.ends_with("]]") {
        let inner = trimmed
            .trim_start_matches("[[ binary data ")
            .trim_end_matches("]]")
            .trim();
        let parts: Vec<&str> = inner.split_whitespace().collect();
        let mut ext = String::new();
        for p in &parts {
            let low = p.to_ascii_lowercase();
            if matches!(low.as_str(), "png" | "jpg" | "jpeg" | "webp" | "gif" | "bmp" | "svg") {
                ext = low;
                break;
            }
        }
        let is_image = !ext.is_empty();
        return Some(ClipboardItem {
            id: id.to_string(),
            raw: rest.to_string(),
            preview: inner.to_string(),
            is_image,
            image_ext: ext,
            image_meta: inner.to_string(),
            kind: if is_image { "image" } else { "binary" }.to_string(),
        });
    }

    let kind = if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        "url"
    } else if trimmed.starts_with('#')
        && (trimmed.len() == 4 || trimmed.len() == 7 || trimmed.len() == 9)
        && trimmed[1..].chars().all(|c| c.is_ascii_hexdigit())
    {
        "color"
    } else {
        "text"
    };

    Some(ClipboardItem {
        id: id.to_string(),
        raw: rest.to_string(),
        preview: trimmed.chars().take(240).collect(),
        is_image: false,
        image_ext: String::new(),
        image_meta: String::new(),
        kind: kind.to_string(),
    })
}

fn cmd_clipboard(args: &[String]) -> i32 {
    if args.is_empty() || args[0] != "list" {
        eprintln!("Usage: search-ctl clipboard list [--query <str>] [--limit <N>]");
        return 2;
    }
    let mut query = String::new();
    let mut limit: usize = 500;

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--query" => {
                i += 1;
                if i < args.len() {
                    query = args[i].clone();
                }
            }
            "--limit" => {
                i += 1;
                if i < args.len() {
                    limit = args[i].parse().unwrap_or(500);
                }
            }
            _ => {}
        }
        i += 1;
    }

    let out = match Command::new("cliphist").arg("list").output() {
        Ok(o) => o,
        Err(e) => {
            eprintln!("search-ctl clipboard: failed to run cliphist: {e}");
            return 1;
        }
    };
    if !out.status.success() {
        eprintln!("search-ctl clipboard: cliphist list failed");
        return out.status.code().unwrap_or(1);
    }

    let text = String::from_utf8_lossy(&out.stdout);
    let mut all_items: Vec<ClipboardItem> = text
        .lines()
        .filter_map(parse_cliphist_line)
        .collect();
    let total = all_items.len();

    if !query.trim().is_empty() {
        let mut scored: Vec<(f64, ClipboardItem)> = all_items
            .into_iter()
            .filter_map(|item| {
                let s = fuzzy_score(&query, &item.preview, &item.raw)?;
                Some((s, item))
            })
            .collect();
        scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
        all_items = scored.into_iter().map(|(_, it)| it).collect();
    }

    if limit > 0 && all_items.len() > limit {
        all_items.truncate(limit);
    }

    let res = ClipboardOutput {
        total,
        items: all_items,
    };
    match serde_json::to_string(&res) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => {
            eprintln!("search-ctl clipboard: json error: {e}");
            1
        }
    }
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        eprintln!("Usage:\n  search-ctl apps [--query <str>] [--limit <N>]\n  search-ctl record <desktop_id>\n  search-ctl clipboard list [--query <str>] [--limit <N>]");
        process::exit(2);
    }
    let code = match args[0].as_str() {
        "apps" => cmd_apps(&args[1..]),
        "record" => cmd_record(&args[1..]),
        "clipboard" => cmd_clipboard(&args[1..]),
        "-h" | "--help" => {
            println!("search-ctl — native app indexer, frecency & clipboard helper for QuickShellUA");
            println!("  search-ctl apps [--query <str>] [--limit <N>]");
            println!("  search-ctl record <desktop_id>");
            println!("  search-ctl clipboard list [--query <str>] [--limit <N>]");
            0
        }
        other => {
            eprintln!("Unknown subcommand: {other}");
            2
        }
    };
    process::exit(code);
}
