use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashSet, VecDeque};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const NEGATIVE_CACHE_TTL_SECS: u64 = 6 * 60 * 60;
const POSITIVE_CACHE_TTL_SECS: u64 = 7 * 24 * 60 * 60;
const HTTP_TIMEOUT_SECS: u64 = 4;
const CASCADE_BUDGET_SECS: u64 = 10;
const MAX_CANDIDATES: usize = 6;
pub const MIN_ACCEPT_SCORE: u8 = 58;
pub const MIN_CANDIDATE_SCORE: u8 = 36;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricLine {
    pub time_ms: u64,
    pub text: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsCandidate {
    pub id: String,
    pub title: String,
    pub artist: String,
    #[serde(default)]
    pub album: String,
    pub duration: f64,
    pub synced: bool,
    pub source: String,
    pub score: u8,
    #[serde(default)]
    pub lines: Vec<LyricLine>,
    #[serde(default)]
    pub plain: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsResult {
    pub key: String,
    pub found: bool,
    pub synced: bool,
    pub source: String,
    #[serde(default)]
    pub matched_title: String,
    #[serde(default)]
    pub matched_artist: String,
    #[serde(default)]
    pub score: u8,
    pub lines: Vec<LyricLine>,
    pub plain: String,
    pub fetched_at: u64,
    #[serde(default)]
    pub cached: bool,
    #[serde(default)]
    pub offset_ms: i64,
    #[serde(default)]
    pub manual_binding: bool,
    #[serde(default)]
    pub candidates: Vec<LyricsCandidate>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TrackBinding {
    pub track_key: String,
    #[serde(default)]
    pub offset_ms: i64,
    #[serde(default)]
    pub chosen: Option<LyricsCandidate>,
    pub updated_at: u64,
}

#[derive(Debug, Clone, Default)]
pub struct LyricsQuery {
    pub key: String,
    pub player: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_sec: f64,
    pub url: String,
    pub force: bool,
}

#[derive(Debug, Clone)]
pub struct ParsedMeta {
    pub primary_artist: String,
    pub primary_title: String,
    /// Ordered `(artist, title)` query pairs to try against providers.
    pub query_pairs: Vec<(String, String)>,
    /// All acceptable cleaned title variants for scoring.
    pub title_variants: Vec<String>,
    /// All acceptable cleaned artist variants for scoring.
    pub artist_variants: Vec<String>,
    pub uploader_suspect: bool,
    pub tempo_shifted: bool,
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// Resolves strictly to `Paths.cacheDir + "/lyrics"` (`$QSUA_CACHE_DIR/lyrics` or
/// `$XDG_CACHE_HOME/quickshellua/lyrics`), never touching `shellDir`.
pub fn default_cache_dir() -> PathBuf {
    if let Some(ov) = env::var("QSUA_CACHE_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
    {
        return PathBuf::from(ov.trim().trim_end_matches('/')).join("lyrics");
    }
    let base = env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())).join(".cache")
        });
    base.join("quickshellua").join("lyrics")
}

fn fnv1a64(s: &str) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for b in s.as_bytes() {
        h ^= *b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

fn percent_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 2);
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else if b == b' ' {
            out.push_str("%20");
        } else {
            out.push_str(&format!("%{:02X}", b));
        }
    }
    out
}

fn http_agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(HTTP_TIMEOUT_SECS))
        .timeout_read(Duration::from_secs(HTTP_TIMEOUT_SECS))
        .timeout_write(Duration::from_secs(HTTP_TIMEOUT_SECS))
        .user_agent("QuickShellUA-media-d/3.0 (https://github.com/un11on/QuickShellUA)")
        .build()
}

fn atomic_write_json<T: Serialize>(path: &Path, val: &T) -> bool {
    if let Some(parent) = path.parent() {
        if fs::create_dir_all(parent).is_err() {
            return false;
        }
    }
    let Ok(json) = serde_json::to_string(val) else {
        return false;
    };
    let tmp = path.with_extension(format!("tmp.{}", std::process::id()));
    if fs::write(&tmp, json).is_ok() {
        fs::rename(&tmp, path).is_ok()
    } else {
        false
    }
}

// ============================================================================
// Metadata cleaning, SoundCloud/YouTube reupload parsing & transliteration
// ============================================================================

pub fn has_cyrillic(s: &str) -> bool {
    s.chars().any(|c| ('\u{0400}'..='\u{04FF}').contains(&c))
}

pub fn has_latin(s: &str) -> bool {
    s.chars().any(|c| c.is_ascii_alphabetic())
}

fn is_emoji_or_symbol(c: char) -> bool {
    let u = c as u32;
    (0x1F000..=0x1FAFF).contains(&u)
        || (0x2600..=0x27BF).contains(&u)
        || (0xFE00..=0xFE0F).contains(&u)
        || matches!(c, '★' | '☆' | '♪' | '♫' | '♬' | '✦' | '✧' | '•' | '●' | '◆')
}

fn strip_urls_and_emojis(input: &str) -> String {
    let mut tokens = Vec::new();
    for raw_tok in input.split_whitespace() {
        let lo = raw_tok.to_lowercase();
        if lo.starts_with("http://")
            || lo.starts_with("https://")
            || lo.starts_with("www.")
            || lo.contains("soundcloud.com")
            || lo.contains("youtube.com")
            || lo.contains("youtu.be")
            || lo.contains("spotify.com")
        {
            continue;
        }
        let cleaned: String = raw_tok
            .chars()
            .filter(|&c| !is_emoji_or_symbol(c))
            .collect();
        if !cleaned.trim().is_empty() {
            tokens.push(cleaned);
        }
    }
    tokens.join(" ")
}

pub fn detect_tempo_edit(raw: &str) -> bool {
    let lo = raw.to_lowercase();
    lo.contains("slowed")
        || lo.contains("sped up")
        || lo.contains("speed up")
        || lo.contains("nightcore")
        || lo.contains("daycore")
}

fn is_bracket_noise(inner_lower: &str) -> bool {
    const NOISE_WORDS: &[&str] = &[
        "official",
        "video",
        "audio",
        "lyric",
        "lyrics",
        "remaster",
        "remastered",
        "radio edit",
        "explicit",
        "clean",
        "hd",
        "hq",
        "4k",
        "1080p",
        "mv",
        "visualizer",
        "visualiser",
        "feat.",
        "feat ",
        "ft.",
        "ft ",
        "with ",
        "prod.",
        "prod ",
        "prod by",
        "produced",
        "beat by",
        "slowed",
        "reverb",
        "sped up",
        "speed up",
        "nightcore",
        "daycore",
        "bass boosted",
        "boosted",
        "remix",
        "bootleg",
        "flip",
        "vip",
        "bonus",
        "live",
        "acoustic",
        "version",
        "edit",
        "mix",
        "ost",
        "soundtrack",
        "reupload",
        "archive",
        "free dl",
        "download",
        "premiere",
        "клип",
        "премьера",
        "текст",
        "субтитры",
        "перезалив",
        "архив",
        "リマスター",
        "デジタル",
        "ベスト",
    ];
    let trimmed = inner_lower.trim();
    if trimmed == "hd" || trimmed == "hq" || trimmed == "mv" || trimmed == "4k" || trimmed == "ost" {
        return true;
    }
    NOISE_WORDS.iter().any(|w| trimmed.contains(w))
}

fn strip_noise_brackets_pair(input: &str, open: char, close: char) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(start) = rest.find(open) {
        out.push_str(&rest[..start]);
        let after_open = &rest[start + open.len_utf8()..];
        if let Some(rel_end) = after_open.find(close) {
            let inner = &after_open[..rel_end];
            if is_bracket_noise(&inner.to_lowercase()) {
                out.push(' ');
            } else {
                out.push(open);
                out.push_str(inner);
                out.push(close);
            }
            rest = &after_open[rel_end + close.len_utf8()..];
        } else {
            out.push_str(&rest[start..]);
            rest = "";
            break;
        }
    }
    out.push_str(rest);
    out
}

/// Clean noisy track/artist metadata without losing the core title.
pub fn clean_meta(raw: &str) -> String {
    let mut s = strip_urls_and_emojis(raw.trim());
    if s.is_empty() {
        return s;
    }
    for suffix in [" - Topic", "- Topic"] {
        if let Some(stripped) = s.strip_suffix(suffix) {
            s = stripped.trim().to_string();
        }
    }
    for (open, close) in [('(', ')'), ('[', ']'), ('{', '}'), ('<', '>'), ('【', '】')] {
        s = strip_noise_brackets_pair(&s, open, close);
    }

    // Strip unbracketed trailing feat./prod. markers (case-insensitive via char boundary scan)
    for marker in [
        " feat. ",
        " feat ",
        " ft. ",
        " ft ",
        " prod. ",
        " prod by ",
        " produced by ",
    ] {
        let lower = s.to_lowercase();
        if let Some(byte_pos) = lower.find(marker) {
            // Verify char boundary in original string (ASCII marker length matches when preceding prefix has same byte length; compute via char count)
            let char_idx = lower[..byte_pos].chars().count();
            if let Some((orig_byte, _)) = s.char_indices().nth(char_idx) {
                s.truncate(orig_byte);
            }
        }
    }

    // Strip trailing "- official video", "- slowed + reverb", "- remastered", etc.
    for sep in [" - ", " — ", " – "] {
        if let Some((left, right)) = s.rsplit_once(sep) {
            if !left.trim().is_empty() && is_bracket_noise(&right.to_lowercase()) {
                s = left.to_string();
            }
        }
    }

    let collapsed = s.split_whitespace().collect::<Vec<_>>().join(" ");
    collapsed
        .trim_matches(|c: char| matches!(c, '-' | '–' | '—' | '|' | ':' | '/'))
        .trim()
        .to_string()
}

fn is_browser_or_soundcloud_player(player: &str) -> bool {
    let pl = player.trim().to_lowercase();
    if pl.is_empty() {
        return false;
    }
    const PLAYER_HINTS: &[&str] = &[
        "firefox",
        "chrome",
        "chromium",
        "brave",
        "vivaldi",
        "librewolf",
        "waterfox",
        "zen",
        "edge",
        "opera",
        "browser",
        "soundcloud",
        "youtube",
        "yandex",
        "music.163",
        "netease",
    ];
    PLAYER_HINTS.iter().any(|h| pl.contains(h))
}

pub fn is_suspect_uploader(artist: &str, player: &str) -> bool {
    if is_browser_or_soundcloud_player(player) {
        return true;
    }
    is_suspect_channel_name(artist)
}

fn is_suspect_channel_name(artist: &str) -> bool {
    let a = artist.trim();
    if a.is_empty() {
        return true;
    }
    let lo = a.to_lowercase();
    if lo.starts_with('@') || lo.contains('_') {
        return true;
    }
    // Single-token handle with trailing digits (e.g. "reuploader99", "archive2024")
    if !lo.contains(' ')
        && lo.chars().count() >= 5
        && lo.chars().last().map(|c| c.is_ascii_digit()).unwrap_or(false)
        && lo.chars().filter(|c| c.is_ascii_digit()).count() >= 2
    {
        return true;
    }
    const CHANNEL_HINTS: &[&str] = &[
        "- topic",
        "vevo",
        "official",
        "reupload",
        "archive",
        "records",
        "music channel",
        "channel",
        "uploads",
        "soundcloud",
        "youtube",
        "subtitles",
        "lyrics",
        "перезалив",
        "архив",
    ];
    CHANNEL_HINTS.iter().any(|h| lo.contains(h))
}

fn split_artist_title_from_heading(raw_title: &str) -> Option<(String, String)> {
    for sep in [" - ", " — ", " – ", " | ", " // ", " ~ "] {
        if let Some((left, right)) = raw_title.split_once(sep) {
            let cl = clean_meta(left);
            let cr = clean_meta(right);
            if !cl.is_empty() && !cr.is_empty() && !is_bracket_noise(&cr.to_lowercase()) {
                return Some((cl, cr));
            }
        }
    }
    None
}

/// Known stage-name romanization pairs where standard English spelling differs from literal translit.
const ARTIST_STAGE_ALIASES: &[(&str, &str)] = &[
    ("husky", "хаски"),
    ("khaski", "хаски"),
    ("haski", "хаски"),
    ("scriptonite", "скриптонит"),
    ("skriptonit", "скриптонит"),
    ("pharaoh", "фараон"),
    ("oxxxymiron", "оксимирон"),
    ("noize mc", "нойз мс"),
    ("max korzh", "макс корж"),
    ("maks korzh", "макс корж"),
    ("okean elzy", "океан ельзи"),
    ("boombox", "бумбокс"),
    ("bumboks", "бумбокс"),
    ("skryabin", "скрябін"),
    ("kino", "кино"),
    ("zemfira", "земфира"),
    ("splean", "сплин"),
    ("splin", "сплин"),
    ("molchat doma", "молчат дома"),
    ("lsp", "лсп"),
    ("miyagi", "мияги"),
    ("krovostok", "кровосток"),
    ("poshlaya molly", "пошлая молли"),
    ("valentin strykalo", "валентин стрыкало"),
    ("nervy", "нервы"),
    ("monatik", "монатик"),
    ("dorofeeva", "дорофеєва"),
    ("alyona alyona", "альона альона"),
    ("kalush", "калуш"),
    ("sadsvit", "садсвіт"),
];

pub fn lookup_artist_aliases(name: &str) -> Vec<String> {
    let lo = name.trim().to_lowercase();
    let mut out = Vec::new();
    for &(lat, cyr) in ARTIST_STAGE_ALIASES {
        if lo == lat {
            out.push(cyr.to_string());
        } else if lo == cyr {
            out.push(lat.to_string());
        }
    }
    out
}

pub fn cyrillic_to_latin(input: &str) -> String {
    let mut out = String::with_capacity(input.len() * 2);
    for c in input.chars() {
        let lo = c.to_lowercase().next().unwrap_or(c);
        let mapped = match lo {
            'а' => "a",
            'б' => "b",
            'в' => "v",
            'г' | 'ґ' => "g",
            'д' => "d",
            'е' => "e",
            'ё' => "yo",
            'є' => "ye",
            'ж' => "zh",
            'з' => "z",
            'и' => "i",
            'і' => "i",
            'ї' => "yi",
            'й' => "y",
            'к' => "k",
            'л' => "l",
            'м' => "m",
            'н' => "n",
            'о' => "o",
            'п' => "p",
            'р' => "r",
            'с' => "s",
            'т' => "t",
            'у' => "u",
            'ф' => "f",
            'х' => "kh",
            'ц' => "ts",
            'ч' => "ch",
            'ш' => "sh",
            'щ' => "shch",
            'ъ' | 'ь' => "",
            'ы' => "y",
            'э' => "e",
            'ю' => "yu",
            'я' => "ya",
            _ => {
                out.push(lo);
                continue;
            }
        };
        out.push_str(mapped);
    }
    out
}

pub fn latin_to_cyrillic(input: &str) -> String {
    let s = input.to_lowercase();
    let bytes = s.as_bytes();
    let mut out = String::with_capacity(s.len() * 2);
    let mut i = 0;
    while i < bytes.len() {
        let rem = &s[i..];
        if rem.starts_with("shch") {
            out.push('щ');
            i += 4;
            continue;
        }
        if rem.starts_with("sch") {
            out.push('щ');
            i += 3;
            continue;
        }
        let two = if rem.len() >= 2 { &rem[..2] } else { "" };
        let matched_two = match two {
            "kh" => Some('х'),
            "zh" => Some('ж'),
            "ts" => Some('ц'),
            "ch" => Some('ч'),
            "sh" => Some('ш'),
            "ya" | "ia" => Some('я'),
            "yu" | "iu" => Some('ю'),
            "yo" | "io" => Some('ё'),
            "ye" => Some('е'),
            "yi" => Some('ї'),
            "ck" => Some('к'),
            _ => None,
        };
        if let Some(ch) = matched_two {
            out.push(ch);
            i += 2;
            continue;
        }
        let ch = s[i..].chars().next().unwrap_or(' ');
        let mapped = match ch {
            'a' => 'а',
            'b' => 'б',
            'v' | 'w' => 'в',
            'g' => 'г',
            'd' => 'д',
            'e' => 'е',
            'z' => 'з',
            'i' => 'и',
            'j' => 'й',
            'k' | 'c' | 'q' => 'к',
            'l' => 'л',
            'm' => 'м',
            'n' => 'н',
            'o' => 'о',
            'p' => 'п',
            'r' => 'р',
            's' => 'с',
            't' => 'т',
            'u' => 'у',
            'f' => 'ф',
            'h' => 'х',
            'x' => 'х',
            'y' => 'и',
            other => other,
        };
        out.push(mapped);
        i += ch.len_utf8();
    }
    out
}

/// Canonical cross-script phonetic fold used for fuzzy matching Cyrillic <-> Latin.
pub fn phonetic_fold(input: &str) -> String {
    let trimmed = input.trim().to_lowercase();
    if trimmed.is_empty() {
        return String::new();
    }
    // Map known artist stage aliases to a shared Cyrillic form before folding
    let canonical = ARTIST_STAGE_ALIASES
        .iter()
        .find_map(|&(lat, cyr)| if trimmed == lat { Some(cyr) } else { None })
        .unwrap_or(trimmed.as_str());

    let lat = cyrillic_to_latin(canonical);
    // Normalize common phonetic digraph equivalences (`kh`->`h`, `shch`->`sh`, `y`->`i`, `ck`->`k`, `w`->`v`)
    let norm = lat
        .replace("shch", "sh")
        .replace("sch", "sh")
        .replace("kh", "h")
        .replace("ck", "k")
        .replace("ph", "f");
    let mut out = String::with_capacity(norm.len());
    for c in norm.chars() {
        if c.is_alphanumeric() {
            let mapped = match c {
                'y' => 'i',
                'w' => 'v',
                'q' => 'k',
                other => other,
            };
            out.push(mapped);
        } else if c.is_whitespace() && !out.ends_with(' ') && !out.is_empty() {
            out.push(' ');
        }
    }
    out.trim().to_string()
}

fn push_unique(vec: &mut Vec<String>, s: String) {
    let t = s.trim();
    if t.is_empty() {
        return;
    }
    if !vec.iter().any(|x| x.eq_ignore_ascii_case(t) || x.to_lowercase() == t.to_lowercase()) {
        vec.push(t.to_string());
    }
}

fn push_unique_pair(vec: &mut Vec<(String, String)>, a: &str, t: &str) {
    let a = a.trim();
    let t = t.trim();
    if t.is_empty() {
        return;
    }
    let al = a.to_lowercase();
    let tl = t.to_lowercase();
    if !vec
        .iter()
        .any(|(ea, et)| ea.to_lowercase() == al && et.to_lowercase() == tl)
    {
        vec.push((a.to_string(), t.to_string()));
    }
}

/// Smart metadata parser handling SoundCloud/YouTube reuploads, bracket noise, and transliteration.
pub fn parse_track_queries(raw_artist: &str, raw_title: &str, player: &str) -> ParsedMeta {
    let tempo_shifted = detect_tempo_edit(raw_title) || detect_tempo_edit(raw_artist);
    let split = split_artist_title_from_heading(raw_title);
    let artist_is_handle = is_suspect_channel_name(raw_artist);
    let player_is_uploader = is_browser_or_soundcloud_player(player);
    // A browser/SoundCloud player only implies a reupload heading when the title
    // actually has an `Artist - Title` split; a normal single-title track keeps
    // its real MPRIS artist.
    let uploader_suspect = artist_is_handle || (player_is_uploader && split.is_some());

    let clean_raw_artist = clean_meta(raw_artist);
    let clean_raw_title = clean_meta(raw_title);

    let mut query_pairs: Vec<(String, String)> = Vec::new();
    let mut title_variants: Vec<String> = Vec::new();
    let mut artist_variants: Vec<String> = Vec::new();

    let (primary_artist, primary_title) = match (&split, uploader_suspect) {
        (Some((pa, pt)), true) => {
            // Parsed heading wins first, then stage-name aliases (e.g. Хаски -> husky),
            // then swapped orientation (handles "Title - Artist" SoundCloud uploads),
            // then raw metadata fallbacks.
            push_unique_pair(&mut query_pairs, pa, pt);
            for alias in lookup_artist_aliases(pa).into_iter().take(1) {
                push_unique_pair(&mut query_pairs, &alias, pt);
            }
            push_unique_pair(&mut query_pairs, pt, pa);
            if !clean_raw_artist.is_empty() && !artist_is_handle {
                push_unique_pair(&mut query_pairs, &clean_raw_artist, pt);
                push_unique_pair(&mut query_pairs, &clean_raw_artist, &clean_raw_title);
            }
            push_unique_pair(&mut query_pairs, pa, &clean_raw_title);
            if !clean_raw_artist.is_empty() && artist_is_handle {
                push_unique_pair(&mut query_pairs, &clean_raw_artist, pt);
            }
            push_unique(&mut artist_variants, pa.clone());
            for alias in lookup_artist_aliases(pa) {
                push_unique(&mut artist_variants, alias);
            }
            push_unique(&mut title_variants, pt.clone());
            push_unique(&mut artist_variants, pt.clone());
            push_unique(&mut title_variants, pa.clone());
            if !artist_is_handle {
                push_unique(&mut artist_variants, clean_raw_artist.clone());
            }
            push_unique(&mut title_variants, clean_raw_title.clone());
            (pa.clone(), pt.clone())
        }
        (Some((pa, pt)), false) => {
            push_unique_pair(&mut query_pairs, &clean_raw_artist, &clean_raw_title);
            push_unique_pair(&mut query_pairs, pa, pt);
            // Always add the reversed SoundCloud-style pair as a lower-priority
            // candidate, even when MPRIS metadata looked legitimate.
            push_unique_pair(&mut query_pairs, pt, pa);
            push_unique_pair(&mut query_pairs, &clean_raw_artist, pt);
            push_unique(&mut artist_variants, clean_raw_artist.clone());
            push_unique(&mut artist_variants, pa.clone());
            push_unique(&mut title_variants, clean_raw_title.clone());
            push_unique(&mut title_variants, pt.clone());
            (clean_raw_artist.clone(), pt.clone())
        }
        (None, true) => {
            // Empty or uploader/channel handle as artist: search the clean title
            // freely first, then keep the raw artist pair as a fallback.
            push_unique_pair(&mut query_pairs, "", &clean_raw_title);
            if !clean_raw_artist.is_empty() {
                push_unique_pair(&mut query_pairs, &clean_raw_artist, &clean_raw_title);
            }
            if !artist_is_handle && !clean_raw_artist.is_empty() {
                push_unique(&mut artist_variants, clean_raw_artist.clone());
            }
            push_unique(&mut title_variants, clean_raw_title.clone());
            (clean_raw_artist.clone(), clean_raw_title.clone())
        }
        (None, false) => {
            push_unique_pair(&mut query_pairs, &clean_raw_artist, &clean_raw_title);
            if !clean_raw_artist.is_empty() {
                push_unique(&mut artist_variants, clean_raw_artist.clone());
            }
            push_unique(&mut title_variants, clean_raw_title.clone());
            (clean_raw_artist.clone(), clean_raw_title.clone())
        }
    };

    // Expand artist aliases & cross-script transliterations (e.g. Husky <-> Хаски, Мультики <-> Multiki)
    let base_artists = artist_variants.clone();
    for a in &base_artists {
        for alias in lookup_artist_aliases(a) {
            push_unique(&mut artist_variants, alias);
        }
        if has_latin(a) && !has_cyrillic(a) {
            push_unique(&mut artist_variants, latin_to_cyrillic(a));
        } else if has_cyrillic(a) {
            push_unique(&mut artist_variants, cyrillic_to_latin(a));
        }
    }

    let base_titles = title_variants.clone();
    for t in &base_titles {
        if has_cyrillic(t) {
            push_unique(&mut title_variants, cyrillic_to_latin(t));
        } else if has_latin(t) {
            push_unique(&mut title_variants, latin_to_cyrillic(t));
        }
    }

    // Add cross-script query pairs when artist & title scripts differ or aliases exist
    for a in artist_variants.iter().take(6) {
        push_unique_pair(&mut query_pairs, a, &primary_title);
    }
    for t in title_variants.iter().take(3) {
        if t != &primary_title {
            push_unique_pair(&mut query_pairs, &primary_artist, t);
        }
    }
    if has_cyrillic(&primary_title) && has_latin(&primary_artist) {
        push_unique_pair(
            &mut query_pairs,
            &primary_artist,
            &cyrillic_to_latin(&primary_title),
        );
    }

    ParsedMeta {
        primary_artist,
        primary_title,
        query_pairs,
        title_variants,
        artist_variants,
        uploader_suspect,
        tempo_shifted,
    }
}

/// Backwards-compatible helper returning `(primary_artist, primary_title)`.
pub fn normalize_metadata(raw_artist: &str, raw_title: &str) -> (String, String) {
    let pm = parse_track_queries(raw_artist, raw_title, "");
    (pm.primary_artist, pm.primary_title)
}

// ============================================================================
// String similarity & strict 4-factor candidate scoring (0..=100)
// ============================================================================

fn normalize_cmp(s: &str) -> String {
    let cleaned = clean_meta(s).to_lowercase();
    let mut out = String::with_capacity(cleaned.len());
    for c in cleaned.chars() {
        if c.is_alphanumeric() {
            out.push(if c == 'ё' { 'е' } else { c });
        } else if c.is_whitespace() && !out.ends_with(' ') && !out.is_empty() {
            out.push(' ');
        }
    }
    out.trim().to_string()
}

fn levenshtein_sim(a: &str, b: &str) -> f64 {
    if a == b {
        return if a.is_empty() { 0.0 } else { 1.0 };
    }
    let ac: Vec<char> = a.chars().collect();
    let bc: Vec<char> = b.chars().collect();
    if ac.is_empty() || bc.is_empty() {
        return 0.0;
    }
    let mut prev: Vec<usize> = (0..=bc.len()).collect();
    let mut curr = vec![0usize; bc.len() + 1];
    for (i, &ca) in ac.iter().enumerate() {
        curr[0] = i + 1;
        for (j, &cb) in bc.iter().enumerate() {
            let cost = usize::from(ca != cb);
            curr[j + 1] = (prev[j + 1] + 1).min(curr[j] + 1).min(prev[j] + cost);
        }
        std::mem::swap(&mut prev, &mut curr);
    }
    let dist = prev[bc.len()];
    let max_len = ac.len().max(bc.len());
    1.0 - (dist as f64 / max_len as f64)
}

fn token_jaccard(a: &str, b: &str) -> f64 {
    let ta: HashSet<&str> = a.split_whitespace().filter(|t| !t.is_empty()).collect();
    let tb: HashSet<&str> = b.split_whitespace().filter(|t| !t.is_empty()).collect();
    if ta.is_empty() || tb.is_empty() {
        return 0.0;
    }
    let inter = ta.intersection(&tb).count();
    let union = ta.union(&tb).count();
    inter as f64 / union as f64
}

pub fn text_similarity(a: &str, b: &str) -> f64 {
    let na = normalize_cmp(a);
    let nb = normalize_cmp(b);
    if na.is_empty() || nb.is_empty() {
        return 0.0;
    }
    if na == nb {
        return 1.0;
    }
    let direct_lev = levenshtein_sim(&na, &nb);
    let direct_jac = token_jaccard(&na, &nb);
    let direct = direct_lev.max(direct_jac * 0.95);

    let pa = phonetic_fold(a);
    let pb = phonetic_fold(b);
    let phon = if !pa.is_empty() && !pb.is_empty() {
        if pa == pb {
            0.96
        } else {
            levenshtein_sim(&pa, &pb).max(token_jaccard(&pa, &pb) * 0.92) * 0.95
        }
    } else {
        0.0
    };

    // Substring containment when one title is a clean prefix/token of the other (e.g. multi-artist string "Хаски, Боевой" vs "Хаски")
    let contain = if na.split_whitespace().count() >= 1
        && (nb.split_whitespace().collect::<Vec<_>>().contains(&na.as_str())
            || na.split_whitespace().collect::<Vec<_>>().contains(&nb.as_str()))
        && na.chars().count().min(nb.chars().count()) >= 3
    {
        0.86
    } else {
        0.0
    };

    direct.max(phon).max(contain)
}

fn best_variant_similarity(candidate: &str, variants: &[String]) -> f64 {
    variants
        .iter()
        .map(|v| text_similarity(candidate, v))
        .fold(0.0_f64, f64::max)
}

/// Strict 4-factor candidate scorer (`0..=100`).
/// Returns `None` if the candidate fails hard title or artist safety gates!
pub fn score_candidate(
    meta: &ParsedMeta,
    target_duration_sec: f64,
    cand_artist: &str,
    cand_title: &str,
    cand_duration_sec: f64,
    is_synced: bool,
) -> Option<u8> {
    if cand_title.trim().is_empty() {
        return None;
    }

    // Factor 1: Title similarity (0..48 pts) — HARD GATE (< 0.48 rejected!)
    let title_sim = best_variant_similarity(cand_title, &meta.title_variants);
    if title_sim < 0.48 {
        return None;
    }
    let title_pts = title_sim * 48.0;

    // Factor 2: Artist similarity (0..27 pts)
    // Also split multi-artist strings ("Artist1, Artist2 & Artist3") so collaborations match cleanly
    let mut artist_sim = best_variant_similarity(cand_artist, &meta.artist_variants);
    for sub in cand_artist.split([',', '&', ';', '/']) {
        let s = sub.trim();
        if !s.is_empty() {
            artist_sim = artist_sim.max(best_variant_similarity(s, &meta.artist_variants));
        }
    }

    let dur_known = target_duration_sec > 1.0 && cand_duration_sec > 1.0;
    let dur_diff = if dur_known {
        (cand_duration_sec - target_duration_sec).abs()
    } else {
        0.0
    };

    let artist_pts = if meta.artist_variants.is_empty() {
        16.0
    } else if meta.uploader_suspect {
        // When raw artist was an uploader handle, reward matching `parsed_artist` from title
        if artist_sim >= 0.45 {
            artist_sim * 27.0
        } else {
            12.0
        }
    } else if artist_sim < 0.35 {
        // Strict anti-wrong-artist gate: known artist metadata must actually match.
        // (Even an identical title+duration cannot attach another artist's song.)
        return None;
    } else {
        artist_sim * 27.0
    };

    // Factor 3: Duration delta (-22 .. +15 pts, ideal <= 1s gets the full bonus)
    let dur_pts = if !dur_known {
        3.0
    } else if dur_diff <= 1.0 {
        15.0
    } else if dur_diff <= 3.0 {
        13.0
    } else if dur_diff <= 8.0 {
        8.0
    } else if dur_diff <= 20.0 {
        0.0
    } else if meta.tempo_shifted {
        // Slowed + reverb / sped up edits differ in duration by ~15-30%
        -6.0
    } else {
        -22.0
    };

    // Factor 4: Synced `.lrc` bonus (+10 pts)
    let sync_pts = if is_synced { 10.0 } else { 0.0 };

    let raw = (title_pts + artist_pts + dur_pts + sync_pts).round();
    if raw < 1.0 {
        None
    } else {
        Some(raw.clamp(1.0, 100.0) as u8)
    }
}

// ============================================================================
// LRC Parser
// ============================================================================

pub fn parse_lrc(raw: &str) -> Vec<LyricLine> {
    let mut out = Vec::new();
    for raw_line in raw.lines() {
        let mut s = raw_line.trim();
        if s.is_empty() {
            continue;
        }
        let mut timestamps = Vec::new();
        while s.starts_with('[') {
            let Some(close) = s.find(']') else { break };
            let tag = &s[1..close];
            if let Some(ms) = parse_lrc_tag(tag) {
                timestamps.push(ms);
                s = s[close + 1..].trim_start();
            } else {
                if timestamps.is_empty() {
                    s = "";
                }
                break;
            }
        }
        if timestamps.is_empty() {
            continue;
        }
        let text = strip_inline_word_tags(s).trim().to_string();
        for ts in timestamps {
            out.push(LyricLine {
                time_ms: ts,
                text: text.clone(),
            });
        }
    }
    out.sort_by_key(|l| l.time_ms);
    out
}

fn parse_lrc_tag(tag: &str) -> Option<u64> {
    let (m_str, rest) = tag.split_once(':')?;
    let mins: u64 = m_str.trim().parse().ok()?;
    let (s_str, frac_str) = if let Some((s, f)) = rest.split_once('.') {
        (s, f)
    } else if let Some((s, f)) = rest.split_once(':') {
        (s, f)
    } else {
        (rest, "")
    };
    let secs: u64 = s_str.trim().parse().ok()?;
    let ms: u64 = match frac_str.len() {
        0 => 0,
        1 => frac_str.parse::<u64>().ok()? * 100,
        2 => frac_str.parse::<u64>().ok()? * 10,
        _ => frac_str[..3].parse::<u64>().ok()?,
    };
    Some(mins * 60_000 + secs * 1_000 + ms)
}

fn strip_inline_word_tags(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '<' {
            let mut buf = String::new();
            let mut closed = false;
            for nc in chars.by_ref() {
                if nc == '>' {
                    closed = true;
                    break;
                }
                buf.push(nc);
            }
            if closed && parse_lrc_tag(&buf).is_some() {
                continue;
            }
            out.push('<');
            out.push_str(&buf);
            if closed {
                out.push('>');
            }
        } else {
            out.push(c);
        }
    }
    out
}

fn plain_to_lines(plain: &str) -> Vec<LyricLine> {
    plain
        .lines()
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty())
        .map(|text| LyricLine { time_ms: 0, text })
        .collect()
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(hi), Some(lo)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((hi << 4) | lo);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

// ============================================================================
// Persistent Track Bindings (`offsetMs` & manual candidate override)
// ============================================================================

fn binding_file_path(base_cache_dir: &Path, track_key: &str) -> PathBuf {
    let norm = track_key.trim().to_lowercase();
    base_cache_dir
        .join("bindings")
        .join(format!("{:016x}.json", fnv1a64(&norm)))
}

fn track_cache_file_path(base_cache_dir: &Path, cache_key: &str) -> PathBuf {
    base_cache_dir
        .join("tracks")
        .join(format!("{:016x}.json", fnv1a64(cache_key)))
}

fn lyrics_cache_key(meta: &ParsedMeta, duration_sec: f64) -> String {
    format!(
        "v3|{}|{}|{:.0}",
        meta.primary_artist.to_lowercase(),
        meta.primary_title.to_lowercase(),
        if duration_sec > 1.0 {
            duration_sec.round()
        } else {
            0.0
        }
    )
}

fn load_cached_candidates(
    base_cache_dir: &Path,
    meta: &ParsedMeta,
    duration_sec: f64,
) -> Vec<LyricsCandidate> {
    let cache_path = track_cache_file_path(base_cache_dir, &lyrics_cache_key(meta, duration_sec));
    fs::read_to_string(cache_path)
        .ok()
        .and_then(|s| serde_json::from_str::<LyricsResult>(&s).ok())
        .map(|r| r.candidates)
        .unwrap_or_default()
}

pub fn load_track_binding_in(base_cache_dir: &Path, track_key: &str) -> Option<TrackBinding> {
    if track_key.trim().is_empty() {
        return None;
    }
    let p = binding_file_path(base_cache_dir, track_key);
    let raw = fs::read_to_string(p).ok()?;
    serde_json::from_str::<TrackBinding>(&raw).ok()
}

pub fn save_track_offset_in(base_cache_dir: &Path, track_key: &str, offset_ms: i64) -> bool {
    if track_key.trim().is_empty() {
        return false;
    }
    let clamped = offset_ms.clamp(-60_000, 60_000);
    let mut binding = load_track_binding_in(base_cache_dir, track_key).unwrap_or(TrackBinding {
        track_key: track_key.to_string(),
        offset_ms: 0,
        chosen: None,
        updated_at: 0,
    });
    binding.offset_ms = clamped;
    binding.updated_at = now_secs();
    atomic_write_json(&binding_file_path(base_cache_dir, track_key), &binding)
}

pub fn save_track_choice_in(
    base_cache_dir: &Path,
    track_key: &str,
    mut cand: LyricsCandidate,
) -> Option<TrackBinding> {
    if track_key.trim().is_empty() {
        return None;
    }
    if cand.lines.is_empty() && !cand.plain.trim().is_empty() {
        let parsed = parse_lrc(&cand.plain);
        if !parsed.is_empty() {
            cand.synced = true;
            cand.lines = parsed;
        } else {
            cand.synced = false;
            cand.lines = plain_to_lines(&cand.plain);
        }
    }
    let mut binding = load_track_binding_in(base_cache_dir, track_key).unwrap_or(TrackBinding {
        track_key: track_key.to_string(),
        offset_ms: 0,
        chosen: None,
        updated_at: 0,
    });
    binding.chosen = Some(cand);
    binding.updated_at = now_secs();
    if atomic_write_json(&binding_file_path(base_cache_dir, track_key), &binding) {
        Some(binding)
    } else {
        None
    }
}

pub fn clear_track_choice_in(base_cache_dir: &Path, track_key: &str) -> bool {
    if track_key.trim().is_empty() {
        return false;
    }
    if let Some(mut binding) = load_track_binding_in(base_cache_dir, track_key) {
        binding.chosen = None;
        binding.updated_at = now_secs();
        atomic_write_json(&binding_file_path(base_cache_dir, track_key), &binding)
    } else {
        true
    }
}

// ============================================================================
// Providers Cascade (Local -> LRCLIB -> NetEase -> Lyrics.ovh -> Genius)
// ============================================================================

fn push_candidate(pool: &mut Vec<LyricsCandidate>, cand: LyricsCandidate) {
    if cand.lines.is_empty() && cand.plain.trim().is_empty() {
        return;
    }
    let dedup_key = (
        cand.artist.trim().to_lowercase(),
        cand.title.trim().to_lowercase(),
        cand.synced,
        cand.duration.round() as i64,
    );
    if let Some(existing) = pool.iter_mut().find(|c| {
        c.id == cand.id
            || (
                c.artist.trim().to_lowercase(),
                c.title.trim().to_lowercase(),
                c.synced,
                c.duration.round() as i64,
            ) == dedup_key
    }) {
        if cand.score > existing.score {
            *existing = cand;
        }
        return;
    }
    pool.push(cand);
}

fn try_local_sidecar(url: &str, title: &str, artist: &str) -> Option<LyricsCandidate> {
    let path_str = url.strip_prefix("file://")?;
    let decoded = percent_decode(path_str);
    let audio_path = Path::new(&decoded);
    let stem = audio_path.file_stem()?;
    let parent = audio_path.parent()?;

    let lrc_path = parent.join(format!("{}.lrc", stem.to_string_lossy()));
    if let Ok(raw) = fs::read_to_string(&lrc_path) {
        let lines = parse_lrc(&raw);
        if !lines.is_empty() {
            return Some(LyricsCandidate {
                id: format!("local:{}", lrc_path.display()),
                title: title.to_string(),
                artist: artist.to_string(),
                album: String::new(),
                duration: 0.0,
                synced: true,
                source: "local".to_string(),
                score: 100,
                lines,
                plain: raw,
            });
        }
    }

    let txt_path = parent.join(format!("{}.txt", stem.to_string_lossy()));
    if let Ok(raw) = fs::read_to_string(&txt_path) {
        let lines = plain_to_lines(&raw);
        if !lines.is_empty() {
            return Some(LyricsCandidate {
                id: format!("local:{}", txt_path.display()),
                title: title.to_string(),
                artist: artist.to_string(),
                album: String::new(),
                duration: 0.0,
                synced: false,
                source: "local".to_string(),
                score: 95,
                lines,
                plain: raw,
            });
        }
    }
    None
}

fn ingest_lrclib_item(
    pool: &mut Vec<LyricsCandidate>,
    item: &Value,
    meta: &ParsedMeta,
    target_dur: f64,
    manual_mode: bool,
) {
    let track_name = item
        .get("trackName")
        .or_else(|| item.get("name"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    let artist_name = item
        .get("artistName")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    let album_name = item
        .get("albumName")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    let dur = item.get("duration").and_then(|v| v.as_f64()).unwrap_or(0.0);
    let id_num = item.get("id").and_then(|v| v.as_u64()).unwrap_or_else(|| {
        fnv1a64(&format!("{artist_name}|{track_name}|{dur:.0}"))
    });

    let synced_raw = item
        .get("syncedLyrics")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    let plain_raw = item
        .get("plainLyrics")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();

    let synced_lines = if !synced_raw.is_empty() {
        parse_lrc(synced_raw)
    } else {
        Vec::new()
    };
    let is_synced = synced_lines.len() >= 2;
    let lines = if is_synced {
        synced_lines
    } else if !plain_raw.is_empty() {
        plain_to_lines(plain_raw)
    } else {
        return;
    };
    if lines.is_empty() {
        return;
    }

    let score = if manual_mode {
        score_candidate(meta, target_dur, artist_name, track_name, dur, is_synced)
            .unwrap_or(if is_synced { 55 } else { 45 })
    } else {
        let Some(sc) = score_candidate(meta, target_dur, artist_name, track_name, dur, is_synced)
        else {
            return;
        };
        if sc < MIN_CANDIDATE_SCORE {
            return;
        }
        sc
    };

    let plain_out = if !plain_raw.is_empty() {
        plain_raw.to_string()
    } else {
        lines
            .iter()
            .map(|l| l.text.as_str())
            .collect::<Vec<_>>()
            .join("\n")
    };

    push_candidate(
        pool,
        LyricsCandidate {
            id: format!("lrclib:{id_num}"),
            title: track_name.to_string(),
            artist: artist_name.to_string(),
            album: album_name.to_string(),
            duration: dur,
            synced: is_synced,
            source: "lrclib".to_string(),
            score,
            lines,
            plain: plain_out,
        },
    );
}

fn collect_lrclib(
    agent: &ureq::Agent,
    meta: &ParsedMeta,
    album: &str,
    duration_sec: f64,
    deadline: Instant,
    stale: &dyn Fn() -> bool,
    pool: &mut Vec<LyricsCandidate>,
) {
    // 1. Exact /api/get for primary pair
    if !meta.primary_artist.is_empty() && !meta.primary_title.is_empty() && Instant::now() < deadline && !stale() {
        let mut url = format!(
            "https://lrclib.net/api/get?artist_name={}&track_name={}",
            percent_encode(&meta.primary_artist),
            percent_encode(&meta.primary_title)
        );
        let clean_alb = clean_meta(album);
        if !clean_alb.is_empty() {
            url.push_str("&album_name=");
            url.push_str(&percent_encode(&clean_alb));
        }
        if duration_sec > 1.0 && !meta.tempo_shifted {
            url.push_str(&format!("&duration={}", duration_sec.round() as u64));
        }
        if let Ok(resp) = agent.get(&url).call() {
            if let Ok(val) = resp.into_json::<Value>() {
                ingest_lrclib_item(pool, &val, meta, duration_sec, false);
            }
        }
    }

    // 2. /api/search across prioritized query pairs (up to 3 distinct queries)
    let mut searched_queries: HashSet<String> = HashSet::new();
    for (art, ttl) in meta.query_pairs.iter().take(4) {
        if Instant::now() >= deadline || stale() {
            return;
        }
        let q = if !art.is_empty() {
            format!("{art} {ttl}")
        } else {
            ttl.clone()
        };
        let q_norm = q.trim().to_lowercase();
        if q_norm.is_empty() || !searched_queries.insert(q_norm) {
            continue;
        }
        let url = format!("https://lrclib.net/api/search?q={}", percent_encode(&q));
        if let Ok(resp) = agent.get(&url).call() {
            if let Ok(arr) = resp.into_json::<Vec<Value>>() {
                for item in arr.iter().take(15) {
                    ingest_lrclib_item(pool, item, meta, duration_sec, false);
                }
            }
        }
        if pool.iter().any(|c| c.synced && c.score >= 88) {
            return;
        }
        if searched_queries.len() >= 3 {
            break;
        }
    }

    // 3. Title-only rescue query when mixed script (e.g. "Husky" + "Мультики") or uploader suspect
    //    yielded no good match yet — still strictly gated by `score_candidate`!
    let has_good = pool.iter().any(|c| c.score >= MIN_ACCEPT_SCORE);
    if !has_good && !meta.primary_title.is_empty() && Instant::now() < deadline && !stale() {
        let q_norm = meta.primary_title.trim().to_lowercase();
        if searched_queries.insert(q_norm) {
            let url = format!(
                "https://lrclib.net/api/search?track_name={}",
                percent_encode(&meta.primary_title)
            );
            if let Ok(resp) = agent.get(&url).call() {
                if let Ok(arr) = resp.into_json::<Vec<Value>>() {
                    for item in arr.iter().take(15) {
                        ingest_lrclib_item(pool, item, meta, duration_sec, false);
                    }
                }
            }
        }
    }
}

#[derive(Debug, Clone)]
struct NeteaseSong {
    id: u64,
    title: String,
    artist: String,
    album: String,
    duration_sec: f64,
}

fn parse_netease_song(song: &Value) -> Option<NeteaseSong> {
    let id = song.get("id").and_then(|v| v.as_u64())?;
    let title = song
        .get("name")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    if title.is_empty() {
        return None;
    }
    let artists = song
        .get("artists")
        .or_else(|| song.get("ar"))
        .and_then(|a| a.as_array());
    let artist = artists
        .map(|arr| {
            arr.iter()
                .filter_map(|x| x.get("name").and_then(|n| n.as_str()))
                .collect::<Vec<_>>()
                .join(", ")
        })
        .unwrap_or_default();
    let album = song
        .get("album")
        .or_else(|| song.get("al"))
        .and_then(|a| a.get("name"))
        .and_then(|n| n.as_str())
        .unwrap_or("")
        .to_string();
    // `/api/search/get` reports `duration` in ms; `/api/cloudsearch/pc` uses `dt`.
    let dur_ms = song
        .get("duration")
        .or_else(|| song.get("dt"))
        .and_then(|d| d.as_f64())
        .unwrap_or(0.0);
    Some(NeteaseSong {
        id,
        title,
        artist,
        album,
        duration_sec: if dur_ms > 0.0 { dur_ms / 1000.0 } else { 0.0 },
    })
}

fn fetch_netease_songs(agent: &ureq::Agent, query: &str) -> Vec<NeteaseSong> {
    let endpoints = [
        format!(
            "https://music.163.com/api/search/get?s={}&type=1&limit=8",
            percent_encode(query)
        ),
        format!(
            "https://music.163.com/api/cloudsearch/pc?s={}&type=1&limit=8",
            percent_encode(query)
        ),
    ];
    for url in endpoints {
        let Ok(resp) = agent
            .get(&url)
            .set("Referer", "https://music.163.com/")
            .set("Origin", "https://music.163.com")
            .call()
        else {
            continue;
        };
        let Ok(val) = resp.into_json::<Value>() else {
            continue;
        };
        let Some(raw_songs) = val
            .get("result")
            .and_then(|r| r.get("songs"))
            .and_then(|s| s.as_array())
        else {
            // Some NetEase responses now encrypt `result` into a hex string; try next endpoint.
            continue;
        };
        let parsed: Vec<NeteaseSong> = raw_songs.iter().filter_map(parse_netease_song).collect();
        if !parsed.is_empty() {
            return parsed;
        }
    }
    Vec::new()
}

fn collect_netease(
    agent: &ureq::Agent,
    meta: &ParsedMeta,
    duration_sec: f64,
    deadline: Instant,
    stale: &dyn Fn() -> bool,
    manual_mode: bool,
    pool: &mut Vec<LyricsCandidate>,
) {
    let mut queries = Vec::new();
    for (a, t) in meta.query_pairs.iter().take(2) {
        let q = if !a.is_empty() {
            format!("{a} {t}")
        } else {
            t.clone()
        };
        if !q.trim().is_empty() && !queries.contains(&q) {
            queries.push(q);
        }
    }
    if queries.is_empty() && !meta.primary_title.is_empty() {
        queries.push(meta.primary_title.clone());
    }

    for q in queries.into_iter().take(2) {
        if Instant::now() >= deadline || stale() {
            return;
        }
        let songs = fetch_netease_songs(agent, &q);
        if songs.is_empty() {
            continue;
        }

        // Pre-score metadata BEFORE fetching individual lyric payloads!
        let mut pre_ranked: Vec<(u8, NeteaseSong)> = Vec::new();
        for song in songs {
            if let Some(pre_sc) = score_candidate(
                meta,
                duration_sec,
                &song.artist,
                &song.title,
                song.duration_sec,
                true,
            ) {
                if manual_mode || pre_sc >= MIN_CANDIDATE_SCORE {
                    pre_ranked.push((pre_sc, song));
                }
            } else if manual_mode {
                pre_ranked.push((50, song));
            }
        }
        pre_ranked.sort_by_key(|a| std::cmp::Reverse(a.0));

        for (_, song) in pre_ranked.into_iter().take(3) {
            if Instant::now() >= deadline || stale() {
                return;
            }
            let lyric_url =
                format!("https://music.163.com/api/song/lyric?id={}&lv=1&tv=-1", song.id);
            let Ok(lresp) = agent
                .get(&lyric_url)
                .set("Referer", "https://music.163.com/")
                .call()
            else {
                continue;
            };
            let Ok(lval) = lresp.into_json::<Value>() else {
                continue;
            };
            let Some(raw) = lval
                .get("lrc")
                .and_then(|l| l.get("lyric"))
                .and_then(|s| s.as_str())
            else {
                continue;
            };
            if raw.trim().is_empty() {
                continue;
            }
            let synced_lines = parse_lrc(raw);
            let is_synced = synced_lines.len() >= 2;
            let lines = if is_synced {
                synced_lines
            } else {
                plain_to_lines(raw)
            };
            if lines.is_empty() {
                continue;
            }
            let final_score = if manual_mode {
                score_candidate(
                    meta,
                    duration_sec,
                    &song.artist,
                    &song.title,
                    song.duration_sec,
                    is_synced,
                )
                .unwrap_or(if is_synced { 55 } else { 45 })
            } else {
                let Some(sc) = score_candidate(
                    meta,
                    duration_sec,
                    &song.artist,
                    &song.title,
                    song.duration_sec,
                    is_synced,
                ) else {
                    continue;
                };
                sc
            };
            let plain_out = lines
                .iter()
                .map(|l| l.text.as_str())
                .collect::<Vec<_>>()
                .join("\n");
            push_candidate(
                pool,
                LyricsCandidate {
                    id: format!("netease:{}", song.id),
                    title: song.title,
                    artist: song.artist,
                    album: song.album,
                    duration: song.duration_sec,
                    synced: is_synced,
                    source: "netease".to_string(),
                    score: final_score,
                    lines,
                    plain: plain_out,
                },
            );
        }
        if pool.iter().any(|c| c.synced && c.score >= 82) {
            return;
        }
    }
}

fn collect_lyrics_ovh(
    agent: &ureq::Agent,
    meta: &ParsedMeta,
    duration_sec: f64,
    deadline: Instant,
    stale: &dyn Fn() -> bool,
    pool: &mut Vec<LyricsCandidate>,
) {
    for (art, ttl) in meta.query_pairs.iter().take(2) {
        if art.is_empty() || ttl.is_empty() || Instant::now() >= deadline || stale() {
            continue;
        }
        let url = format!(
            "https://api.lyrics.ovh/v1/{}/{}",
            percent_encode(art),
            percent_encode(ttl)
        );
        let Ok(resp) = agent.get(&url).call() else {
            continue;
        };
        let Ok(val) = resp.into_json::<Value>() else {
            continue;
        };
        let Some(raw) = val.get("lyrics").and_then(|v| v.as_str()).map(str::trim) else {
            continue;
        };
        if raw.is_empty() {
            continue;
        }
        let lines = plain_to_lines(raw);
        if lines.is_empty() {
            continue;
        }
        let Some(score) = score_candidate(meta, duration_sec, art, ttl, 0.0, false) else {
            continue;
        };
        push_candidate(
            pool,
            LyricsCandidate {
                id: format!("ovh:{:016x}", fnv1a64(&format!("{art}|{ttl}"))),
                title: ttl.clone(),
                artist: art.clone(),
                album: String::new(),
                duration: 0.0,
                synced: false,
                source: "lyrics.ovh".to_string(),
                score,
                lines,
                plain: raw.to_string(),
            },
        );
        return;
    }
}

fn collect_genius(
    agent: &ureq::Agent,
    meta: &ParsedMeta,
    duration_sec: f64,
    deadline: Instant,
    stale: &dyn Fn() -> bool,
    pool: &mut Vec<LyricsCandidate>,
) {
    if Instant::now() >= deadline || stale() {
        return;
    }
    let q = if !meta.primary_artist.is_empty() {
        format!("{} {}", meta.primary_artist, meta.primary_title)
    } else {
        meta.primary_title.clone()
    };
    if q.trim().is_empty() {
        return;
    }
    let search_url = format!("https://genius.com/api/search/multi?q={}", percent_encode(&q));
    let Ok(resp) = agent.get(&search_url).call() else {
        return;
    };
    let Ok(val) = resp.into_json::<Value>() else {
        return;
    };
    let Some(sections) = val
        .get("response")
        .and_then(|r| r.get("sections"))
        .and_then(|s| s.as_array())
    else {
        return;
    };

    let mut best_hit: Option<(u8, String, String, String)> = None;
    for sec in sections {
        let kind = sec.get("type").and_then(|t| t.as_str()).unwrap_or("");
        if kind != "top_hit" && kind != "song" {
            continue;
        }
        let Some(hits) = sec.get("hits").and_then(|h| h.as_array()) else {
            continue;
        };
        for hit in hits {
            if hit.get("type").and_then(|t| t.as_str()) != Some("song") {
                continue;
            }
            let Some(res) = hit.get("result") else {
                continue;
            };
            let h_title = res.get("title").and_then(|t| t.as_str()).unwrap_or("").trim();
            let h_artist = res
                .get("primary_artist")
                .and_then(|a| a.get("name"))
                .and_then(|n| n.as_str())
                .or_else(|| res.get("artist_names").and_then(|n| n.as_str()))
                .unwrap_or("")
                .trim();
            let Some(h_url) = res.get("url").and_then(|u| u.as_str()) else {
                continue;
            };
            // STRICT gate before downloading Genius HTML!
            if let Some(sc) = score_candidate(meta, duration_sec, h_artist, h_title, 0.0, false) {
                if sc >= MIN_ACCEPT_SCORE
                    && best_hit.as_ref().map(|b| sc > b.0).unwrap_or(true)
                {
                    best_hit = Some((sc, h_url.to_string(), h_title.to_string(), h_artist.to_string()));
                }
            }
        }
    }

    let Some((sc, page_url, h_title, h_artist)) = best_hit else {
        return;
    };
    if Instant::now() >= deadline || stale() {
        return;
    }
    let Ok(html_resp) = agent.get(&page_url).call() else {
        return;
    };
    let Ok(html) = html_resp.into_string() else {
        return;
    };
    let plain = extract_genius_html(&html);
    let lines = plain_to_lines(&plain);
    if lines.is_empty() {
        return;
    }
    push_candidate(
        pool,
        LyricsCandidate {
            id: format!("genius:{:016x}", fnv1a64(&page_url)),
            title: h_title,
            artist: h_artist,
            album: String::new(),
            duration: 0.0,
            synced: false,
            source: "genius".to_string(),
            score: sc,
            lines,
            plain,
        },
    );
}

fn extract_genius_html(html: &str) -> String {
    let mut chunks = Vec::new();
    let marker = "data-lyrics-container=\"true\"";
    let mut search_from = 0;

    while let Some(rel) = html[search_from..].find(marker) {
        let pos = search_from + rel;
        let Some(tag_end_rel) = html[pos..].find('>') else { break };
        let content_start = pos + tag_end_rel + 1;
        let mut depth = 1usize;
        let mut i = content_start;
        let bytes = html.as_bytes();
        let mut end = html.len();
        while i < bytes.len() {
            if bytes[i] == b'<' {
                let tail = &html[i..];
                if tail.starts_with("<div") {
                    depth += 1;
                    i += 4;
                    continue;
                } else if tail.starts_with("</div>") {
                    depth -= 1;
                    if depth == 0 {
                        end = i;
                        break;
                    }
                    i += 6;
                    continue;
                }
            }
            i += 1;
        }
        chunks.push(html_to_plain(&html[content_start..end]));
        search_from = end.min(html.len());
    }

    chunks.join("\n").trim().to_string()
}

fn html_to_plain(fragment: &str) -> String {
    let with_nl = fragment
        .replace("<br/>", "\n")
        .replace("<br />", "\n")
        .replace("<br>", "\n")
        .replace("</p>", "\n");
    let mut out = String::with_capacity(with_nl.len());
    let mut in_tag = false;
    for c in with_nl.chars() {
        if c == '<' {
            in_tag = true;
        } else if c == '>' {
            in_tag = false;
        } else if !in_tag {
            out.push(c);
        }
    }
    decode_html_entities(&out)
}

fn decode_html_entities(s: &str) -> String {
    s.replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#x27;", "'")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&nbsp;", " ")
}

fn finalize_candidates(mut pool: Vec<LyricsCandidate>) -> Vec<LyricsCandidate> {
    pool.sort_by(|a, b| {
        b.score
            .cmp(&a.score)
            .then_with(|| b.synced.cmp(&a.synced))
    });
    pool.truncate(MAX_CANDIDATES);
    pool
}

fn build_result_from_pool(
    key: String,
    pool: Vec<LyricsCandidate>,
    offset_ms: i64,
) -> LyricsResult {
    let candidates = finalize_candidates(pool);
    if let Some(best) = candidates.first().filter(|c| c.score >= MIN_ACCEPT_SCORE) {
        LyricsResult {
            key,
            found: true,
            synced: best.synced,
            source: best.source.clone(),
            matched_title: best.title.clone(),
            matched_artist: best.artist.clone(),
            score: best.score,
            lines: best.lines.clone(),
            plain: best.plain.clone(),
            fetched_at: now_secs(),
            cached: false,
            offset_ms,
            manual_binding: false,
            candidates,
        }
    } else {
        LyricsResult {
            key,
            found: false,
            synced: false,
            source: String::new(),
            matched_title: String::new(),
            matched_artist: String::new(),
            score: 0,
            lines: Vec::new(),
            plain: String::new(),
            fetched_at: now_secs(),
            cached: false,
            offset_ms,
            manual_binding: false,
            candidates,
        }
    }
}

fn result_from_chosen_binding(
    key: String,
    cand: &LyricsCandidate,
    offset_ms: i64,
    existing_candidates: Vec<LyricsCandidate>,
) -> LyricsResult {
    let mut cands = existing_candidates;
    push_candidate(&mut cands, cand.clone());
    cands = finalize_candidates(cands);
    LyricsResult {
        key,
        found: true,
        synced: cand.synced,
        source: cand.source.clone(),
        matched_title: cand.title.clone(),
        matched_artist: cand.artist.clone(),
        score: cand.score.max(99),
        lines: cand.lines.clone(),
        plain: cand.plain.clone(),
        fetched_at: now_secs(),
        cached: true,
        offset_ms,
        manual_binding: true,
        candidates: cands,
    }
}

// ============================================================================
// Main cascade + cancellation + LRU-24 + RPC entrypoints
// ============================================================================

pub fn fetch_lyrics(
    q: LyricsQuery,
    gen_id: u64,
    latest_gen: &Arc<AtomicU64>,
) -> Option<LyricsResult> {
    fetch_lyrics_in(&default_cache_dir(), q, gen_id, latest_gen)
}

pub fn fetch_lyrics_in(
    base_cache_dir: &Path,
    q: LyricsQuery,
    gen_id: u64,
    latest_gen: &Arc<AtomicU64>,
) -> Option<LyricsResult> {
    let stale = || latest_gen.load(Ordering::SeqCst) != gen_id;
    if stale() {
        return None;
    }

    let binding = load_track_binding_in(base_cache_dir, &q.key);
    let offset_ms = binding.as_ref().map(|b| b.offset_ms).unwrap_or(0);

    let meta = parse_track_queries(&q.artist, &q.title, &q.player);
    let cache_key = lyrics_cache_key(&meta, q.duration_sec);
    let cache_path = track_cache_file_path(base_cache_dir, &cache_key);

    // 1. User manual choice in `Paths.cacheDir/lyrics/bindings/` wins immediately (unless force refresh)
    if !q.force {
        if let Some(ref b) = binding {
            if let Some(ref chosen) = b.chosen {
                let cached_cands = fs::read_to_string(&cache_path)
                    .ok()
                    .and_then(|s| serde_json::from_str::<LyricsResult>(&s).ok())
                    .map(|r| r.candidates)
                    .unwrap_or_default();
                return Some(result_from_chosen_binding(
                    q.key,
                    chosen,
                    offset_ms,
                    cached_cands,
                ));
            }
        }
    }

    // 2. Local sidecar (.lrc / .txt) for file:// audio files
    if q.url.starts_with("file://") {
        if let Some(local_cand) = try_local_sidecar(&q.url, &meta.primary_title, &meta.primary_artist) {
            return Some(build_result_from_pool(q.key, vec![local_cand], offset_ms));
        }
    }

    // 3. Disk cache in `Paths.cacheDir/lyrics/tracks/`
    if !q.force {
        if let Ok(raw) = fs::read_to_string(&cache_path) {
            if let Ok(mut cached) = serde_json::from_str::<LyricsResult>(&raw) {
                let age = now_secs().saturating_sub(cached.fetched_at);
                let ttl = if cached.found {
                    POSITIVE_CACHE_TTL_SECS
                } else {
                    NEGATIVE_CACHE_TTL_SECS
                };
                if age < ttl {
                    cached.key = q.key;
                    cached.cached = true;
                    cached.offset_ms = offset_ms;
                    cached.manual_binding = false;
                    return Some(cached);
                }
            }
        }
    }

    if meta.primary_title.is_empty() && meta.primary_artist.is_empty() {
        return Some(build_result_from_pool(q.key, Vec::new(), offset_ms));
    }

    let agent = http_agent();
    let deadline = Instant::now() + Duration::from_secs(CASCADE_BUDGET_SECS);
    let mut pool: Vec<LyricsCandidate> = Vec::new();

    // 4. LRCLIB (/api/get + /api/search + translit/title fallback)
    collect_lrclib(
        &agent,
        &meta,
        &q.album,
        q.duration_sec,
        deadline,
        &stale,
        &mut pool,
    );
    if stale() {
        return None;
    }

    let has_strong_synced = pool.iter().any(|c| c.synced && c.score >= 82);

    // 5. NetEase Cloud Music (synced .lrc fallback — often strong for RU/UK/indie/SoundCloud tracks)
    if !has_strong_synced && Instant::now() < deadline {
        collect_netease(
            &agent,
            &meta,
            q.duration_sec,
            deadline,
            &stale,
            false,
            &mut pool,
        );
        if stale() {
            return None;
        }
    }

    let has_accepted = pool.iter().any(|c| c.score >= MIN_ACCEPT_SCORE);

    // 6. Plain-text fallbacks (Lyrics.ovh -> Genius) only if no accepted match yet
    if !has_accepted && Instant::now() < deadline {
        collect_lyrics_ovh(&agent, &meta, q.duration_sec, deadline, &stale, &mut pool);
        if stale() {
            return None;
        }
    }
    let has_accepted = pool.iter().any(|c| c.score >= MIN_ACCEPT_SCORE);
    if !has_accepted && Instant::now() < deadline {
        collect_genius(&agent, &meta, q.duration_sec, deadline, &stale, &mut pool);
        if stale() {
            return None;
        }
    }

    if stale() {
        return None;
    }

    let res = build_result_from_pool(q.key, pool, offset_ms);
    let _ = atomic_write_json(&cache_path, &res);

    // If user had a saved manual choice and requested `force`, still keep their manual binding available in candidates
    if let Some(b) = binding {
        if let Some(chosen) = b.chosen {
            if !q.force {
                return Some(result_from_chosen_binding(
                    res.key,
                    &chosen,
                    offset_ms,
                    res.candidates,
                ));
            }
        }
    }

    Some(res)
}

const LYRICS_LRU_CAP: usize = 24;

#[derive(Default)]
struct LyricsLru {
    entries: VecDeque<(String, LyricsResult)>,
}

impl LyricsLru {
    fn get(&mut self, key: &str) -> Option<LyricsResult> {
        if let Some(pos) = self.entries.iter().position(|(k, _)| k == key) {
            if let Some((k, mut v)) = self.entries.remove(pos) {
                v.cached = true;
                self.entries.push_back((k, v.clone()));
                return Some(v);
            }
        }
        None
    }

    fn put(&mut self, key: String, val: LyricsResult) {
        if let Some(pos) = self.entries.iter().position(|(k, _)| k == &key) {
            self.entries.remove(pos);
        }
        while self.entries.len() >= LYRICS_LRU_CAP {
            self.entries.pop_front();
        }
        self.entries.push_back((key, val));
    }

    fn remove(&mut self, key: &str) {
        if let Some(pos) = self.entries.iter().position(|(k, _)| k == key) {
            self.entries.remove(pos);
        }
    }
}

fn lru_cache() -> &'static Mutex<LyricsLru> {
    static LRU: OnceLock<Mutex<LyricsLru>> = OnceLock::new();
    LRU.get_or_init(|| Mutex::new(LyricsLru::default()))
}

fn global_rpc_gen() -> &'static Arc<AtomicU64> {
    static GEN: OnceLock<Arc<AtomicU64>> = OnceLock::new();
    GEN.get_or_init(|| Arc::new(AtomicU64::new(0)))
}

#[allow(clippy::too_many_arguments)]
pub fn get_lyrics_unified(
    track_key: &str,
    player: &str,
    artist: &str,
    title: &str,
    album: &str,
    duration_sec: f64,
    url: &str,
    force: bool,
) -> Value {
    let base_dir = default_cache_dir();
    let eff_track_key = if !track_key.trim().is_empty() {
        track_key.trim().to_string()
    } else {
        format!(
            "{}|{}|{}|{:.0}",
            player.trim().to_lowercase(),
            artist.trim().to_lowercase(),
            title.trim().to_lowercase(),
            duration_sec.round()
        )
    };

    let binding = load_track_binding_in(&base_dir, &eff_track_key);
    let offset_ms = binding.as_ref().map(|b| b.offset_ms).unwrap_or(0);

    if !force {
        if let Some(ref b) = binding {
            if let Some(ref chosen) = b.chosen {
                let meta = parse_track_queries(artist, title, player);
                let cached_cands = load_cached_candidates(&base_dir, &meta, duration_sec);
                let res = result_from_chosen_binding(
                    eff_track_key.clone(),
                    chosen,
                    offset_ms,
                    cached_cands,
                );
                return lyrics_result_to_rpc_json(&res);
            }
        }
        if let Ok(mut guard) = lru_cache().lock() {
            if let Some(mut hit) = guard.get(&eff_track_key) {
                hit.offset_ms = offset_ms;
                return lyrics_result_to_rpc_json(&hit);
            }
        }
    }

    let gen_ref = global_rpc_gen();
    let my_gen = gen_ref.fetch_add(1, Ordering::SeqCst) + 1;

    let q = LyricsQuery {
        key: eff_track_key.clone(),
        player: player.to_string(),
        title: title.to_string(),
        artist: artist.to_string(),
        album: album.to_string(),
        duration_sec,
        url: url.to_string(),
        force,
    };

    let Some(res) = fetch_lyrics_in(&base_dir, q, my_gen, gen_ref) else {
        return serde_json::json!({
            "cancelled": true,
            "trackKey": eff_track_key,
            "found": false,
            "synced": [],
            "hasSynced": false,
            "candidates": [],
            "offsetMs": offset_ms,
        });
    };

    if let Ok(mut guard) = lru_cache().lock() {
        guard.put(eff_track_key, res.clone());
    }
    lyrics_result_to_rpc_json(&res)
}

/// Interactive manual search (`Виконавець — Назва` or free query) returning up to 8 candidates.
pub fn search_lyrics_manual(raw_query: &str, duration_sec: f64) -> Value {
    let q_trim = raw_query.trim();
    if q_trim.is_empty() {
        return serde_json::json!({ "candidates": [] });
    }
    let (artist, title) = if let Some((a, t)) = split_artist_title_from_heading(q_trim) {
        (a, t)
    } else {
        (String::new(), clean_meta(q_trim))
    };
    let meta = parse_track_queries(&artist, &title, "");
    let agent = http_agent();
    let deadline = Instant::now() + Duration::from_secs(7);
    let never_stale = || false;
    let mut pool: Vec<LyricsCandidate> = Vec::new();

    let url = format!("https://lrclib.net/api/search?q={}", percent_encode(q_trim));
    if let Ok(resp) = agent.get(&url).call() {
        if let Ok(arr) = resp.into_json::<Vec<Value>>() {
            for item in arr.iter().take(12) {
                ingest_lrclib_item(&mut pool, item, &meta, duration_sec, true);
            }
        }
    }
    if pool.len() < 4 && Instant::now() < deadline {
        collect_netease(
            &agent,
            &meta,
            duration_sec,
            deadline,
            &never_stale,
            true,
            &mut pool,
        );
    }
    if pool.is_empty() && !artist.is_empty() && !title.is_empty() && Instant::now() < deadline {
        collect_lyrics_ovh(&agent, &meta, duration_sec, deadline, &never_stale, &mut pool);
    }

    pool.sort_by(|a, b| b.score.cmp(&a.score).then_with(|| b.synced.cmp(&a.synced)));
    pool.truncate(8);
    let cands_json: Vec<Value> = pool.iter().map(candidate_to_rpc_json).collect();
    serde_json::json!({ "candidates": cands_json })
}

pub fn select_lyrics_candidate(track_key: &str, candidate_json: &Value) -> Result<Value, String> {
    if track_key.trim().is_empty() {
        return Err("missing trackKey".to_string());
    }
    let cand: LyricsCandidate = serde_json::from_value(candidate_json.clone())
        .map_err(|e| format!("invalid candidate payload: {e}"))?;
    let base_dir = default_cache_dir();
    let binding = save_track_choice_in(&base_dir, track_key, cand)
        .ok_or_else(|| "failed to write lyrics binding".to_string())?;
    let chosen = binding.chosen.ok_or_else(|| "missing chosen candidate".to_string())?;
    let existing = lru_cache()
        .lock()
        .ok()
        .and_then(|mut g| g.get(track_key))
        .map(|r| r.candidates)
        .unwrap_or_default();
    let res = result_from_chosen_binding(
        track_key.to_string(),
        &chosen,
        binding.offset_ms,
        existing,
    );
    if let Ok(mut guard) = lru_cache().lock() {
        guard.put(track_key.to_string(), res.clone());
    }
    Ok(lyrics_result_to_rpc_json(&res))
}

pub fn set_lyrics_offset(track_key: &str, offset_ms: i64) -> Result<Value, String> {
    if track_key.trim().is_empty() {
        return Err("missing trackKey".to_string());
    }
    let clamped = offset_ms.clamp(-60_000, 60_000);
    let base_dir = default_cache_dir();
    if !save_track_offset_in(&base_dir, track_key, clamped) {
        return Err("failed to save lyrics offset".to_string());
    }
    Ok(serde_json::json!({
        "ok": true,
        "trackKey": track_key,
        "offsetMs": clamped,
    }))
}

pub fn clear_lyrics_binding(track_key: &str) -> Result<Value, String> {
    if track_key.trim().is_empty() {
        return Err("missing trackKey".to_string());
    }
    let base_dir = default_cache_dir();
    let _ = clear_track_choice_in(&base_dir, track_key);
    if let Ok(mut guard) = lru_cache().lock() {
        guard.remove(track_key);
    }
    Ok(serde_json::json!({ "ok": true, "trackKey": track_key }))
}

fn candidate_to_rpc_json(c: &LyricsCandidate) -> Value {
    let lines_arr: Vec<Value> = c
        .lines
        .iter()
        .map(|l| serde_json::json!({ "timeMs": l.time_ms, "text": l.text }))
        .collect();
    serde_json::json!({
        "id": c.id,
        "title": c.title,
        "artist": c.artist,
        "album": c.album,
        "duration": c.duration,
        "synced": c.synced,
        "source": c.source,
        "score": c.score,
        "lines": lines_arr,
        "plain": c.plain,
    })
}

fn lyrics_result_to_rpc_json(r: &LyricsResult) -> Value {
    let synced_arr: Vec<Value> = r
        .lines
        .iter()
        .map(|l| serde_json::json!({ "timeMs": l.time_ms, "text": l.text }))
        .collect();
    let cands_arr: Vec<Value> = r.candidates.iter().map(candidate_to_rpc_json).collect();
    serde_json::json!({
        "trackKey": r.key,
        "found": r.found,
        "plain": r.plain,
        "synced": synced_arr,
        "hasSynced": r.synced && !r.lines.is_empty(),
        "source": r.source,
        "matchedTitle": r.matched_title,
        "matchedArtist": r.matched_artist,
        "score": r.score,
        "cached": r.cached,
        "offsetMs": r.offset_ms,
        "manualBinding": r.manual_binding,
        "candidates": cands_arr,
    })
}

// ============================================================================
// Unit Tests
// ============================================================================
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_standard_and_multi_timestamp_lrc() {
        let lrc = "[00:12.50]First line\n[01:05.250][02:10.00]Chorus\n";
        let lines = parse_lrc(lrc);
        assert_eq!(lines.len(), 3);
        assert_eq!(lines[0].time_ms, 12_500);
        assert_eq!(lines[0].text, "First line");
        assert_eq!(lines[1].time_ms, 65_250);
        assert_eq!(lines[1].text, "Chorus");
        assert_eq!(lines[2].time_ms, 130_000);
        assert_eq!(lines[2].text, "Chorus");
    }

    #[test]
    fn husky_multiki_rejects_foreign_husky_and_matches_cyrillic_khaski() {
        // Real bug case: MPRIS reports Latin artist "Husky" and Cyrillic title "Мультики".
        let meta = parse_track_queries("Husky", "Мультики", "spotify");

        // Must expand cross-script query pairs to include ("Хаски", "Мультики") and ("Husky", "multiki")
        assert!(
            meta.query_pairs
                .iter()
                .any(|(a, t)| a == "Хаски" && t == "Мультики")
                || meta
                    .query_pairs
                    .iter()
                    .any(|(a, t)| a.eq_ignore_ascii_case("хаски") && t == "Мультики"),
            "expected cross-script query pair (Хаски, Мультики), got {:?}",
            meta.query_pairs
        );

        // Australian indie band Husky songs MUST be rejected even when duration matches identically!
        assert_eq!(
            score_candidate(&meta, 195.0, "Husky", "Dark Sea", 195.0, true),
            None,
            "unrelated English song by Australian band Husky must be hard-rejected"
        );
        assert_eq!(
            score_candidate(&meta, 195.0, "Husky", "Shark Fin", 195.2, true),
            None,
            "unrelated English song by Australian band Husky must be hard-rejected"
        );

        // True Russian track "Хаски — Мультики" MUST score high and pass threshold!
        let good_score = score_candidate(&meta, 195.0, "Хаски", "Мультики", 195.0, true)
            .expect("Хаски — Мультики must be accepted");
        assert!(
            good_score >= 90,
            "expected high score >= 90 for Хаски — Мультики, got {good_score}"
        );

        // Transliterated candidate "Khaski — Multiki" must also match cleanly
        let translit_score = score_candidate(&meta, 195.0, "Khaski", "Multiki", 196.0, true)
            .expect("transliterated Khaski — Multiki must be accepted");
        assert!(translit_score >= MIN_ACCEPT_SCORE);
    }

    #[test]
    fn soundcloud_reupload_extracts_clean_artist_and_title() {
        let meta = parse_track_queries(
            "underground_archive99",
            "Хаски - Мультики (prod. by beatmaker) [slowed + reverb]",
            "firefox",
        );
        assert!(meta.uploader_suspect);
        assert!(meta.tempo_shifted);
        assert_eq!(meta.primary_artist, "Хаски");
        assert_eq!(meta.primary_title, "Мультики");

        // Even though slowed+reverb stretched duration from 195s to 228s (+33s),
        // tempo_shifted relaxation allows the genuine track to pass cleanly!
        let sc = score_candidate(&meta, 228.0, "Хаски", "Мультики", 195.0, true)
            .expect("genuine track for slowed+reverb SoundCloud upload must pass");
        assert!(
            sc >= MIN_ACCEPT_SCORE,
            "expected score >= {MIN_ACCEPT_SCORE}, got {sc}"
        );
    }

    #[test]
    fn exact_duration_and_synced_lrc_win_over_plain_and_mismatched_duration() {
        let meta = parse_track_queries("Radiohead", "Jigsaw Falling Into Place", "spotify");
        let exact_lrc = score_candidate(
            &meta,
            249.0,
            "Radiohead",
            "Jigsaw Falling Into Place",
            248.8,
            true,
        )
        .expect("exact lrc");
        let exact_plain = score_candidate(
            &meta,
            249.0,
            "Radiohead",
            "Jigsaw Falling Into Place",
            248.8,
            false,
        )
        .expect("exact plain");
        let wrong_dur_live = score_candidate(
            &meta,
            249.0,
            "Radiohead",
            "Jigsaw Falling Into Place",
            295.0,
            true,
        )
        .expect("wrong dur live");

        assert!(exact_lrc > exact_plain, "synced .lrc must outscore plain");
        assert!(
            exact_lrc > wrong_dur_live + 20,
            "exact duration ({exact_lrc}) must strongly outscore >20s mismatch ({wrong_dur_live})"
        );
    }

    #[test]
    fn stale_generation_cancels_immediately() {
        let latest = Arc::new(AtomicU64::new(5));
        let tmp = std::env::temp_dir().join(format!("qsua-lyrics-stale-{}", std::process::id()));
        let q = LyricsQuery {
            key: "spotify|husky|мультики|195".into(),
            player: "spotify".into(),
            artist: "Husky".into(),
            title: "Мультики".into(),
            album: String::new(),
            duration_sec: 195.0,
            url: String::new(),
            force: false,
        };
        // Passing gen_id=4 while latest_gen=5 must return None immediately with 0 I/O
        assert!(fetch_lyrics_in(&tmp, q, 4, &latest).is_none());
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn persists_offset_and_manual_choice_strictly_inside_cache_dir() {
        let tmp_cache =
            std::env::temp_dir().join(format!("qsua-lyrics-cache-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp_cache);

        let track_key = "firefox|underground_archive99|хаски - мультики|228";
        assert!(save_track_offset_in(&tmp_cache, track_key, -1500));

        let loaded1 = load_track_binding_in(&tmp_cache, track_key).expect("binding saved");
        assert_eq!(loaded1.offset_ms, -1500);
        assert!(loaded1.chosen.is_none());

        let chosen = LyricsCandidate {
            id: "lrclib:777".into(),
            title: "Мультики".into(),
            artist: "Хаски".into(),
            album: String::new(),
            duration: 195.0,
            synced: true,
            source: "lrclib".into(),
            score: 98,
            lines: parse_lrc("[00:10.00]Строка один\n[00:14.50]Строка два\n"),
            plain: "Строка один\nСтрока два".into(),
        };
        save_track_choice_in(&tmp_cache, track_key, chosen).expect("choice saved");

        // Next fetch hits the persisted binding inside tmp_cache with 0 network calls and preserves -1500ms offset!
        let latest = Arc::new(AtomicU64::new(1));
        let res = fetch_lyrics_in(
            &tmp_cache,
            LyricsQuery {
                key: track_key.into(),
                player: "firefox".into(),
                artist: "underground_archive99".into(),
                title: "Хаски - Мультики".into(),
                album: String::new(),
                duration_sec: 228.0,
                url: String::new(),
                force: false,
            },
            1,
            &latest,
        )
        .expect("resolved from cache binding");

        assert!(res.found);
        assert!(res.manual_binding);
        assert_eq!(res.offset_ms, -1500);
        assert_eq!(res.matched_artist, "Хаски");
        assert_eq!(res.matched_title, "Мультики");
        assert_eq!(res.lines.len(), 2);
        assert!(tmp_cache.join("bindings").is_dir());

        let _ = fs::remove_dir_all(&tmp_cache);
    }

    #[test]
    fn clean_meta_strips_noise_brackets_urls_and_emoji() {
        assert_eq!(
            clean_meta("Хаски - Мультики (prod. by beatmaker) [slowed + reverb]"),
            "Хаски - Мультики"
        );
        assert_eq!(
            clean_meta("Track (Official Video) [Lyrics] (HD) (feat. Guest)"),
            "Track"
        );
        assert_eq!(
            clean_meta("Song (Slowed + Reverb) (Sped Up) (Bass Boosted) (Remix)"),
            "Song"
        );
        assert_eq!(
            clean_meta("Artist - Song 🔥🎵 https://soundcloud.com/user/track https://youtube.com/watch?v=x"),
            "Artist - Song"
        );
        assert_eq!(
            clean_meta("Artist - Topic"),
            "Artist"
        );
        assert_eq!(
            clean_meta("Song (Official Audio) (HQ) [lyrics]"),
            "Song"
        );
    }

    #[test]
    fn soundcloud_browser_and_swap_pair_are_detected() {
        let meta = parse_track_queries(
            "underground_archive99",
            "Хаски - Мультики (prod. by beatmaker) [slowed + reverb]",
            "firefox",
        );
        assert!(meta.uploader_suspect);
        assert_eq!(meta.primary_artist, "Хаски");
        assert_eq!(meta.primary_title, "Мультики");
        // Both orientations and stage-name alias are in top 3 queries, parsed pair first.
        assert_eq!(meta.query_pairs.first().unwrap().0, "Хаски");
        assert!(meta.query_pairs.iter().take(3).any(|(a, t)| a == "husky" && t == "Мультики"));
        assert!(meta.query_pairs.iter().take(3).any(|(a, t)| a == "Мультики" && t == "Хаски"));

        // Browser player + heading triggers suspect detection even with a "normal" artist.
        let browser = parse_track_queries(
            "Some Uploader",
            "Хаски - Мультики",
            "org.mozilla.firefox",
        );
        assert!(browser.uploader_suspect);
        assert!(is_suspect_uploader("Some Artist", "soundcloud"));

        // Empty artist + heading yields both candidate pairs.
        let empty = parse_track_queries("", "Хаски - Мультики", "zen");
        assert_eq!(empty.primary_artist, "Хаски");
        assert_eq!(empty.primary_title, "Мультики");
        assert!(empty.query_pairs.iter().any(|(a, t)| a == "Хаски" && t == "Мультики"));
        assert!(empty.query_pairs.iter().any(|(a, t)| a == "Мультики" && t == "Хаски"));
    }

    #[test]
    fn wrong_artist_same_title_is_rejected_and_exact_duration_wins() {
        let meta = parse_track_queries("Radiohead", "Jigsaw Falling Into Place", "spotify");
        // Same title, different artist: strict anti-wrong-artist gate must reject.
        assert_eq!(
            score_candidate(
                &meta,
                249.0,
                "Some Cover Band",
                "Jigsaw Falling Into Place",
                249.0,
                true
            ),
            None
        );
        let exact = score_candidate(
            &meta,
            249.0,
            "Radiohead",
            "Jigsaw Falling Into Place",
            249.2,
            true,
        )
        .unwrap();
        let within_3s = score_candidate(
            &meta,
            249.0,
            "Radiohead",
            "Jigsaw Falling Into Place",
            251.5,
            true,
        )
        .unwrap();
        assert!(exact > within_3s);
        assert_eq!(exact, 100);
    }

    #[test]
    fn netease_song_parser_handles_search_and_cloudsearch_shapes() {
        let search_shape = serde_json::json!({
            "id": 42,
            "name": "Мультики",
            "artists": [{ "name": "Хаски" }],
            "album": { "name": "Album" },
            "duration": 219506
        });
        let a = parse_netease_song(&search_shape).expect("search shape");
        assert_eq!(a.id, 42);
        assert_eq!(a.title, "Мультики");
        assert_eq!(a.artist, "Хаски");
        assert_eq!(a.album, "Album");
        assert!((a.duration_sec - 219.506).abs() < 0.01);

        let cloud_shape = serde_json::json!({
            "id": 43,
            "name": "Мультики",
            "ar": [{ "name": "Хаски" }],
            "al": { "name": "Album" },
            "dt": 219506
        });
        let b = parse_netease_song(&cloud_shape).expect("cloud shape");
        assert_eq!(b.id, 43);
        assert_eq!(b.artist, "Хаски");
        assert!((b.duration_sec - 219.506).abs() < 0.01);

        assert!(parse_netease_song(&serde_json::json!({"id": 1})).is_none());
    }

    #[test]
    fn default_cache_dir_uses_qsua_cache_dir_lyrics_subdir() {
        // Use a unique temp path via QSUA_CACHE_DIR and restore afterwards.
        let old = env::var("QSUA_CACHE_DIR").ok();
        let tmp = std::env::temp_dir().join(format!("qsua-lyrics-root-{}", std::process::id()));
        env::set_var("QSUA_CACHE_DIR", &tmp);
        let dir = default_cache_dir();
        assert_eq!(dir, tmp.join("lyrics"));
        match old {
            Some(v) => env::set_var("QSUA_CACHE_DIR", v),
            None => env::remove_var("QSUA_CACHE_DIR"),
        }
    }

    #[test]
    fn lru_evicts_oldest_beyond_24() {
        let mut lru = LyricsLru::default();
        for i in 0..30u64 {
            lru.put(
                format!("k{i}"),
                LyricsResult {
                    key: format!("k{i}"),
                    found: true,
                    synced: false,
                    source: "test".into(),
                    matched_title: String::new(),
                    matched_artist: String::new(),
                    score: 90,
                    lines: Vec::new(),
                    plain: format!("text {i}"),
                    fetched_at: i,
                    cached: false,
                    offset_ms: 0,
                    manual_binding: false,
                    candidates: Vec::new(),
                },
            );
        }
        assert_eq!(lru.entries.len(), LYRICS_LRU_CAP);
        assert!(lru.get("k0").is_none());
        assert!(lru.get("k5").is_none());
        let hit = lru.get("k29").expect("newest entry must remain");
        assert!(hit.cached);
        assert_eq!(hit.plain, "text 29");
    }
}
