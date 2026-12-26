mod calc;
mod convert;
pub mod files;
mod notes_search;
mod symbols;

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

const CACHE_VERSION: u32 = 4;

#[derive(Serialize, Deserialize, Clone)]
struct AppRecord {
    id: String,
    #[serde(rename = "desktopPath", default)]
    desktop_path: String,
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
    mime: String,
    #[serde(rename = "sizeBytes")]
    size_bytes: u64,
    width: u32,
    height: u32,
    #[serde(rename = "blobPath")]
    blob_path: String,
    #[serde(rename = "thumbPath")]
    thumb_path: String,
    #[serde(rename = "timestampMs")]
    timestamp_ms: u64,
    pinned: bool,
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
        desktop_path: path.to_string_lossy().into_owned(),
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

    apps.sort_by_key(|a| a.name.to_lowercase());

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

fn record_frecency_id(id: &str) -> Result<(), String> {
    let mut map = load_frecency();
    let entry = map.entry(id.to_string()).or_default();
    entry.count = entry.count.saturating_add(1);
    entry.last_used = now_secs();
    save_frecency(&map)
}

fn resolve_app<'a>(apps: &'a [AppRecord], raw_id: &str) -> Option<&'a AppRecord> {
    let needle = raw_id.trim();
    if needle.is_empty() {
        return None;
    }
    // 1. Exact canonical ID match (critical for IDs like `org.telegram.desktop`)
    if let Some(app) = apps.iter().find(|a| a.id == needle) {
        return Some(app);
    }
    // 2. Fallback: strip ONE trailing `.desktop` only if exact match failed
    if let Some(stripped) = needle.strip_suffix(".desktop") {
        if let Some(app) = apps.iter().find(|a| a.id == stripped) {
            return Some(app);
        }
    }
    None
}

fn cmd_record(args: &[String]) -> i32 {
    if args.is_empty() || args[0].trim().is_empty() {
        eprintln!("Usage: search-ctl record <desktop_id>");
        return 2;
    }
    let raw = args[0].trim();
    let cache = load_or_scan_apps();
    let canonical = resolve_app(&cache.apps, raw)
        .map(|a| a.id.clone())
        .unwrap_or_else(|| raw.to_string());
    if let Err(e) = record_frecency_id(&canonical) {
        eprintln!("search-ctl record: {e}");
        return 1;
    }
    0
}

/// Parse FreeDesktop `Exec=` line into argv, stripping field codes (%u, %F, etc.).
fn parse_desktop_exec(exec: &str) -> Vec<String> {
    let mut tokens: Vec<String> = Vec::new();
    let mut cur = String::new();
    let mut in_token = false;
    let mut in_double = false;
    let mut in_single = false;
    let mut chars = exec.chars().peekable();

    while let Some(c) = chars.next() {
        if in_single {
            if c == '\'' {
                in_single = false;
            } else {
                cur.push(c);
            }
            continue;
        }
        if in_double {
            if c == '"' {
                in_double = false;
            } else if c == '\\' {
                if let Some(next) = chars.next() {
                    cur.push(next);
                }
            } else {
                cur.push(c);
            }
            continue;
        }
        match c {
            '"' => {
                in_double = true;
                in_token = true;
            }
            '\'' => {
                in_single = true;
                in_token = true;
            }
            '\\' => {
                in_token = true;
                if let Some(next) = chars.next() {
                    cur.push(next);
                }
            }
            ch if ch.is_whitespace() => {
                if in_token {
                    tokens.push(std::mem::take(&mut cur));
                    in_token = false;
                }
            }
            other => {
                in_token = true;
                cur.push(other);
            }
        }
    }
    if in_token {
        tokens.push(cur);
    }

    // Filter / clean FreeDesktop field codes & Flatpak @@u / @@ file-forwarding markers
    let mut argv = Vec::with_capacity(tokens.len());
    for tok in tokens {
        if matches!(tok.as_str(), "@@" | "@@u" | "@@U" | "@@f" | "@@F") {
            continue;
        }
        // Standalone field codes like %f, %F, %u, %U, %d, %D, %n, %N, %i, %c, %k, %v, %m
        if tok.len() == 2 && tok.starts_with('%') {
            let code = tok.as_bytes()[1] as char;
            if matches!(
                code,
                'f' | 'F' | 'u' | 'U' | 'd' | 'D' | 'n' | 'N' | 'i' | 'c' | 'k' | 'v' | 'm'
            ) {
                continue;
            }
            if code == '%' {
                argv.push("%".to_string());
                continue;
            }
        }
        // Strip embedded field codes inside a token (e.g. --url=%u) while unescaping %%
        let mut cleaned = String::with_capacity(tok.len());
        let mut it = tok.chars().peekable();
        while let Some(ch) = it.next() {
            if ch == '%' {
                if let Some(&next) = it.peek() {
                    if next == '%' {
                        it.next();
                        cleaned.push('%');
                        continue;
                    }
                    if matches!(
                        next,
                        'f' | 'F' | 'u' | 'U' | 'd' | 'D' | 'n' | 'N' | 'i' | 'c' | 'k' | 'v' | 'm'
                    ) {
                        it.next();
                        continue;
                    }
                }
            }
            cleaned.push(ch);
        }
        if !cleaned.is_empty() {
            argv.push(cleaned);
        }
    }
    argv
}

fn find_in_path(bin: &str) -> Option<PathBuf> {
    let p = Path::new(bin);
    if p.components().count() > 1 {
        return p.is_file().then(|| p.to_path_buf());
    }
    let path_var = env::var_os("PATH")?;
    for dir in env::split_paths(&path_var) {
        let cand = dir.join(bin);
        if cand.is_file() {
            return Some(cand);
        }
    }
    None
}

fn wrap_terminal(argv: Vec<String>) -> Option<Vec<String>> {
    let mut candidates: Vec<String> = Vec::new();
    if let Ok(term) = env::var("TERMINAL") {
        let t = term.trim().to_string();
        if !t.is_empty() {
            candidates.push(t);
        }
    }
    for name in ["kitty", "alacritty", "foot", "wezterm", "konsole", "ghostty", "xterm"] {
        candidates.push(name.to_string());
    }

    for cand in candidates {
        let parts: Vec<String> = cand.split_whitespace().map(str::to_string).collect();
        if parts.is_empty() {
            continue;
        }
        let Some(resolved) = find_in_path(&parts[0]) else {
            continue;
        };
        let base = resolved
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or(&parts[0]);
        let mut out = vec![resolved.to_string_lossy().into_owned()];
        out.extend_from_slice(&parts[1..]);
        match base {
            "kitty" | "foot" | "xdg-terminal-exec" => {}
            "wezterm" => {
                out.push("start".to_string());
                out.push("--".to_string());
            }
            "gnome-terminal" | "kgx" | "ptyxis" => out.push("--".to_string()),
            "xfce4-terminal" | "terminator" => out.push("-x".to_string()),
            _ => out.push("-e".to_string()),
        }
        out.extend(argv);
        return Some(out);
    }
    None
}

fn shell_quote(arg: &str) -> String {
    if !arg.is_empty()
        && arg
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'/' | b'-' | b'_' | b'.' | b':' | b'=' | b'@'))
    {
        return arg.to_string();
    }
    format!("'{}'", arg.replace('\'', "'\\''"))
}

fn lua_quote(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            _ => out.push(ch),
        }
    }
    out.push('"');
    out
}

fn cmd_launch(args: &[String]) -> i32 {
    let mut dry_run = false;
    let mut target_id = String::new();
    for a in args {
        if a == "--dry-run" {
            dry_run = true;
        } else if target_id.is_empty() {
            target_id = a.clone();
        }
    }
    if target_id.trim().is_empty() {
        eprintln!("Usage: search-ctl launch [--dry-run] <desktop_id>");
        return 2;
    }

    let cache = load_or_scan_apps();
    let Some(app) = resolve_app(&cache.apps, &target_id) else {
        eprintln!("search-ctl launch: desktop entry not found: {target_id}");
        return 1;
    };

    let cwd = if !app.working_directory.trim().is_empty()
        && Path::new(&app.working_directory).is_dir()
    {
        Some(app.working_directory.clone())
    } else {
        None
    };

    // Choose launch strategy:
    // 1) Non-terminal app with real .desktop file + `gio`: `gio launch <path>`
    //    (natively handles Flatpak `@@u %U @@`, quotes, Path=, DBusActivatable=true, TryExec)
    // 2) Non-terminal fallback: `gtk-launch <desktop_id>`
    // 3) Terminal=true or fallback: parsed Exec= (with @@u/@@ stripped) wrapped in terminal if needed
    let mut use_cwd = true;
    let (method, argv): (&str, Vec<String>) = if !app.terminal
        && !app.desktop_path.is_empty()
        && Path::new(&app.desktop_path).is_file()
        && find_in_path("gio").is_some()
    {
        use_cwd = false;
        (
            "gio-launch",
            vec!["gio".to_string(), "launch".to_string(), app.desktop_path.clone()],
        )
    } else if !app.terminal && find_in_path("gtk-launch").is_some() {
        use_cwd = false;
        (
            "gtk-launch",
            vec!["gtk-launch".to_string(), app.id.clone()],
        )
    } else {
        let mut parsed = parse_desktop_exec(&app.exec);
        if parsed.is_empty() {
            eprintln!("search-ctl launch: empty Exec for {}", app.id);
            return 1;
        }
        if app.terminal {
            match wrap_terminal(parsed) {
                Some(wrapped) => parsed = wrapped,
                None => {
                    eprintln!("search-ctl launch: no terminal emulator found for {}", app.id);
                    return 1;
                }
            }
        }
        ("exec", parsed)
    };

    // Explicitly scrub QuickShell-only env vars so launched apps inherit a clean environment
    let mut scrubbed_argv = vec![
        "env".to_string(),
        "-u".to_string(),
        "__EGL_VENDOR_LIBRARY_FILENAMES".to_string(),
        "-u".to_string(),
        "MALLOC_ARENA_MAX".to_string(),
        "-u".to_string(),
        "MALLOC_TRIM_THRESHOLD_".to_string(),
    ];
    scrubbed_argv.extend(argv.iter().cloned());

    if dry_run {
        let out = serde_json::json!({
            "desktopId": app.id,
            "desktopPath": app.desktop_path,
            "method": method,
            "argv": scrubbed_argv,
            "cwd": if use_cwd { &cwd } else { &None },
            "terminal": app.terminal,
        });
        println!("{out}");
        return 0;
    }

    // Update frecency immediately (no separate `search-ctl record` process needed)
    let _ = record_frecency_id(&app.id);

    // 1. Preferred on Hyprland: spawn directly inside Hyprland's clean session via direct UNIX socket
    if hypr_ipc::is_available() {
        let cmd_str = scrubbed_argv
            .iter()
            .map(|a| shell_quote(a))
            .collect::<Vec<_>>()
            .join(" ");
        let full_cmd = match (&cwd, use_cwd) {
            (Some(dir), true) => format!("cd {} && exec {}", shell_quote(dir), cmd_str),
            _ => cmd_str,
        };

        // 1a. Hyprland 0.57+ (Lua): direct socket `eval hl.exec_cmd("...")`
        let lua_eval = format!("hl.exec_cmd({})", lua_quote(&full_cmd));
        if let Ok(resp) = hypr_ipc::eval(&lua_eval) {
            if hypr_ipc::is_ok_response(&resp) {
                return 0;
            }
        }

        // 1b. Legacy Hyprland <= 0.56: direct socket `dispatch exec -- ...`
        if let Ok(resp) = hypr_ipc::dispatch("exec", &format!("-- {full_cmd}")) {
            if hypr_ipc::is_ok_response(&resp) {
                return 0;
            }
        }
    }

    // 2. Fallback: fully detached spawn via setsid + scrubbed env + /dev/null stdio
    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..])
        .env_remove("__EGL_VENDOR_LIBRARY_FILENAMES")
        .env_remove("MALLOC_ARENA_MAX")
        .env_remove("MALLOC_TRIM_THRESHOLD_")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    if use_cwd {
        if let Some(ref dir) = cwd {
            cmd.current_dir(dir);
        }
    }
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    match cmd.spawn() {
        Ok(_) => 0,
        Err(e) => {
            eprintln!("search-ctl launch: failed to spawn {}: {e}", app.id);
            1
        }
    }
}

fn from_clip_entry(e: clip_d::store::ClipEntry) -> ClipboardItem {
    let is_image = e.kind == "image";
    ClipboardItem {
        id: e.id,
        raw: e.preview.clone(),
        preview: e.preview.clone(),
        is_image,
        image_ext: e.ext,
        image_meta: if is_image { e.preview } else { String::new() },
        kind: e.kind,
        mime: e.mime,
        size_bytes: e.size_bytes,
        width: e.width,
        height: e.height,
        blob_path: e.blob_path,
        thumb_path: e.thumb_path,
        timestamp_ms: e.timestamp_ms,
        pinned: e.pinned,
    }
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

    let entries = clip_d::store::ClipStore::load_entries_readonly(
        &clip_d::store::default_store_dir(),
    );
    let mut all_items: Vec<ClipboardItem> = entries.into_iter().map(from_clip_entry).collect();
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

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct QueryItem {
    kind: String,
    id: String,
    title: String,
    subtitle: String,
    copy_value: String,
    icon: String,
    score: f64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct QueryOutput {
    query: String,
    mode: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    instant: Option<QueryItem>,
    items: Vec<QueryItem>,
}

/// In-process Raycast-grade query evaluation (0 fork/exec, <1ms) for `qsua daemon` RPC.
pub fn eval_query_json(query: &str, limit: usize) -> serde_json::Value {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        let out = QueryOutput {
            query: String::new(),
            mode: "empty".to_string(),
            instant: None,
            items: Vec::new(),
        };
        return serde_json::to_value(out).unwrap_or_else(|_| serde_json::json!({}));
    }

    if let Some(syms) = symbols::search_symbols(trimmed, limit) {
        let items: Vec<QueryItem> = syms
            .into_iter()
            .enumerate()
            .map(|(idx, s)| QueryItem {
                kind: "symbol".to_string(),
                id: format!("sym:{idx}:{}", s.name),
                title: format!("{}  {}", s.glyph, s.name),
                subtitle: s.tags.to_string(),
                copy_value: s.glyph.to_string(),
                icon: s.glyph.to_string(),
                score: s.score,
            })
            .collect();
        let out = QueryOutput {
            query: trimmed.to_string(),
            mode: "symbol".to_string(),
            instant: None,
            items,
        };
        return serde_json::to_value(out).unwrap_or_else(|_| serde_json::json!({}));
    }

    let mut instant: Option<QueryItem> = None;
    let mut mode = "mixed".to_string();
    let mut items: Vec<QueryItem> = Vec::new();

    if let Some(conv) = convert::eval_convert(trimmed) {
        mode = "convert".to_string();
        instant = Some(QueryItem {
            kind: "convert".to_string(),
            id: format!("convert:{trimmed}"),
            title: conv.title,
            subtitle: conv.subtitle,
            copy_value: conv.copy_value,
            icon: conv.icon.to_string(),
            score: 10000.0,
        });
    } else if let Some(c) = calc::eval_query(trimmed) {
        mode = "calc".to_string();
        let sub = match c.hex_hint {
            Some(ref h) => format!("{} = {} ({})", c.expression, c.formatted, h),
            None => format!("{} =", c.expression),
        };
        instant = Some(QueryItem {
            kind: "calc".to_string(),
            id: format!("calc:{}", c.expression),
            title: c.formatted.clone(),
            subtitle: sub,
            copy_value: c.formatted,
            icon: "󰇀".to_string(),
            score: 10000.0,
        });
    }

    if !trimmed.starts_with('=') && trimmed.chars().count() >= 2 {
        let notes = notes_search::search_notes_in_dir(
            &notes_search::default_notes_dir(),
            trimmed,
            limit.min(8),
        );
        for n in notes {
            items.push(QueryItem {
                kind: "note".to_string(),
                id: n.id,
                title: n.title,
                subtitle: n.snippet,
                copy_value: n.body,
                icon: if n.pinned { "󰐃" } else { "󰈙" }.to_string(),
                score: n.score,
            });
        }
    }

    let out = QueryOutput {
        query: trimmed.to_string(),
        mode,
        instant,
        items,
    };
    serde_json::to_value(out).unwrap_or_else(|_| serde_json::json!({}))
}

fn cmd_query(args: &[String]) -> i32 {
    let mut limit: usize = 30;
    let mut parts: Vec<String> = Vec::new();
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--limit" {
            i += 1;
            if i < args.len() {
                limit = args[i].parse().unwrap_or(30);
            }
        } else {
            parts.push(args[i].clone());
        }
        i += 1;
    }
    let val = eval_query_json(&parts.join(" "), limit);
    println!("{}", serde_json::to_string(&val).unwrap_or_else(|_| "{}".into()));
    0
}

fn cmd_files(args: &[String]) -> i32 {
    let mut limit: usize = 30;
    let mut max_cand: usize = 500;
    let mut budget_ms: u64 = 1200;
    let mut parts: Vec<String> = Vec::new();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--limit" => {
                i += 1;
                if i < args.len() {
                    limit = args[i].parse().unwrap_or(30);
                }
            }
            "--max-candidates" => {
                i += 1;
                if i < args.len() {
                    max_cand = args[i].parse().unwrap_or(500);
                }
            }
            "--budget-ms" => {
                i += 1;
                if i < args.len() {
                    budget_ms = args[i].parse().unwrap_or(1200);
                }
            }
            other => parts.push(other.to_string()),
        }
        i += 1;
    }
    let out = files::search_files(&parts.join(" "), None, max_cand, budget_ms, limit);
    println!("{}", serde_json::to_string(&out).unwrap_or_else(|_| "{}".into()));
    0
}

pub fn run(args: &[String]) -> i32 {
    if args.is_empty() {
        eprintln!("Usage:\n  search-ctl apps [--query <str>] [--limit <N>]\n  search-ctl query <text> [--limit <N>]\n  search-ctl files <query> [--limit <N>]\n  search-ctl reveal <path>\n  search-ctl open <path>\n  search-ctl launch [--dry-run] <desktop_id>\n  search-ctl record <desktop_id>\n  search-ctl clipboard list [--query <str>] [--limit <N>]");
        return 2;
    }
    match args[0].as_str() {
        "apps" => cmd_apps(&args[1..]),
        "query" => cmd_query(&args[1..]),
        "files" => cmd_files(&args[1..]),
        "reveal" => {
            let p = args.get(1).map(String::as_str).unwrap_or("");
            match files::reveal_file(p) {
                Ok(()) => 0,
                Err(e) => {
                    eprintln!("search-ctl reveal: {e}");
                    1
                }
            }
        }
        "open" => {
            let p = args.get(1).map(String::as_str).unwrap_or("");
            match files::open_file(p) {
                Ok(()) => 0,
                Err(e) => {
                    eprintln!("search-ctl open: {e}");
                    1
                }
            }
        }
        "launch" => cmd_launch(&args[1..]),
        "record" => cmd_record(&args[1..]),
        "clipboard" => cmd_clipboard(&args[1..]),
        "-h" | "--help" => {
            println!("search-ctl — native app indexer, launcher, calc/convert/notes/symbols & clipboard helper for QuickShellUA");
            println!("  search-ctl apps [--query <str>] [--limit <N>]");
            println!("  search-ctl query <text> [--limit <N>]");
            println!("  search-ctl launch [--dry-run] <desktop_id>");
            println!("  search-ctl record <desktop_id>");
            println!("  search-ctl clipboard list [--query <str>] [--limit <N>]");
            0
        }
        other => {
            eprintln!("Unknown subcommand: {other}");
            2
        }
    }
}
