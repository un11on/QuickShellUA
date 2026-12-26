use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const NEGATIVE_CACHE_TTL_SECS: u64 = 24 * 60 * 60;
const HTTP_TIMEOUT_SECS: u64 = 5;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricLine {
    pub time_ms: u64,
    pub text: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsResult {
    pub key: String,
    pub found: bool,
    pub synced: bool,
    pub source: String,
    pub lines: Vec<LyricLine>,
    pub plain: String,
    pub fetched_at: u64,
    #[serde(default)]
    pub cached: bool,
}

#[derive(Debug, Clone)]
pub struct LyricsQuery {
    pub key: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_sec: f64,
    pub url: String,
    pub force: bool,
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn cache_dir() -> PathBuf {
    let base = env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())).join(".cache")
        });
    base.join("quickshell-lyrics")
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
        .user_agent("QuickShellUA-media-d/0.1 (https://github.com/un11on/QuickShellUA)")
        .build()
}

// ---------------- Metadata normalization ----------------
fn looks_like_channel(artist: &str) -> bool {
    let a = artist.trim();
    if a.is_empty() {
        return true;
    }
    let lo = a.to_lowercase();
    lo.ends_with("- topic")
        || lo.ends_with("vevo")
        || lo.ends_with("official")
        || lo.contains("records")
        || lo.contains("music channel")
        || lo == "youtube"
        || lo == "soundcloud"
}

fn strip_bracketed_noise(input: &str) -> String {
    let noise_words = [
        "official", "video", "audio", "lyric", "lyrics", "remaster", "remastered",
        "radio edit", "explicit", "clean", "hd", "4k", "mv", "visualizer",
        "feat.", "feat ", "ft.", "ft ", "with ", "prod.", "bonus track", "live",
        "acoustic", "version", "edit", "mix", "ost", "soundtrack",
        "リマスター", "デジタル", "ベスト",
    ];
    let mut s = input.to_string();
    for (open, close) in [('(', ')'), ('[', ']'), ('<', '>'), ('【', '】')] {
        while let Some(start) = s.find(open) {
            let Some(rel_end) = s[start + open.len_utf8()..].find(close) else { break };
            let end = start + open.len_utf8() + rel_end;
            let inner = s[start + open.len_utf8()..end].to_lowercase();
            if noise_words.iter().any(|w| inner.contains(w)) {
                let mut next = String::with_capacity(s.len());
                next.push_str(&s[..start]);
                next.push(' ');
                next.push_str(&s[end + close.len_utf8()..]);
                s = next;
            } else {
                break;
            }
        }
    }
    // Strip trailing "feat. ..." / "ft. ..."
    let lower = s.to_lowercase();
    for marker in [" feat. ", " feat ", " ft. ", " ft "] {
        if let Some(idx) = lower.find(marker) {
            s.truncate(idx);
            break;
        }
    }
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub fn normalize_metadata(raw_artist: &str, raw_title: &str) -> (String, String) {
    let mut artist = raw_artist.trim().to_string();
    let mut title = raw_title.trim().to_string();

    // Strip "- Topic" suffix from YouTube auto-generated channels
    if let Some(stripped) = artist.strip_suffix(" - Topic").or_else(|| artist.strip_suffix("- Topic")) {
        artist = stripped.trim().to_string();
    }

    // If artist is empty or looks like a channel, try splitting title on " - " / " — " / " – " / " | "
    if looks_like_channel(&artist) {
        for sep in [" - ", " — ", " – ", " | "] {
            if let Some((left, right)) = title.split_once(sep) {
                let l = left.trim();
                let r = right.trim();
                if !l.is_empty() && !r.is_empty() {
                    artist = l.to_string();
                    title = r.to_string();
                    break;
                }
            }
        }
    }

    let clean_artist = strip_bracketed_noise(&artist);
    let clean_title = strip_bracketed_noise(&title);
    (
        if clean_artist.is_empty() { artist } else { clean_artist },
        if clean_title.is_empty() { title } else { clean_title },
    )
}

// ---------------- LRC Parser ----------------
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
                // Metadata tag like [ar:...], [ti:...], skip entire line if no timestamps yet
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

// ---------------- Provider 1: Local sidecar .lrc / .txt ----------------
fn try_local_sidecar(url: &str, key: &str) -> Option<LyricsResult> {
    let path_str = url.strip_prefix("file://")?;
    // Simple percent-decode for spaces (%20)
    let decoded = percent_decode(path_str);
    let audio_path = Path::new(&decoded);
    let stem = audio_path.file_stem()?;
    let parent = audio_path.parent()?;

    let lrc_path = parent.join(format!("{}.lrc", stem.to_string_lossy()));
    if let Ok(raw) = fs::read_to_string(&lrc_path) {
        let lines = parse_lrc(&raw);
        if !lines.is_empty() {
            return Some(LyricsResult {
                key: key.to_string(),
                found: true,
                synced: true,
                source: "local".to_string(),
                lines,
                plain: raw,
                fetched_at: now_secs(),
                cached: false,
            });
        }
    }

    let txt_path = parent.join(format!("{}.txt", stem.to_string_lossy()));
    if let Ok(raw) = fs::read_to_string(&txt_path) {
        let lines = plain_to_lines(&raw);
        if !lines.is_empty() {
            return Some(LyricsResult {
                key: key.to_string(),
                found: true,
                synced: false,
                source: "local".to_string(),
                lines,
                plain: raw,
                fetched_at: now_secs(),
                cached: false,
            });
        }
    }
    None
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

// ---------------- Provider 2: LRCLIB ----------------
fn try_lrclib(
    agent: &ureq::Agent,
    artist: &str,
    title: &str,
    album: &str,
    duration_sec: f64,
    key: &str,
) -> (Option<LyricsResult>, Option<LyricsResult>) {
    let mut plain_backup: Option<LyricsResult> = None;

    // 2a. Exact /api/get
    if !artist.is_empty() && !title.is_empty() {
        let mut url = format!(
            "https://lrclib.net/api/get?artist_name={}&track_name={}",
            percent_encode(artist),
            percent_encode(title)
        );
        if !album.is_empty() {
            url.push_str("&album_name=");
            url.push_str(&percent_encode(album));
        }
        if duration_sec > 1.0 {
            url.push_str(&format!("&duration={}", duration_sec.round() as u64));
        }
        if let Ok(resp) = agent.get(&url).call() {
            if let Ok(val) = resp.into_json::<Value>() {
                if let Some(synced) = val.get("syncedLyrics").and_then(|v| v.as_str()) {
                    let lines = parse_lrc(synced);
                    if !lines.is_empty() {
                        return (
                            Some(LyricsResult {
                                key: key.to_string(),
                                found: true,
                                synced: true,
                                source: "lrclib".to_string(),
                                lines,
                                plain: val
                                    .get("plainLyrics")
                                    .and_then(|v| v.as_str())
                                    .unwrap_or("")
                                    .to_string(),
                                fetched_at: now_secs(),
                                cached: false,
                            }),
                            None,
                        );
                    }
                }
                if let Some(plain) = val.get("plainLyrics").and_then(|v| v.as_str()) {
                    let lines = plain_to_lines(plain);
                    if !lines.is_empty() {
                        plain_backup = Some(LyricsResult {
                            key: key.to_string(),
                            found: true,
                            synced: false,
                            source: "lrclib".to_string(),
                            lines,
                            plain: plain.to_string(),
                            fetched_at: now_secs(),
                            cached: false,
                        });
                    }
                }
            }
        }
    }

    // 2b. /api/search
    let q = if !artist.is_empty() {
        format!("{artist} {title}")
    } else {
        title.to_string()
    };
    let search_url = format!("https://lrclib.net/api/search?q={}", percent_encode(&q));
    if let Ok(resp) = agent.get(&search_url).call() {
        if let Ok(arr) = resp.into_json::<Vec<Value>>() {
            let mut best_synced: Option<(f64, LyricsResult)> = None;
            for item in arr.iter().take(12) {
                let dur = item.get("duration").and_then(|v| v.as_f64()).unwrap_or(0.0);
                let dur_diff = if duration_sec > 1.0 && dur > 1.0 {
                    (dur - duration_sec).abs()
                } else {
                    0.0
                };
                if let Some(synced) = item.get("syncedLyrics").and_then(|v| v.as_str()) {
                    let lines = parse_lrc(synced);
                    if !lines.is_empty() {
                        let score = if dur_diff <= 5.0 { 100.0 - dur_diff } else { 50.0 - dur_diff.min(45.0) };
                        let cand = LyricsResult {
                            key: key.to_string(),
                            found: true,
                            synced: true,
                            source: "lrclib".to_string(),
                            lines,
                            plain: item
                                .get("plainLyrics")
                                .and_then(|v| v.as_str())
                                .unwrap_or("")
                                .to_string(),
                            fetched_at: now_secs(),
                            cached: false,
                        };
                        if best_synced.as_ref().map(|(s, _)| score > *s).unwrap_or(true) {
                            best_synced = Some((score, cand));
                        }
                    }
                } else if plain_backup.is_none() {
                    if let Some(plain) = item.get("plainLyrics").and_then(|v| v.as_str()) {
                        let lines = plain_to_lines(plain);
                        if !lines.is_empty() {
                            plain_backup = Some(LyricsResult {
                                key: key.to_string(),
                                found: true,
                                synced: false,
                                source: "lrclib".to_string(),
                                lines,
                                plain: plain.to_string(),
                                fetched_at: now_secs(),
                                cached: false,
                            });
                        }
                    }
                }
            }
            if let Some((_, res)) = best_synced {
                return (Some(res), plain_backup);
            }
        }
    }

    (None, plain_backup)
}

// ---------------- Provider 3: NetEase Cloud Music (synced LRC) ----------------
fn try_netease(
    agent: &ureq::Agent,
    artist: &str,
    title: &str,
    duration_sec: f64,
    key: &str,
) -> (Option<LyricsResult>, Option<LyricsResult>) {
    let q = if !artist.is_empty() {
        format!("{artist} {title}")
    } else {
        title.to_string()
    };
    let search_url = format!(
        "https://music.163.com/api/search/get/web?s={}&type=1&limit=5",
        percent_encode(&q)
    );
    let Ok(resp) = agent
        .get(&search_url)
        .set("Referer", "https://music.163.com/")
        .call()
    else {
        return (None, None);
    };
    let Ok(val) = resp.into_json::<Value>() else {
        return (None, None);
    };
    let Some(songs) = val
        .get("result")
        .and_then(|r| r.get("songs"))
        .and_then(|s| s.as_array())
    else {
        return (None, None);
    };

    // Pick closest duration match if duration known
    let mut ranked: Vec<(f64, u64)> = songs
        .iter()
        .filter_map(|s| {
            let id = s.get("id")?.as_u64()?;
            let dur = s.get("duration").and_then(|d| d.as_f64()).unwrap_or(0.0) / 1000.0;
            let diff = if duration_sec > 1.0 && dur > 1.0 {
                (dur - duration_sec).abs()
            } else {
                0.0
            };
            Some((diff, id))
        })
        .collect();
    ranked.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));

    let mut plain_backup = None;
    for (_, song_id) in ranked.into_iter().take(2) {
        let lyric_url = format!("https://music.163.com/api/song/lyric?id={song_id}&lv=1&tv=-1");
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
        let Some(raw) = lval.get("lrc").and_then(|l| l.get("lyric")).and_then(|s| s.as_str()) else {
            continue;
        };
        let lines = parse_lrc(raw);
        if !lines.is_empty() {
            return (
                Some(LyricsResult {
                    key: key.to_string(),
                    found: true,
                    synced: true,
                    source: "netease".to_string(),
                    lines,
                    plain: raw.to_string(),
                    fetched_at: now_secs(),
                    cached: false,
                }),
                None,
            );
        }
        if plain_backup.is_none() {
            let pl = plain_to_lines(raw);
            if !pl.is_empty() {
                plain_backup = Some(LyricsResult {
                    key: key.to_string(),
                    found: true,
                    synced: false,
                    source: "netease".to_string(),
                    lines: pl,
                    plain: raw.to_string(),
                    fetched_at: now_secs(),
                    cached: false,
                });
            }
        }
    }
    (None, plain_backup)
}

// ---------------- Provider 4: Genius (plain lyrics) ----------------
fn try_genius(agent: &ureq::Agent, artist: &str, title: &str, key: &str) -> Option<LyricsResult> {
    let q = if !artist.is_empty() {
        format!("{artist} {title}")
    } else {
        title.to_string()
    };
    let search_url = format!("https://genius.com/api/search/multi?q={}", percent_encode(&q));
    let resp = agent.get(&search_url).call().ok()?;
    let val = resp.into_json::<Value>().ok()?;
    let sections = val
        .get("response")
        .and_then(|r| r.get("sections"))
        .and_then(|s| s.as_array())?;

    let mut song_url: Option<String> = None;
    for sec in sections {
        let kind = sec.get("type").and_then(|t| t.as_str()).unwrap_or("");
        if kind != "top_hit" && kind != "song" {
            continue;
        }
        if let Some(hits) = sec.get("hits").and_then(|h| h.as_array()) {
            for hit in hits {
                if hit.get("type").and_then(|t| t.as_str()) == Some("song") {
                    if let Some(u) = hit
                        .get("result")
                        .and_then(|r| r.get("url"))
                        .and_then(|u| u.as_str())
                    {
                        song_url = Some(u.to_string());
                        break;
                    }
                }
            }
        }
        if song_url.is_some() {
            break;
        }
    }

    let page_url = song_url?;
    let html = agent.get(&page_url).call().ok()?.into_string().ok()?;
    let plain = extract_genius_html(&html);
    let lines = plain_to_lines(&plain);
    if lines.is_empty() {
        return None;
    }
    Some(LyricsResult {
        key: key.to_string(),
        found: true,
        synced: false,
        source: "genius".to_string(),
        lines,
        plain,
        fetched_at: now_secs(),
        cached: false,
    })
}

fn extract_genius_html(html: &str) -> String {
    let mut chunks = Vec::new();
    let marker = "data-lyrics-container=\"true\"";
    let mut search_from = 0;

    while let Some(rel) = html[search_from..].find(marker) {
        let pos = search_from + rel;
        let Some(tag_end_rel) = html[pos..].find('>') else { break };
        let content_start = pos + tag_end_rel + 1;
        // Track nested <div ...> ... </div>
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

// ---------------- Provider 5: Lyrics.ovh (final plain fallback) ----------------
fn try_lyrics_ovh(agent: &ureq::Agent, artist: &str, title: &str, key: &str) -> Option<LyricsResult> {
    if artist.is_empty() || title.is_empty() {
        return None;
    }
    let url = format!(
        "https://api.lyrics.ovh/v1/{}/{}",
        percent_encode(artist),
        percent_encode(title)
    );
    let resp = agent.get(&url).call().ok()?;
    let val = resp.into_json::<Value>().ok()?;
    let raw = val.get("lyrics")?.as_str()?.trim();
    if raw.is_empty() {
        return None;
    }
    let lines = plain_to_lines(raw);
    if lines.is_empty() {
        return None;
    }
    Some(LyricsResult {
        key: key.to_string(),
        found: true,
        synced: false,
        source: "lyrics.ovh".to_string(),
        lines,
        plain: raw.to_string(),
        fetched_at: now_secs(),
        cached: false,
    })
}

// ---------------- Main cascade with cache + cancellation ----------------
pub fn fetch_lyrics(
    q: LyricsQuery,
    gen_id: u64,
    latest_gen: &Arc<AtomicU64>,
) -> Option<LyricsResult> {
    let stale = || latest_gen.load(Ordering::SeqCst) != gen_id;
    if stale() {
        return None;
    }

    let (artist, title) = normalize_metadata(&q.artist, &q.title);
    let cache_key = format!("{}|{}", artist.to_lowercase(), title.to_lowercase());
    let cache_path = cache_dir().join(format!("{:016x}.json", fnv1a64(&cache_key)));

    // 1. Local sidecar (.lrc / .txt) always checked first for file:// URLs
    if q.url.starts_with("file://") {
        if let Some(res) = try_local_sidecar(&q.url, &q.key) {
            return Some(res);
        }
    }

    // 2. Disk cache check (unless force: true)
    if !q.force {
        if let Ok(raw) = fs::read_to_string(&cache_path) {
            if let Ok(mut cached) = serde_json::from_str::<LyricsResult>(&raw) {
                let age = now_secs().saturating_sub(cached.fetched_at);
                if cached.found || age < NEGATIVE_CACHE_TTL_SECS {
                    cached.key = q.key;
                    cached.cached = true;
                    return Some(cached);
                }
            }
        }
    }

    if title.is_empty() && artist.is_empty() {
        return Some(LyricsResult {
            key: q.key,
            found: false,
            synced: false,
            source: String::new(),
            lines: Vec::new(),
            plain: String::new(),
            fetched_at: now_secs(),
            cached: false,
        });
    }

    let agent = http_agent();
    let mut best_plain: Option<LyricsResult> = None;

    // 3. LRCLIB (exact + search)
    if stale() {
        return None;
    }
    let (lrclib_synced, lrclib_plain) =
        try_lrclib(&agent, &artist, &title, &q.album, q.duration_sec, &q.key);
    if let Some(res) = lrclib_synced {
        save_cache(&cache_path, &res);
        return Some(res);
    }
    if lrclib_plain.is_some() {
        best_plain = lrclib_plain;
    }

    // 4. NetEase Cloud Music (synced LRC)
    if stale() {
        return None;
    }
    let (ne_synced, ne_plain) = try_netease(&agent, &artist, &title, q.duration_sec, &q.key);
    if let Some(res) = ne_synced {
        save_cache(&cache_path, &res);
        return Some(res);
    }
    if best_plain.is_none() && ne_plain.is_some() {
        best_plain = ne_plain;
    }

    // If we already have plain lyrics from LRCLIB/NetEase, return it now
    if let Some(res) = best_plain {
        save_cache(&cache_path, &res);
        return Some(res);
    }

    // 5. Genius (plain lyrics)
    if stale() {
        return None;
    }
    if let Some(res) = try_genius(&agent, &artist, &title, &q.key) {
        save_cache(&cache_path, &res);
        return Some(res);
    }

    // 6. Lyrics.ovh (final plain fallback)
    if stale() {
        return None;
    }
    if let Some(res) = try_lyrics_ovh(&agent, &artist, &title, &q.key) {
        save_cache(&cache_path, &res);
        return Some(res);
    }

    if stale() {
        return None;
    }

    let miss = LyricsResult {
        key: q.key,
        found: false,
        synced: false,
        source: String::new(),
        lines: Vec::new(),
        plain: String::new(),
        fetched_at: now_secs(),
        cached: false,
    };
    save_cache(&cache_path, &miss);
    Some(miss)
}

fn save_cache(path: &Path, res: &LyricsResult) {
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    if let Ok(json) = serde_json::to_string(res) {
        let tmp = path.with_extension("tmp");
        if fs::write(&tmp, json).is_ok() {
            let _ = fs::rename(&tmp, path);
        }
    }
}

// ---------------- In-memory LRU-24 cache & unified RPC helper ----------------
const LYRICS_LRU_CAP: usize = 24;

#[derive(Default)]
struct LyricsLru {
    entries: std::collections::VecDeque<(String, LyricsResult)>,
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
}

fn lru_cache() -> &'static std::sync::Mutex<LyricsLru> {
    static LRU: std::sync::OnceLock<std::sync::Mutex<LyricsLru>> = std::sync::OnceLock::new();
    LRU.get_or_init(|| std::sync::Mutex::new(LyricsLru::default()))
}

/// Unified lyrics lookup for `media.lyrics.get` RPC:
/// checks in-memory LRU-24 -> local sidecar -> disk cache -> LRCLIB/NetEase/Genius/Lyrics.ovh.
pub fn get_lyrics_unified(
    artist: &str,
    title: &str,
    album: &str,
    duration_sec: f64,
    url: &str,
    force: bool,
) -> Value {
    let (norm_artist, norm_title) = normalize_metadata(artist, title);
    let cache_key = format!("{}|{}", norm_artist.to_lowercase(), norm_title.to_lowercase());

    if !force {
        if let Ok(mut guard) = lru_cache().lock() {
            if let Some(hit) = guard.get(&cache_key) {
                return lyrics_result_to_rpc_json(&hit);
            }
        }
    }

    let q = LyricsQuery {
        key: cache_key.clone(),
        title: title.to_string(),
        artist: artist.to_string(),
        album: album.to_string(),
        duration_sec,
        url: url.to_string(),
        force,
    };
    let latest_gen = Arc::new(AtomicU64::new(1));
    let res = fetch_lyrics(q, 1, &latest_gen).unwrap_or_else(|| LyricsResult {
        key: cache_key.clone(),
        found: false,
        synced: false,
        source: String::new(),
        lines: Vec::new(),
        plain: String::new(),
        fetched_at: now_secs(),
        cached: false,
    });

    if let Ok(mut guard) = lru_cache().lock() {
        guard.put(cache_key, res.clone());
    }
    lyrics_result_to_rpc_json(&res)
}

fn lyrics_result_to_rpc_json(r: &LyricsResult) -> Value {
    let synced_arr: Vec<Value> = r
        .lines
        .iter()
        .map(|l| serde_json::json!({ "timeMs": l.time_ms, "text": l.text }))
        .collect();
    serde_json::json!({
        "found": r.found,
        "plain": r.plain,
        "synced": synced_arr,
        "hasSynced": r.synced && !r.lines.is_empty(),
        "source": r.source,
        "cached": r.cached,
    })
}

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
                    lines: Vec::new(),
                    plain: format!("text {i}"),
                    fetched_at: i,
                    cached: false,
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
