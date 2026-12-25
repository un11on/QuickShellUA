use flate2::read::DeflateDecoder;
use image::codecs::png::PngEncoder;
use image::{ColorType, ImageEncoder};
use serde::Serialize;
use serde_json::json;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, File};
use std::io::{self, BufWriter, Read, Write};
use std::path::{Component, Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::time::Duration;

const ALLOWED_SIZES: &[u32] = &[24, 32, 40, 48, 64];

const XCURSOR_NAMES: &[&str] = &[
    "left_ptr",
    "default",
    "arrow",
    "top_left_arrow",
    "pointer",
    "hand2",
    "text",
    "xterm",
    "watch",
];

const HYPR_NAMES: &[&str] = &[
    "left_ptr.hlc",
    "default.hlc",
    "arrow.hlc",
    "pointer.hlc",
];

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct ThemeInfo {
    id: String,
    name: String,
    path: String,
    source: String,
    formats: Vec<String>,
    #[serde(rename = "xcursor_count")]
    xcursor_count: usize,
    #[serde(rename = "hyprcursor_count")]
    hyprcursor_count: usize,
    preview_url: String,
}

struct CollectionPart {
    url: &'static str,
    subpath: &'static str,
    root_metadata: &'static [&'static str],
}

struct CollectionEntry {
    key: &'static str,
    name: &'static str,
    install_name: &'static str,
    installed_names: &'static [&'static str],
    parts: &'static [CollectionPart],
}

const COLLECTION: &[CollectionEntry] = &[
    CollectionEntry {
        key: "bibata-modern-classic",
        name: "Bibata Modern Classic",
        install_name: "Bibata-Modern-Classic",
        installed_names: &["Bibata-Modern-Classic"],
        parts: &[CollectionPart {
            url: "https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Modern-Classic.tar.xz",
            subpath: "",
            root_metadata: &[],
        }],
    },
    CollectionEntry {
        key: "bibata-modern-ice",
        name: "Bibata Modern Ice",
        install_name: "Bibata-Modern-Ice",
        installed_names: &["Bibata-Modern-Ice"],
        parts: &[CollectionPart {
            url: "https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Modern-Ice.tar.xz",
            subpath: "",
            root_metadata: &[],
        }],
    },
    CollectionEntry {
        key: "bibata-original-classic",
        name: "Bibata Original Classic",
        install_name: "Bibata-Original-Classic",
        installed_names: &["Bibata-Original-Classic"],
        parts: &[CollectionPart {
            url: "https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Original-Classic.tar.xz",
            subpath: "",
            root_metadata: &[],
        }],
    },
    CollectionEntry {
        key: "breeze",
        name: "Breeze",
        install_name: "Breeze",
        installed_names: &["breeze_cursors", "Breeze", "Breeze Dark"],
        parts: &[CollectionPart {
            url: "https://download.kde.org/stable/plasma/5.16.2/breeze-5.16.2.tar.xz",
            subpath: "cursors/Breeze/Breeze",
            root_metadata: &[],
        }],
    },
    CollectionEntry {
        key: "breeze-snow",
        name: "Breeze Snow",
        install_name: "Breeze_Snow",
        installed_names: &["Breeze_Snow", "Breeze Snow", "breeze-snow-cursor"],
        parts: &[CollectionPart {
            url: "https://download.kde.org/stable/plasma/5.16.2/breeze-5.16.2.tar.xz",
            subpath: "cursors/Breeze_Snow/Breeze_Snow",
            root_metadata: &[],
        }],
    },
    CollectionEntry {
        key: "adwaita",
        name: "Adwaita",
        install_name: "Adwaita",
        installed_names: &["Adwaita"],
        parts: &[CollectionPart {
            url: "https://download.gnome.org/sources/adwaita-icon-theme/49/adwaita-icon-theme-49.0.tar.xz",
            subpath: "Adwaita",
            root_metadata: &["index.theme"],
        }],
    },
    CollectionEntry {
        key: "capitaine-cursors",
        name: "Capitaine Cursors",
        install_name: "capitaine-cursors",
        installed_names: &["capitaine-cursors", "Capitaine Cursors"],
        parts: &[CollectionPart {
            url: "https://codeload.github.com/keeferrourke/capitaine-cursors/tar.gz/refs/heads/resize-24",
            subpath: "dist",
            root_metadata: &[],
        }],
    },
    CollectionEntry {
        key: "nordzy",
        name: "Nordzy",
        install_name: "Nordzy-cursors",
        installed_names: &["Nordzy-cursors", "Nordzy"],
        parts: &[
            CollectionPart {
                url: "https://github.com/guillaumeboehm/Nordzy-cursors/releases/download/v2.4.0/Nordzy-cursors.tar.gz",
                subpath: "",
                root_metadata: &[],
            },
            CollectionPart {
                url: "https://github.com/guillaumeboehm/Nordzy-cursors/releases/download/v2.4.0/Nordzy-hyprcursors.tar.gz",
                subpath: "",
                root_metadata: &[],
            },
        ],
    },
    CollectionEntry {
        key: "vimix-cursors",
        name: "Vimix Cursors",
        install_name: "Vimix-cursors",
        installed_names: &["Vimix-cursors", "Vimix Cursors"],
        parts: &[CollectionPart {
            url: "https://codeload.github.com/vinceliuice/Vimix-cursors/tar.gz/refs/tags/2020-02-24",
            subpath: "dist",
            root_metadata: &[],
        }],
    },
    CollectionEntry {
        key: "dracula-cursors",
        name: "Dracula Cursors",
        install_name: "Dracula-cursors",
        installed_names: &["Dracula-cursors"],
        parts: &[CollectionPart {
            url: "https://codeload.github.com/dracula/gtk/tar.gz/refs/heads/master",
            subpath: "kde/cursors/Dracula-cursors",
            root_metadata: &[],
        }],
    },
];

fn home_dir() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string()))
}

fn cache_preview_dir() -> PathBuf {
    let base = env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"));
    base.join("quickshell/cursor-previews")
}

fn dest_icons_root() -> PathBuf {
    home_dir().join(".local/share/icons")
}

fn theme_roots() -> Vec<(PathBuf, &'static str)> {
    let home = home_dir();
    vec![
        (home.join(".local/share/icons"), "user"),
        (home.join(".icons"), "user"),
        (PathBuf::from("/usr/share/icons"), "system"),
    ]
}

fn which_exists(bin: &str) -> bool {
    let Some(path_var) = env::var_os("PATH") else {
        return false;
    };
    for dir in env::split_paths(&path_var) {
        if dir.join(bin).is_file() {
            return true;
        }
    }
    false
}

fn path_to_file_uri(path: &Path) -> String {
    let s = path.to_string_lossy();
    let mut encoded = String::with_capacity(s.len() + 7);
    encoded.push_str("file://");
    for b in s.as_bytes() {
        let ch = *b;
        if ch.is_ascii_alphanumeric() || matches!(ch, b'/' | b'-' | b'_' | b'.' | b'~' | b':') {
            encoded.push(ch as char);
        } else {
            encoded.push_str(&format!("%{ch:02X}"));
        }
    }
    encoded
}

fn atomic_write(path: &Path, data: &[u8]) -> io::Result<()> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    let tmp = path.with_extension(format!("tmp.{}", process::id()));
    let res = (|| -> io::Result<()> {
        let mut f = File::create(&tmp)?;
        f.write_all(data)?;
        f.flush()?;
        Ok(())
    })();
    if let Err(e) = res {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    if let Err(e) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    Ok(())
}

/// Parse `Name=` under `[Icon Theme]` in an `index.theme` file.
pub fn parse_index_theme_name(content: &str) -> Option<String> {
    let mut in_section = false;
    for line in content.lines() {
        let s = line.trim();
        if s.starts_with('[') && s.ends_with(']') {
            in_section = s == "[Icon Theme]";
            continue;
        }
        if !in_section || s.starts_with('#') || s.is_empty() {
            continue;
        }
        if let Some((k, v)) = s.split_once('=') {
            if k.trim() == "Name" {
                let val = v.trim();
                if !val.is_empty() {
                    return Some(val.to_string());
                }
            }
        }
    }
    None
}

fn read_index_name(path: &Path) -> Option<String> {
    let raw = fs::read_to_string(path).ok()?;
    parse_index_theme_name(&raw)
}

#[derive(Default)]
struct HyprManifest {
    valid: bool,
    name: String,
    cursors_directory: String,
}

fn parse_manifest(path: &Path) -> HyprManifest {
    let Ok(raw) = fs::read_to_string(path) else {
        return HyprManifest::default();
    };
    let mut m = HyprManifest::default();
    for line in raw.lines() {
        let s = line.trim();
        if s.is_empty() || s.starts_with('#') {
            continue;
        }
        if let Some((k, v)) = s.split_once('=') {
            match k.trim() {
                "name" => m.name = v.trim().to_string(),
                "cursors_directory" => m.cursors_directory = v.trim().to_string(),
                _ => {}
            }
        }
    }
    if !m.cursors_directory.is_empty() {
        m.valid = true;
    }
    m
}

fn is_xcursor_file(path: &Path) -> bool {
    let Ok(mut f) = File::open(path) else {
        return false;
    };
    let mut magic = [0u8; 4];
    f.read_exact(&mut magic).is_ok() && &magic == b"Xcur"
}

fn read_u32_le(data: &[u8], off: usize) -> Option<u32> {
    let bytes: [u8; 4] = data.get(off..off + 4)?.try_into().ok()?;
    Some(u32::from_le_bytes(bytes))
}

/// Parse an Xcursor binary buffer and extract the best RGBA image chunk near 48px.
pub fn decode_xcursor_image(data: &[u8]) -> Option<(u32, u32, Vec<u8>)> {
    if data.len() < 16 || &data[0..4] != b"Xcur" {
        return None;
    }
    let header_size = read_u32_le(data, 4)?;
    let _version = read_u32_le(data, 8)?;
    let ntoc = read_u32_le(data, 12)?;
    if header_size < 16 {
        return None;
    }

    let mut best: Option<(u32, u32, usize)> = None;
    let mut best_key: Option<(u8, u32, i64)> = None;

    for i in 0..ntoc.min(2048) as usize {
        let off = 16 + i * 12;
        if off + 12 > data.len() {
            break;
        }
        let typ = read_u32_le(data, off)?;
        let subtype = read_u32_le(data, off + 4)?;
        let pos = read_u32_le(data, off + 8)? as usize;
        if typ != 0xFFFD_0002 || pos + 36 > data.len() {
            continue;
        }
        let ctype = read_u32_le(data, pos + 4)?;
        let w = read_u32_le(data, pos + 16)?;
        let h = read_u32_le(data, pos + 20)?;
        if ctype != 0xFFFD_0002 || w < 1 || h < 1 || w > 512 || h > 512 {
            continue;
        }
        let pix_bytes = (w as usize).checked_mul(h as usize)?.checked_mul(4)?;
        if pos + 36 + pix_bytes > data.len() {
            continue;
        }
        let exact = if subtype == 48 { 0 } else { 1 };
        let dist = subtype.abs_diff(48);
        let neg_area = -((w as i64) * (h as i64));
        let key = (exact, dist, neg_area);
        if best_key.is_none_or(|bk| key < bk) {
            best_key = Some(key);
            best = Some((w, h, pos + 36));
        }
    }

    let (w, h, pix_off) = best?;
    let count = (w as usize) * (h as usize);
    let mut premultiplied = true;
    for i in 0..count {
        let px = read_u32_le(data, pix_off + i * 4)?;
        let a = (px >> 24) & 0xFF;
        let r = (px >> 16) & 0xFF;
        let g = (px >> 8) & 0xFF;
        let b = px & 0xFF;
        if a > 0 && r.max(g).max(b) > a {
            premultiplied = false;
            break;
        }
    }

    let mut rgba = vec![0u8; count * 4];
    for i in 0..count {
        let px = read_u32_le(data, pix_off + i * 4)?;
        let a = (px >> 24) & 0xFF;
        let mut r = (px >> 16) & 0xFF;
        let mut g = (px >> 8) & 0xFF;
        let mut b = px & 0xFF;
        if premultiplied && a > 0 {
            r = ((r * 255 + a / 2) / a).min(255);
            g = ((g * 255 + a / 2) / a).min(255);
            b = ((b * 255 + a / 2) / a).min(255);
        } else if a == 0 {
            r = 0;
            g = 0;
            b = 0;
        }
        rgba[i * 4] = r as u8;
        rgba[i * 4 + 1] = g as u8;
        rgba[i * 4 + 2] = b as u8;
        rgba[i * 4 + 3] = a as u8;
    }
    Some((w, h, rgba))
}

fn extract_xcursor_preview(path: &Path, out_png: &Path) -> bool {
    let Ok(meta) = fs::metadata(path) else {
        return false;
    };
    if meta.len() > 5 * 1024 * 1024 {
        return false;
    }
    let Ok(data) = fs::read(path) else {
        return false;
    };
    let Some((w, h, rgba)) = decode_xcursor_image(&data) else {
        return false;
    };
    let mut png_bytes = Vec::new();
    let enc = PngEncoder::new(BufWriter::new(&mut png_bytes));
    if enc.write_image(&rgba, w, h, ColorType::Rgba8.into()).is_err() {
        return false;
    }
    atomic_write(out_png, &png_bytes).is_ok()
}

/// Minimal pure-Rust ZIP reader for `.hlc` Hyprcursor files (supports Stored=0 & Deflate=8).
fn extract_hlc_preview(path: &Path, preview_dir: &Path, base: &str) -> Option<PathBuf> {
    let meta = fs::metadata(path).ok()?;
    if meta.len() > 8 * 1024 * 1024 {
        return None;
    }
    let data = fs::read(path).ok()?;
    // Walk local file headers (PK\x03\x04)
    let mut off = 0usize;
    let mut candidates: Vec<(i32, String, Vec<u8>)> = Vec::new();
    while off + 30 <= data.len() && &data[off..off + 4] == b"PK\x03\x04" {
        let flags = u16::from_le_bytes([data[off + 6], data[off + 7]]);
        let method = u16::from_le_bytes([data[off + 8], data[off + 9]]);
        let comp_size = read_u32_le(&data, off + 18)? as usize;
        let name_len = u16::from_le_bytes([data[off + 26], data[off + 27]]) as usize;
        let extra_len = u16::from_le_bytes([data[off + 28], data[off + 29]]) as usize;
        let header_end = off + 30 + name_len + extra_len;
        if header_end > data.len() || (flags & 0x08) != 0 {
            break;
        }
        let name = String::from_utf8_lossy(&data[off + 30..off + 30 + name_len]).into_owned();
        let body_end = header_end.saturating_add(comp_size);
        if body_end > data.len() {
            break;
        }
        let low = name.to_lowercase();
        if !name.ends_with('/') && (low.ends_with(".svg") || low.ends_with(".png")) && comp_size <= 5 * 1024 * 1024 {
            let slice = &data[header_end..body_end];
            let extracted = if method == 0 {
                Some(slice.to_vec())
            } else if method == 8 {
                let mut dec = DeflateDecoder::new(slice);
                let mut out = Vec::new();
                dec.read_to_end(&mut out).ok().map(|_| out)
            } else {
                None
            };
            if let Some(bytes) = extracted {
                let mut score = 0i32;
                for (rank, key) in XCURSOR_NAMES.iter().enumerate() {
                    if low.contains(key) {
                        score = -(100 - rank as i32);
                        break;
                    }
                }
                if low.contains("left_ptr") {
                    score = -200;
                }
                candidates.push((score, name, bytes));
            }
        }
        off = body_end;
    }

    candidates.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    for (_, name, bytes) in candidates {
        let low = name.to_lowercase();
        let out = if low.ends_with(".svg") {
            let head = String::from_utf8_lossy(&bytes[..bytes.len().min(4096)]).to_lowercase();
            if !head.contains("<svg") && !head.contains("<?xml") {
                continue;
            }
            preview_dir.join(format!("{base}.hl.svg"))
        } else {
            if !bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
                continue;
            }
            preview_dir.join(format!("{base}.hl.png"))
        };
        if atomic_write(&out, &bytes).is_ok() {
            return Some(out);
        }
    }
    None
}

fn sanitize_cache_key(theme_id: &str) -> String {
    let mut s: String = theme_id
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-') { c } else { '_' })
        .take(100)
        .collect();
    if s.is_empty() {
        s.push_str("theme");
    }
    s
}

fn preview_for(
    theme_dir: &Path,
    theme_id: &str,
    hypr_dir: Option<&Path>,
    formats: &[String],
) -> String {
    for name in [
        "preview.png",
        "preview.jpg",
        "preview.jpeg",
        "preview.svg",
        "preview-dark.png",
        "preview-light.png",
    ] {
        let cand = theme_dir.join(name);
        if let Ok(m) = fs::metadata(&cand) {
            if m.is_file() && m.len() <= 5 * 1024 * 1024 {
                return path_to_file_uri(&cand);
            }
        }
    }
    let preview_dir = cache_preview_dir();
    let _ = fs::create_dir_all(&preview_dir);
    let base = sanitize_cache_key(theme_id);

    if formats.iter().any(|f| f == "hyprcursor") {
        if let Some(hdir) = hypr_dir.filter(|d| d.is_dir()) {
            for ext in ["svg", "png"] {
                let cached = preview_dir.join(format!("{base}.hl.{ext}"));
                if fs::metadata(&cached).map(|m| m.is_file() && m.len() > 0).unwrap_or(false) {
                    return path_to_file_uri(&cached);
                }
            }
            let mut cands: Vec<PathBuf> = HYPR_NAMES
                .iter()
                .map(|n| hdir.join(n))
                .filter(|p| p.is_file())
                .collect();
            if cands.is_empty() {
                if let Ok(rd) = fs::read_dir(hdir) {
                    cands = rd
                        .flatten()
                        .map(|e| e.path())
                        .filter(|p| p.extension().and_then(|e| e.to_str()) == Some("hlc"))
                        .take(24)
                        .collect();
                    cands.sort();
                }
            }
            for cand in cands {
                if let Some(out) = extract_hlc_preview(&cand, &preview_dir, &base) {
                    return path_to_file_uri(&out);
                }
            }
        }
    }

    if formats.iter().any(|f| f == "xcursor") {
        let cached = preview_dir.join(format!("{base}.xcursor.png"));
        if fs::metadata(&cached).map(|m| m.is_file() && m.len() > 0).unwrap_or(false) {
            return path_to_file_uri(&cached);
        }
        let xdir = theme_dir.join("cursors");
        for name in XCURSOR_NAMES {
            let cand = xdir.join(name);
            if cand.is_file() && extract_xcursor_preview(&cand, &cached) {
                return path_to_file_uri(&cached);
            }
        }
        if let Ok(rd) = fs::read_dir(&xdir) {
            let mut entries: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
            entries.sort();
            for cand in entries.into_iter().take(80) {
                if cand.is_file() && extract_xcursor_preview(&cand, &cached) {
                    return path_to_file_uri(&cached);
                }
            }
        }
    }
    String::new()
}

fn scan_theme(theme_dir: &Path, source: &str, with_preview: bool) -> Option<ThemeInfo> {
    if !theme_dir.is_dir() {
        return None;
    }
    let theme_id = theme_dir.file_name()?.to_str()?.to_string();
    if theme_id.is_empty() || theme_id.starts_with('.') {
        return None;
    }

    let manifest_path = theme_dir.join("manifest.hl");
    let manifest = if manifest_path.is_file() {
        parse_manifest(&manifest_path)
    } else {
        HyprManifest::default()
    };

    let mut hypr_dir: Option<PathBuf> = None;
    let mut hypr_count = 0usize;
    if manifest.valid {
        let hd = theme_dir.join(&manifest.cursors_directory);
        if hd.is_dir() {
            if let Ok(rd) = fs::read_dir(&hd) {
                hypr_count = rd
                    .flatten()
                    .filter(|e| {
                        let p = e.path();
                        p.is_file() && p.extension().and_then(|x| x.to_str()) == Some("hlc")
                    })
                    .count();
            }
            if hypr_count > 0 {
                hypr_dir = Some(hd);
            }
        }
    }

    let xdir = theme_dir.join("cursors");
    let mut xcursor_count = 0usize;
    if xdir.is_dir() {
        if let Ok(rd) = fs::read_dir(&xdir) {
            let mut checked_any_valid = false;
            for entry in rd.flatten() {
                let p = entry.path();
                if p.is_file() {
                    xcursor_count += 1;
                    if !checked_any_valid && xcursor_count <= 8 && is_xcursor_file(&p) {
                        checked_any_valid = true;
                    }
                }
            }
            if !checked_any_valid {
                xcursor_count = 0;
            }
        }
    }

    let mut formats = Vec::new();
    if xcursor_count > 0 {
        formats.push("xcursor".to_string());
    }
    if hypr_count > 0 {
        formats.push("hyprcursor".to_string());
    }
    if formats.is_empty() {
        return None;
    }

    let index_name = read_index_name(&theme_dir.join("index.theme"));
    let display_name = index_name
        .or_else(|| (!manifest.name.is_empty()).then_some(manifest.name))
        .unwrap_or_else(|| theme_id.clone());

    let preview_url = if with_preview {
        preview_for(theme_dir, &theme_id, hypr_dir.as_deref(), &formats)
    } else {
        String::new()
    };

    Some(ThemeInfo {
        id: theme_id,
        name: display_name,
        path: theme_dir.to_string_lossy().into_owned(),
        source: source.to_string(),
        formats,
        xcursor_count,
        hyprcursor_count: hypr_count,
        preview_url,
    })
}

fn discover_themes(with_preview: bool) -> Vec<ThemeInfo> {
    let mut seen: HashSet<String> = HashSet::new();
    let mut themes = Vec::new();
    for (root, source) in theme_roots() {
        let Ok(rd) = fs::read_dir(&root) else { continue };
        let mut entries: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
        entries.sort();
        for dir in entries {
            let Some(name) = dir.file_name().and_then(|s| s.to_str()) else {
                continue;
            };
            if seen.contains(name) {
                continue;
            }
            if let Some(info) = scan_theme(&dir, source, with_preview) {
                seen.insert(info.id.clone());
                themes.push(info);
            }
        }
    }
    themes.sort_by_key(|t| t.name.to_lowercase());
    themes
}

fn cmd_scan() -> i32 {
    let themes = discover_themes(true);
    let out = json!({
        "ok": true,
        "themes": themes,
        "count": themes.len(),
    });
    println!("{out}");
    0
}

fn lua_quote(val: &str) -> String {
    let mut s = String::with_capacity(val.len() + 2);
    s.push('"');
    for ch in val.chars() {
        match ch {
            '\\' => s.push_str("\\\\"),
            '"' => s.push_str("\\\""),
            '\n' => s.push_str("\\n"),
            '\r' => s.push_str("\\r"),
            c => s.push(c),
        }
    }
    s.push('"');
    s
}

fn update_gtk_settings(path: &Path, theme: &str, size: u32) -> io::Result<()> {
    let existing = fs::read_to_string(path).unwrap_or_default();
    let mut lines: Vec<String> = existing.lines().map(String::from).collect();
    let mut in_settings = false;
    let mut found_section = false;
    let mut set_theme = false;
    let mut set_size = false;
    let mut insert_at = lines.len();

    for (idx, line) in lines.iter_mut().enumerate() {
        let t = line.trim();
        if t.starts_with('[') && t.ends_with(']') {
            if in_settings {
                insert_at = idx;
                in_settings = false;
            }
            if t == "[Settings]" {
                in_settings = true;
                found_section = true;
                insert_at = idx + 1;
            }
            continue;
        }
        if !in_settings {
            continue;
        }
        insert_at = idx + 1;
        if let Some((k, _)) = t.split_once('=') {
            match k.trim() {
                "gtk-cursor-theme-name" => {
                    *line = format!("gtk-cursor-theme-name={theme}");
                    set_theme = true;
                }
                "gtk-cursor-theme-size" => {
                    *line = format!("gtk-cursor-theme-size={size}");
                    set_size = true;
                }
                _ => {}
            }
        }
    }

    if !found_section {
        if !lines.is_empty() && !lines.last().map(|l| l.is_empty()).unwrap_or(true) {
            lines.push(String::new());
        }
        lines.push("[Settings]".to_string());
        lines.push(format!("gtk-cursor-theme-name={theme}"));
        lines.push(format!("gtk-cursor-theme-size={size}"));
    } else {
        if !set_size {
            lines.insert(insert_at, format!("gtk-cursor-theme-size={size}"));
        }
        if !set_theme {
            lines.insert(insert_at, format!("gtk-cursor-theme-name={theme}"));
        }
    }

    let mut out = lines.join("\n");
    out.push('\n');
    atomic_write(path, out.as_bytes())
}

fn update_default_icon_theme(theme: &str) -> io::Result<()> {
    let path = dest_icons_root().join("default/index.theme");
    let content = format!("[Icon Theme]\nInherits={theme}\n");
    atomic_write(&path, content.as_bytes())
}

fn update_gsettings(theme: &str, size: u32) -> Vec<String> {
    let mut warnings = Vec::new();
    if !which_exists("gsettings") {
        return warnings;
    }
    let _ = Command::new("gsettings")
        .args(["set", "org.gnome.desktop.interface", "cursor-theme", theme])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map_err(|e| warnings.push(format!("gsettings cursor-theme: {e}")));
    let size_s = size.to_string();
    let _ = Command::new("gsettings")
        .args(["set", "org.gnome.desktop.interface", "cursor-size", &size_s])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map_err(|e| warnings.push(format!("gsettings cursor-size: {e}")));
    warnings
}

fn theme_is_valid(theme: &str) -> bool {
    if theme == "default" {
        return true;
    }
    for (root, source) in theme_roots() {
        let cand = root.join(theme);
        if cand.is_dir() && scan_theme(&cand, source, false).is_some() {
            return true;
        }
    }
    false
}

fn cmd_apply(args: &[String]) -> i32 {
    let theme = args.first().map(|s| s.trim()).unwrap_or("");
    let size: u32 = args.get(1).and_then(|s| s.parse().ok()).unwrap_or(0);

    if theme.is_empty()
        || matches!(theme, "." | "..")
        || theme.contains('/')
        || theme.contains('\\')
        || theme.len() > 120
        || theme.chars().any(|c| c.is_control())
    {
        println!("{}", json!({ "ok": false, "error": "Некоректна назва теми" }));
        return 1;
    }
    if !ALLOWED_SIZES.contains(&size) {
        println!("{}", json!({ "ok": false, "error": "Непідтримуваний розмір курсора" }));
        return 1;
    }
    if !theme_is_valid(theme) {
        println!(
            "{}",
            json!({ "ok": false, "error": "Тему курсора не знайдено або вона пошкоджена" })
        );
        return 1;
    }

    let mut warnings: Vec<String> = Vec::new();
    match hypr_ipc::setcursor(theme, size) {
        Ok(resp) if hypr_ipc::is_ok_response(&resp) => {}
        Ok(resp) => {
            println!(
                "{}",
                json!({ "ok": false, "error": format!("Hyprland setcursor: {}", resp.trim()) })
            );
            return 1;
        }
        Err(e) => {
            println!(
                "{}",
                json!({ "ok": false, "error": format!("Hyprland socket unavailable: {e}") })
            );
            return 1;
        }
    }

    let q_theme = lua_quote(theme);
    let lua = format!(
        "hl.env(\"XCURSOR_THEME\", {q_theme}); hl.env(\"XCURSOR_SIZE\", \"{size}\"); \
         hl.env(\"HYPRCURSOR_THEME\", {q_theme}); hl.env(\"HYPRCURSOR_SIZE\", \"{size}\")"
    );
    if let Err(e) = hypr_ipc::eval(&lua) {
        warnings.push(format!("XCURSOR_THEME/XCURSOR_SIZE: {e}"));
    }

    let cfg = home_dir().join(".config");
    for ver in ["gtk-3.0", "gtk-4.0"] {
        let p = cfg.join(ver).join("settings.ini");
        if let Err(e) = update_gtk_settings(&p, theme, size) {
            warnings.push(format!("{ver}: {e}"));
        }
    }
    let _ = update_default_icon_theme(theme);
    warnings.extend(update_gsettings(theme, size));

    println!(
        "{}",
        json!({
            "ok": true,
            "theme": theme,
            "size": size,
            "warnings": warnings,
            "backups": []
        })
    );
    0
}

fn copy_dir_recursive(src: &Path, dst: &Path) -> io::Result<()> {
    fs::create_dir_all(dst)?;
    for entry in fs::read_dir(src)?.flatten() {
        let p = entry.path();
        let target = dst.join(entry.file_name());
        let meta = fs::symlink_metadata(&p)?;
        if meta.file_type().is_symlink() {
            let link = fs::read_link(&p)?;
            // Only allow relative symlinks inside the same theme directory
            if !link.is_absolute() && !link.components().any(|c| matches!(c, Component::ParentDir)) {
                let _ = fs::remove_file(&target);
                std::os::unix::fs::symlink(&link, &target)?;
            }
        } else if meta.is_dir() {
            copy_dir_recursive(&p, &target)?;
        } else if meta.is_file() {
            fs::copy(&p, &target)?;
        }
    }
    Ok(())
}

fn find_theme_dir_in(root: &Path, subpath: &str) -> Option<PathBuf> {
    if !subpath.is_empty() {
        let direct = root.join(subpath);
        if direct.is_dir() && (direct.join("cursors").is_dir() || direct.join("manifest.hl").is_file()) {
            return Some(direct);
        }
        // Check one stripped top-level archive folder
        if let Ok(rd) = fs::read_dir(root) {
            for e in rd.flatten() {
                let cand = e.path().join(subpath);
                if cand.is_dir() && (cand.join("cursors").is_dir() || cand.join("manifest.hl").is_file()) {
                    return Some(cand);
                }
            }
        }
    }
    if root.join("cursors").is_dir() || root.join("manifest.hl").is_file() {
        return Some(root.to_path_buf());
    }
    // Depth-first search up to depth 3
    let mut queue: Vec<(PathBuf, usize)> = vec![(root.to_path_buf(), 0)];
    while let Some((dir, depth)) = queue.pop() {
        if depth > 3 {
            continue;
        }
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            if p.is_dir() {
                if p.join("cursors").is_dir() || p.join("manifest.hl").is_file() {
                    return Some(p);
                }
                queue.push((p, depth + 1));
            }
        }
    }
    None
}

fn extract_archive_to(archive: &Path, dst: &Path) -> Result<(), String> {
    fs::create_dir_all(dst).map_err(|e| format!("mkdir failed: {e}"))?;
    let name = archive
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_lowercase();
    let status = if name.ends_with(".zip") {
        Command::new("unzip")
            .args(["-q", "-o"])
            .arg(archive)
            .arg("-d")
            .arg(dst)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map_err(|e| format!("unzip failed: {e}"))?
    } else {
        Command::new("tar")
            .arg("-xf")
            .arg(archive)
            .arg("-C")
            .arg(dst)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map_err(|e| format!("tar failed: {e}"))?
    };
    if !status.success() {
        return Err("не вдалося розпакувати архів".to_string());
    }
    Ok(())
}

fn install_from_path(src: &Path, forced_name: Option<&str>, subpath: &str, root_meta: &[&str]) -> Result<ThemeInfo, String> {
    let stage_root = env::temp_dir().join(format!("qsua-cursor-stage-{}", process::id()));
    let _ = fs::remove_dir_all(&stage_root);
    fs::create_dir_all(&stage_root).map_err(|e| format!("temp dir failed: {e}"))?;

    let res = (|| -> Result<ThemeInfo, String> {
        let theme_src = if src.is_dir() {
            find_theme_dir_in(src, subpath).ok_or_else(|| "у папці не знайдено cursors/ або manifest.hl".to_string())?
        } else {
            extract_archive_to(src, &stage_root)?;
            find_theme_dir_in(&stage_root, subpath)
                .ok_or_else(|| "в архіві не знайдено коректної теми курсора".to_string())?
        };

        let install_name = forced_name
            .map(String::from)
            .or_else(|| theme_src.file_name().and_then(|s| s.to_str()).map(String::from))
            .unwrap_or_else(|| "CustomCursor".to_string());
        let safe_name = sanitize_cache_key(&install_name);
        let dest = dest_icons_root().join(&safe_name);
        let _ = fs::create_dir_all(&dest);
        copy_dir_recursive(&theme_src, &dest).map_err(|e| format!("copy failed: {e}"))?;

        for meta_file in root_meta {
            if !dest.join(meta_file).exists() {
                if let Ok(rd) = fs::read_dir(&stage_root) {
                    for e in rd.flatten() {
                        let cand = e.path().join(meta_file);
                        if cand.is_file() {
                            let _ = fs::copy(&cand, dest.join(meta_file));
                            break;
                        }
                    }
                }
            }
        }

        scan_theme(&dest, "user", true)
            .ok_or_else(|| "встановлена тема не пройшла валідацію".to_string())
    })();

    let _ = fs::remove_dir_all(&stage_root);
    res
}

fn cmd_install(args: &[String]) -> i32 {
    let Some(raw) = args.first() else {
        println!("{}", json!({ "ok": false, "error": "шлях не вказано" }));
        return 1;
    };
    let expanded = if let Some(rest) = raw.strip_prefix("~/") {
        home_dir().join(rest)
    } else {
        PathBuf::from(raw)
    };
    if !expanded.exists() {
        println!("{}", json!({ "ok": false, "error": "шлях не існує" }));
        return 1;
    }
    match install_from_path(&expanded, None, "", &[]) {
        Ok(info) => {
            println!(
                "{}",
                json!({
                    "ok": true,
                    "installed": [{
                        "id": info.id,
                        "name": info.name,
                        "path": info.path,
                        "formats": info.formats
                    }]
                })
            );
            0
        }
        Err(e) => {
            println!("{}", json!({ "ok": false, "error": e }));
            1
        }
    }
}

fn cmd_pick(args: &[String]) -> i32 {
    let kind = args.first().map(|s| s.as_str()).unwrap_or("archive");
    let home_s = home_dir().to_string_lossy().into_owned();
    let out = if which_exists("kdialog") {
        if kind == "folder" {
            Command::new("kdialog").args(["--getexistingdirectory", &home_s]).output()
        } else {
            Command::new("kdialog")
                .args([
                    "--getopenfilename",
                    &home_s,
                    "Cursor themes (*.zip *.tar *.tar.gz *.tgz *.tar.xz *.tar.bz2)",
                ])
                .output()
        }
    } else if which_exists("zenity") {
        if kind == "folder" {
            Command::new("zenity")
                .args(["--file-selection", "--directory", "--title=Виберіть папку теми"])
                .output()
        } else {
            Command::new("zenity")
                .args([
                    "--file-selection",
                    "--title=Виберіть архів теми",
                    "--file-filter=Cursor themes | *.zip *.tar *.tar.gz *.tgz *.tar.xz *.tar.bz2",
                ])
                .output()
        }
    } else {
        println!(
            "{}",
            json!({ "ok": false, "cancelled": false, "error": "kdialog/zenity не знайдено — вкажіть шлях вручну" })
        );
        return 1;
    };

    match out {
        Ok(o) if o.status.success() => {
            let p = String::from_utf8_lossy(&o.stdout)
                .lines()
                .next()
                .unwrap_or("")
                .trim()
                .to_string();
            if !p.is_empty() {
                println!("{}", json!({ "ok": true, "path": p }));
                return 0;
            }
            println!("{}", json!({ "ok": false, "cancelled": true, "error": "" }));
            0
        }
        Ok(_) => {
            println!("{}", json!({ "ok": false, "cancelled": true, "error": "" }));
            0
        }
        Err(e) => {
            println!("{}", json!({ "ok": false, "cancelled": false, "error": e.to_string() }));
            1
        }
    }
}

fn emit_event(val: &serde_json::Value) {
    println!("{val}");
    let _ = io::stdout().flush();
}

fn cmd_download_collection() -> i32 {
    let installed_themes = discover_themes(false);
    let installed_low: HashSet<String> = installed_themes
        .iter()
        .flat_map(|t| [t.id.to_lowercase(), t.name.to_lowercase()])
        .collect();

    let agent = ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(15))
        .timeout_read(Duration::from_secs(120))
        .user_agent("QuickShellUA/1.6")
        .build();

    let total = COLLECTION.len();
    let mut done_count = 0usize;
    let mut skipped_count = 0usize;
    let mut failed_count = 0usize;
    let dl_cache = env::temp_dir().join(format!("qsua-cursor-dl-{}", process::id()));
    let _ = fs::create_dir_all(&dl_cache);
    let mut url_cache: HashMap<String, PathBuf> = HashMap::new();

    for (idx, item) in COLLECTION.iter().enumerate() {
        let already = item
            .installed_names
            .iter()
            .any(|n| installed_low.contains(&n.to_lowercase()))
            || installed_low.contains(&item.install_name.to_lowercase());
        if already {
            skipped_count += 1;
            emit_event(&json!({
                "event": "theme",
                "key": item.key,
                "name": item.name,
                "status": "skipped",
                "progress": 1.0,
                "overall": (idx + 1) as f64 / total as f64,
                "message": "Вже встановлено"
            }));
            continue;
        }

        emit_event(&json!({
            "event": "theme",
            "key": item.key,
            "name": item.name,
            "status": "downloading",
            "progress": 0.1,
            "overall": idx as f64 / total as f64,
            "message": "Завантаження..."
        }));

        let mut ok = true;
        let mut last_err = String::new();
        for (pidx, part) in item.parts.iter().enumerate() {
            let archive_path = if let Some(cached) = url_cache.get(part.url) {
                cached.clone()
            } else {
                let ext = if part.url.ends_with(".tar.xz") {
                    "tar.xz"
                } else if part.url.ends_with(".zip") {
                    "zip"
                } else {
                    "tar.gz"
                };
                let dest_file = dl_cache.join(format!("{}-{}.{ext}", item.key, pidx));
                match agent.get(part.url).call() {
                    Ok(resp) => {
                        let mut reader = resp.into_reader();
                        let wres = File::create(&dest_file).and_then(|mut f| io::copy(&mut reader, &mut f));
                        if let Err(e) = wres {
                            ok = false;
                            last_err = e.to_string();
                            break;
                        }
                        url_cache.insert(part.url.to_string(), dest_file.clone());
                        dest_file
                    }
                    Err(e) => {
                        ok = false;
                        last_err = e.to_string();
                        break;
                    }
                }
            };

            if let Err(e) = install_from_path(&archive_path, Some(item.install_name), part.subpath, part.root_metadata) {
                ok = false;
                last_err = e;
                break;
            }
        }

        if ok {
            done_count += 1;
            emit_event(&json!({
                "event": "theme",
                "key": item.key,
                "name": item.name,
                "status": "done",
                "progress": 1.0,
                "overall": (idx + 1) as f64 / total as f64,
                "message": "Встановлено"
            }));
        } else {
            failed_count += 1;
            emit_event(&json!({
                "event": "theme",
                "key": item.key,
                "name": item.name,
                "status": "failed",
                "progress": 0.0,
                "overall": (idx + 1) as f64 / total as f64,
                "message": last_err
            }));
        }
    }

    let _ = fs::remove_dir_all(&dl_cache);
    emit_event(&json!({
        "event": "done",
        "done": done_count,
        "skipped": skipped_count,
        "failed": failed_count
    }));
    0
}

pub fn run(args: &[String]) -> i32 {
    let Some(cmd) = args.first() else {
        eprintln!("Usage: qsua cursor <scan|apply|install|pick|download-collection> ...");
        return 2;
    };
    match cmd.as_str() {
        "scan" => cmd_scan(),
        "apply" => cmd_apply(&args[1..]),
        "install" => cmd_install(&args[1..]),
        "pick" => cmd_pick(&args[1..]),
        "download-collection" => cmd_download_collection(),
        other => {
            eprintln!("qsua cursor: unknown subcommand '{other}'");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_index_theme_name() {
        let sample = "# comment\n[Icon Theme]\nName=Bibata Modern Classic\nComment=Cursor\n";
        assert_eq!(
            parse_index_theme_name(sample),
            Some("Bibata Modern Classic".to_string())
        );
        assert_eq!(parse_index_theme_name("[Other]\nName=Ignored\n"), None);
    }

    #[test]
    fn decodes_minimal_xcursor_chunk() {
        // Build a valid minimal 2x2 Xcursor file with 1 TOC entry (type=0xFFFD0002, subtype=48)
        let mut buf = Vec::new();
        buf.extend_from_slice(b"Xcur");
        buf.extend_from_slice(&16u32.to_le_bytes()); // header_size
        buf.extend_from_slice(&0x10000u32.to_le_bytes()); // version
        buf.extend_from_slice(&1u32.to_le_bytes()); // ntoc
        // TOC entry at offset 16 (12 bytes) -> chunk at offset 28
        buf.extend_from_slice(&0xFFFD_0002u32.to_le_bytes());
        buf.extend_from_slice(&48u32.to_le_bytes());
        buf.extend_from_slice(&28u32.to_le_bytes());
        // Image chunk header at offset 28 (36 bytes)
        buf.extend_from_slice(&36u32.to_le_bytes()); // chunk header size
        buf.extend_from_slice(&0xFFFD_0002u32.to_le_bytes()); // type
        buf.extend_from_slice(&48u32.to_le_bytes()); // subtype
        buf.extend_from_slice(&1u32.to_le_bytes()); // version
        buf.extend_from_slice(&2u32.to_le_bytes()); // width
        buf.extend_from_slice(&2u32.to_le_bytes()); // height
        buf.extend_from_slice(&0u32.to_le_bytes()); // xhot
        buf.extend_from_slice(&0u32.to_le_bytes()); // yhot
        buf.extend_from_slice(&0u32.to_le_bytes()); // delay
        // 4 ARGB pixels: opaque red (0xFFFF0000)
        for _ in 0..4 {
            buf.extend_from_slice(&0xFFFF_0000u32.to_le_bytes());
        }
        let (w, h, rgba) = decode_xcursor_image(&buf).expect("valid xcursor");
        assert_eq!((w, h), (2, 2));
        assert_eq!(&rgba[0..4], &[255, 0, 0, 255]);
    }
}
